import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fleetwise_mobile/main.dart';
import 'package:fleetwise_mobile/screens/payments_page.dart';
import 'package:fleetwise_mobile/screens/vehicles_page.dart';
import 'package:fleetwise_mobile/services/fleet_api.dart';

void main() {
  testWidgets('shows the fleet dashboard and navigation', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: FleetHomePage(
          dark: false,
          onToggleTheme: () {},
          api: FakeFleetApi(),
        ),
      ),
    );

    expect(find.textContaining('Good morning'), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('MxM'), findsOneWidget);
    await tester.tap(find.text('Finance'));
    await tester.pumpAndSettle();
    expect(find.text('Payments'), findsOneWidget);
  });

  testWidgets('refreshes financial summary when returning Home',
      (tester) async {
    final api = FakeFleetApi();
    await tester.pumpWidget(
      MaterialApp(
        home: FleetHomePage(
          dark: false,
          onToggleTheme: () {},
          api: api,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(api.dashboardFetchCount, 1);
    expect(_cardValue(tester, 'Expected income'), '\$150');

    await tester.tap(find.text('Finance'));
    await tester.pumpAndSettle();
    api.expectedIncome = 50;
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();

    expect(api.dashboardFetchCount, 2);
    expect(_cardValue(tester, 'Expected income'), '\$50');

    await tester.drag(
        find.byType(RefreshIndicator).first, const Offset(0, 500));
    await tester.pumpAndSettle();
    expect(api.dashboardFetchCount, 3);
  });

  testWidgets(
      'excluded deleted-entity balances do not inflate collection summary',
      (tester) async {
    final api = FakeFleetApi();
    api.obligations.add(
      PaymentObligation(
        id: 9,
        driverId: null,
        driverName: 'Deleted Driver',
        vehicleRegistration: 'DELETED-1',
        dueDate: DateTime(2026, 11, 20),
        expectedAmount: 150,
        amountReceived: 25,
        outstandingAmount: 125,
        status: PaymentStatus.partiallyPaid,
        payments: const [],
        isExcludedFromProjection: true,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: PaymentsPage(api: api))),
    );
    await tester.pumpAndSettle();

    expect(_cardValue(tester, 'Still to collect'), '\$0.00');
    expect(
        find.text('No upcoming or outstanding obligations.'), findsOneWidget);
  });

  testWidgets('adds a vehicle through the vehicle form', (tester) async {
    final api = FakeFleetApi();
    await tester.pumpWidget(MaterialApp(home: VehiclesPage(api: api)));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(0), 'ab-123');
    await tester.enterText(find.byType(TextFormField).at(1), 'Toyota');
    await tester.enterText(find.byType(TextFormField).at(2), 'Hilux');
    await tester.enterText(find.byType(TextFormField).at(3), '2022');
    await tester.ensureVisible(find.byType(FilledButton));
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(api.createdVehicles, hasLength(1));
    expect(api.createdVehicles.single.registration, 'AB-123');
    expect(find.text('AB-123'), findsOneWidget);
  });

  testWidgets('records a partial owner-confirmed payment', (tester) async {
    final api = FakeFleetApi();
    api.obligations.add(
      PaymentObligation(
        id: 8,
        driverId: 3,
        driverName: 'Alex Driver',
        vehicleRegistration: 'AB-123',
        dueDate: DateTime(2026, 11, 20),
        expectedAmount: 150,
        amountReceived: 0,
        outstandingAmount: 150,
        status: PaymentStatus.overdue,
        payments: const [],
      ),
    );
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: PaymentsPage(api: api))),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('MxM does not collect'), findsOneWidget);
    await tester.tap(find.text('Record Payment'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, '100');
    await tester.tap(find.text('Confirm amount received'));
    await tester.pumpAndSettle();

    expect(api.recordedAmounts, [100]);
    expect(find.text('Confirm amount received'), findsNothing);
  });
}

class FakeFleetApi extends FleetApi {
  final List<Vehicle> vehicles = [];
  final List<Vehicle> createdVehicles = [];
  final List<PaymentObligation> obligations = [];
  final List<double> recordedAmounts = [];
  int dashboardFetchCount = 0;
  double expectedIncome = 150;
  var _nextId = 1;

  @override
  Future<Map<String, dynamic>> fetchDashboard({
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    dashboardFetchCount++;
    return {
      'expected_income': expectedIncome,
      'collected_income': 0,
      'outstanding_payments': 0,
      'total_expenses': 0,
      'overdue_count': 0,
      'income_series': <Map<String, dynamic>>[],
      'expense_series': <Map<String, dynamic>>[],
      'upcoming_reminders': <Map<String, dynamic>>[],
      'net_operating_balance': 0,
    };
  }

  @override
  Future<List<Vehicle>> fetchVehicles(
      {String? search,
      String? status,
      bool availableOnly = false,
      bool includeInactive = false}) async {
    return vehicles.where((vehicle) {
      final matchesSearch = search == null ||
          search.isEmpty ||
          '${vehicle.registration} ${vehicle.make} ${vehicle.model}'
              .toLowerCase()
              .contains(search.toLowerCase());
      final matchesStatus =
          status == null || status == 'all' || vehicle.status.name == status;
      final matchesAvailability =
          !availableOnly || vehicle.status == VehicleStatus.active;
      final matchesInactive =
          includeInactive || vehicle.status != VehicleStatus.inactive;
      return matchesSearch &&
          matchesStatus &&
          matchesAvailability &&
          matchesInactive;
    }).toList();
  }

  @override
  Future<Vehicle> createVehicle(VehicleDraft draft) async {
    final vehicle = Vehicle(
      id: _nextId++,
      registration: draft.registration,
      make: draft.make,
      model: draft.model,
      year: draft.year,
      status: draft.status,
      odometerKm: draft.odometerKm,
    );
    vehicles.add(vehicle);
    createdVehicles.add(vehicle);
    return vehicle;
  }

  @override
  Future<Vehicle> updateVehicle(int id, VehicleDraft draft) async {
    throw UnimplementedError();
  }

  @override
  Future<void> deleteVehicle(int id) async {
    throw UnimplementedError();
  }

  @override
  Future<List<Driver>> fetchDrivers({String? search}) async => [];

  @override
  Future<Driver> createDriver(DriverDraft draft) async {
    throw UnimplementedError();
  }

  @override
  Future<List<PaymentObligation>> fetchPayments({int? driverId}) async =>
      obligations;

  @override
  Future<PaymentRecord> recordPayment({
    required int obligationId,
    required double amountReceived,
    required DateTime paymentDate,
    String method = 'cash',
    String? idempotencyKey,
    String? note,
  }) async {
    recordedAmounts.add(amountReceived);
    return PaymentRecord(
      id: 1,
      amountReceived: amountReceived,
      paymentDate: paymentDate,
      note: note,
      confirmedAt: DateTime.now(),
    );
  }
}

String _cardValue(WidgetTester tester, String label) {
  final card = find.ancestor(
    of: find.text(label),
    matching: find.byType(Card),
  );
  return tester
      .widgetList<Text>(
        find.descendant(of: card, matching: find.byType(Text)),
      )
      .map((widget) => widget.data)
      .firstWhere((value) => value != null && value.startsWith('\$'))!;
}
