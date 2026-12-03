import 'dart:convert';
import 'dart:io';
import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'offline_store.dart';

const _defaultApiBaseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'http://192.168.137.1:8000',
);

class FleetApi extends ChangeNotifier {
  FleetApi({String? baseUrl, HttpClient Function()? clientFactory})
      : _baseUri = Uri.parse(baseUrl ?? _defaultApiBaseUrl),
        _clientFactory = clientFactory ?? HttpClient.new;

  final Uri _baseUri;
  final HttpClient Function() _clientFactory;
  final FleetOfflineStore _offline = FleetOfflineStore.instance;
  Timer? _syncTimer;
  bool _online = true;
  bool _syncing = false;
  int _pending = 0;
  int _dataRevision = 0;

  bool get isOnline => _online;
  bool get isSyncing => _syncing;
  int get pendingCount => _pending;
  int get dataRevision => _dataRevision;

  void startAutoSync() {
    _syncTimer ??=
        Timer.periodic(const Duration(seconds: 20), (_) => syncPending());
    syncPending();
  }

  Future<void> syncPending({bool retryConflicts = false}) async {
    if (_syncing) return;
    _syncing = true;
    notifyListeners();
    var reachable = false;
    var dataChanged = false;
    try {
      if (retryConflicts) await _offline.retryConflicts();
      await _send('GET', _baseUri.resolve('/api/v1/').toString());
      reachable = true;
      final mutations = await _offline.mutations();
      for (final mutation
          in mutations.where((item) => item.state == 'pending')) {
        try {
          final body = await _rewriteIds(mutation.body);
          final path = await _rewritePath(mutation.path);
          final result = await _send(mutation.method, path,
              body: body, idempotencyKey: mutation.key);
          reachable = true;
          if (mutation.localId != null &&
              result is Map<String, dynamic> &&
              result['id'] is int) {
            await _offline.mapLocalId(mutation.localId!, result['id']! as int);
          }
          await _offline.removeMutation(mutation.id);
          dataChanged = true;
        } on FleetApiException catch (error) {
          if (error.statusCode != null && error.statusCode! >= 500) break;
          if (error.statusCode == 404 && mutation.method == 'DELETE') {
            await _offline.removeMutation(mutation.id);
            continue;
          }
          await _offline.markConflict(mutation.id, error.message);
          break;
        } on SocketException {
          reachable = false;
          break;
        } on TimeoutException {
          reachable = false;
          break;
        }
      }
    } catch (_) {
      reachable = false;
    } finally {
      _online = reachable;
      _pending = await _offline.pendingCount();
      if (dataChanged) _dataRevision++;
      _syncing = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    super.dispose();
  }

  Future<String> _rewritePath(String path) async {
    final parts = path.split('/');
    for (var i = 0; i < parts.length; i++) {
      final id = int.tryParse(parts[i]);
      if (id != null && id < 0) {
        parts[i] = '${await _offline.remoteId(id) ?? id}';
      }
    }
    return parts.join('/');
  }

  Future<Map<String, dynamic>> _rewriteIds(Map<String, dynamic> input) async {
    final result = <String, dynamic>{};
    for (final entry in input.entries) {
      final value = entry.value;
      if (entry.key.endsWith('_id') && value is int && value < 0) {
        result[entry.key] = await _offline.remoteId(value) ?? value;
      } else if (entry.key.endsWith('_ids') && value is List) {
        result[entry.key] = [
          for (final id in value)
            id is int && id < 0 ? await _offline.remoteId(id) ?? id : id,
        ];
      } else if (value is Map<String, dynamic>) {
        result[entry.key] = await _rewriteIds(value);
      } else {
        result[entry.key] = value;
      }
    }
    return result;
  }

  String _mutationKey() =>
      '${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 32)}';

  Future<List<QueuedMutation>> queuedConflicts() => _offline.conflicts();

  Future<Object?> serverValueFor(QueuedMutation mutation) async {
    var path = await _rewritePath(mutation.path);
    if (path == '/api/v1/reminders/bulk-cleanup') path = '/api/v1/reminders';
    try {
      return await _send('GET', _baseUri.resolve(path).toString());
    } on FleetApiException catch (error) {
      return {'error': error.message};
    }
  }

  Future<void> discardConflicts() async {
    await _offline.discardConflicts();
    _pending = await _offline.pendingCount();
    notifyListeners();
  }

  Future<ApiStatus> fetchStatus() async {
    final response = await _request('GET', '/api/v1/');
    if (response is! Map<String, dynamic> ||
        response['name'] is! String ||
        response['version'] is! String) {
      throw const FormatException(
          'Fleet API returned an invalid status response.');
    }
    return ApiStatus(name: response['name']! as String);
  }

  Future<List<Vehicle>> fetchVehicles({
    String? search,
    String? status,
    bool availableOnly = false,
    bool includeInactive = false,
  }) async {
    final query = <String, String>{'limit': '500'};
    if (search != null && search.trim().isNotEmpty) {
      query['search'] = search.trim();
    }
    if (status != null && status != 'all') {
      query['status'] = status;
    }
    if (availableOnly) query['available_only'] = 'true';
    if (includeInactive) query['include_inactive'] = 'true';
    final response = await _request(
      'GET',
      '/api/v1/vehicles',
      query: query,
    );
    if (response is! List) {
      throw const FormatException(
          'Fleet API returned an invalid vehicle list.');
    }
    return response.map((item) {
      if (item is! Map<String, dynamic>) {
        throw const FormatException(
            'Fleet API returned an invalid vehicle record.');
      }
      return Vehicle.fromJson(item);
    }).toList();
  }

  Future<Vehicle> createVehicle(VehicleDraft draft) async {
    return Vehicle.fromJson(
      await _request('POST', '/api/v1/vehicles', body: draft.toJson())
          as Map<String, dynamic>,
    );
  }

  Future<Vehicle> updateVehicle(int id, VehicleDraft draft) async {
    return Vehicle.fromJson(
      await _request('PATCH', '/api/v1/vehicles/$id', body: draft.toJson())
          as Map<String, dynamic>,
    );
  }

  Future<Driver> editDriver(int id, DriverEditDraft draft) async =>
      Driver.fromJson(await _request('PUT', '/api/v1/drivers/$id',
          body: draft.toJson()) as Map<String, dynamic>);

  Future<void> deleteVehicle(int id) async {
    await _request('DELETE', '/api/v1/vehicles/$id');
  }

  Future<List<Driver>> fetchDrivers({String? search}) async {
    final response = await _request(
      'GET',
      '/api/v1/drivers',
      query: search == null || search.trim().isEmpty
          ? null
          : {'search': search.trim()},
    );
    if (response is! List) {
      throw const FormatException('Fleet API returned an invalid driver list.');
    }
    return response.map((item) {
      if (item is! Map<String, dynamic>) {
        throw const FormatException(
            'Fleet API returned an invalid driver record.');
      }
      return Driver.fromJson(item);
    }).toList();
  }

  Future<Driver> createDriver(DriverDraft draft) async {
    return Driver.fromJson(
      await _request('POST', '/api/v1/drivers', body: draft.toJson())
          as Map<String, dynamic>,
    );
  }

  Future<void> archiveDriver(int id) async {
    await _request('DELETE', '/api/v1/drivers/$id');
  }

  Future<Map<String, dynamic>> assignDriver(
          int driverId, int vehicleId, DateTime startDate) async =>
      await _request('POST', '/api/v1/drivers/$driverId/assignments', body: {
        'vehicle_id': vehicleId,
        'start_date': _dateOnly(startDate),
      }) as Map<String, dynamic>;

  Future<List<PaymentObligation>> fetchPayments({int? driverId}) async {
    final response = await _request(
      'GET',
      '/api/v1/payments',
      query: driverId == null ? null : {'driver_id': '$driverId'},
    );
    if (response is! List) {
      throw const FormatException(
          'Fleet API returned an invalid payment list.');
    }
    return response.map((item) {
      if (item is! Map<String, dynamic>) {
        throw const FormatException(
            'Fleet API returned an invalid obligation.');
      }
      return PaymentObligation.fromJson(item);
    }).toList();
  }

  Future<PaymentRecord> recordPayment({
    required int obligationId,
    required double amountReceived,
    required DateTime paymentDate,
    String? note,
    String method = 'other',
    String? idempotencyKey,
  }) async {
    return PaymentRecord.fromJson(
      await _request(
        'POST',
        '/api/v1/payments',
        body: {
          'obligation_id': obligationId,
          'amount_received': amountReceived.toStringAsFixed(2),
          'payment_date': _dateOnly(paymentDate),
          'note': note,
          'method': method,
          'idempotency_key': idempotencyKey,
        },
      ) as Map<String, dynamic>,
    );
  }

  Future<List<FleetExpense>> fetchExpenses({
    int? vehicleId,
    int? driverId,
    String? category,
    String? responsibility,
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    final query = <String, String>{};
    if (vehicleId != null) query['vehicle_id'] = '$vehicleId';
    if (driverId != null) query['driver_id'] = '$driverId';
    if (category != null && category != 'all') query['category'] = category;
    if (responsibility != null && responsibility != 'all') {
      query['responsible_party'] = responsibility;
    }
    if (startDate != null) query['start_date'] = _dateOnly(startDate);
    if (endDate != null) query['end_date'] = _dateOnly(endDate);
    final response = await _request('GET', '/api/v1/expenses', query: query);
    if (response is! List) throw const FormatException('Invalid expense list.');
    return response
        .map((item) => FleetExpense.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  Future<FleetExpense> createExpense(ExpenseDraft draft) async =>
      FleetExpense.fromJson(
        await _request('POST', '/api/v1/expenses', body: draft.toJson())
            as Map<String, dynamic>,
      );

  Future<void> deleteExpense(int id) async {
    await _request('DELETE', '/api/v1/expenses/$id');
  }

  Future<List<MaintenanceRecord>> fetchMaintenance({int? vehicleId}) async {
    final response = await _request('GET', '/api/v1/maintenance',
        query: vehicleId == null ? null : {'vehicle_id': '$vehicleId'});
    if (response is! List) {
      throw const FormatException('Invalid maintenance list.');
    }
    return response
        .map((item) => MaintenanceRecord.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  Future<MaintenanceRecord> createMaintenance(MaintenanceDraft draft) async =>
      MaintenanceRecord.fromJson(
        await _request('POST', '/api/v1/maintenance', body: draft.toJson())
            as Map<String, dynamic>,
      );

  Future<MaintenanceRecord> updateMaintenance(
          int id, Map<String, Object?> changes) async =>
      MaintenanceRecord.fromJson(
        await _request('PATCH', '/api/v1/maintenance/$id', body: changes)
            as Map<String, dynamic>,
      );

  Future<List<VehicleDocument>> fetchDocuments({int? vehicleId}) async {
    final response = await _request('GET', '/api/v1/documents',
        query: vehicleId == null ? null : {'vehicle_id': '$vehicleId'});
    if (response is! List) {
      throw const FormatException('Invalid document list.');
    }
    return response
        .map((item) => VehicleDocument.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  Future<VehicleDocument> createDocument(DocumentDraft draft) async =>
      VehicleDocument.fromJson(
        await _request('POST', '/api/v1/documents', body: draft.toJson())
            as Map<String, dynamic>,
      );

  Future<void> deleteDocument(int id) async {
    await _request('DELETE', '/api/v1/documents/$id');
  }

  Future<List<FleetReminder>> fetchReminders({String status = 'all'}) async {
    final response = await _request('GET', '/api/v1/reminders',
        query: status == 'all' ? null : {'status': status});
    if (response is! List) {
      throw const FormatException('Invalid reminder list.');
    }
    return response
        .map((item) => FleetReminder.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  Future<FleetReminder> createReminder(ReminderDraft draft) async =>
      FleetReminder.fromJson(
        await _request('POST', '/api/v1/reminders', body: draft.toJson())
            as Map<String, dynamic>,
      );

  Future<FleetReminder> updateReminder(
          int id, Map<String, Object?> changes) async =>
      FleetReminder.fromJson(
        await _request('PATCH', '/api/v1/reminders/$id', body: changes)
            as Map<String, dynamic>,
      );

  Future<Map<String, dynamic>> bulkCleanupReminders(List<int> ids) async =>
      await _request('POST', '/api/v1/reminders/bulk-cleanup',
          body: {'ids': ids}) as Map<String, dynamic>;

  Future<Map<String, dynamic>> fetchDashboard(
      {DateTime? startDate, DateTime? endDate}) async {
    final query = <String, String>{};
    if (startDate != null) query['start_date'] = _dateOnly(startDate);
    if (endDate != null) query['end_date'] = _dateOnly(endDate);
    final response =
        await _request('GET', '/api/v1/analytics/dashboard', query: query);
    if (response is! Map<String, dynamic>) {
      throw const FormatException('Invalid dashboard summary.');
    }
    return response;
  }

  Future<List<Map<String, dynamic>>> fetchVehiclePerformance(
      {DateTime? startDate, DateTime? endDate}) async {
    final query = <String, String>{};
    if (startDate != null) query['start_date'] = _dateOnly(startDate);
    if (endDate != null) query['end_date'] = _dateOnly(endDate);
    final response =
        await _request('GET', '/api/v1/analytics/vehicles', query: query);
    if (response is! List) {
      throw const FormatException('Invalid vehicle performance report.');
    }
    return response.cast<Map<String, dynamic>>();
  }

  Future<Object?> _request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    final uri = _baseUri.resolve(path).replace(queryParameters: query);
    final idempotencyKey = _mutationKey();
    try {
      final result = await _send(method, uri.toString(),
          body: body == null ? null : Map<String, dynamic>.from(body as Map),
          idempotencyKey: idempotencyKey);
      _online = true;
      if (method == 'GET') await _offline.saveResponse(uri.toString(), result);
      _pending = await _offline.pendingCount();
      if (method != 'GET') _dataRevision++;
      notifyListeners();
      return result;
    } on FleetApiException {
      rethrow;
    } on SocketException {
      _online = false;
      if (method == 'GET') {
        final cached = await _offline.cachedResponse(uri.toString());
        if (cached != null) {
          notifyListeners();
          return _offline.overlay(uri.path, cached);
        }
      }
      if (method != 'GET') {
        final payload = body == null
            ? <String, dynamic>{}
            : Map<String, dynamic>.from(body as Map);
        final localId =
            method == 'POST' ? -DateTime.now().microsecondsSinceEpoch : null;
        final queueId = await _offline.enqueue(
            key: idempotencyKey,
            method: method,
            path: uri.path,
            body: payload,
            localId: localId);
        _pending = await _offline.pendingCount();
        _dataRevision++;
        notifyListeners();
        return _queuedResponse(method, uri.path, payload, localId ?? -queueId);
      }
      throw const FleetApiException(
          'You are offline and no saved copy is available yet.');
    } on TimeoutException {
      _online = false;
      if (method == 'GET') {
        final cached = await _offline.cachedResponse(uri.toString());
        if (cached != null) {
          notifyListeners();
          return _offline.overlay(uri.path, cached);
        }
      }
      if (method != 'GET') {
        final payload = body == null
            ? <String, dynamic>{}
            : Map<String, dynamic>.from(body as Map);
        final localId =
            method == 'POST' ? -DateTime.now().microsecondsSinceEpoch : null;
        final queueId = await _offline.enqueue(
            key: idempotencyKey,
            method: method,
            path: uri.path,
            body: payload,
            localId: localId);
        _pending = await _offline.pendingCount();
        _dataRevision++;
        notifyListeners();
        return _queuedResponse(method, uri.path, payload, localId ?? -queueId);
      }
      throw const FleetApiException(
          'The server is taking too long to respond. Try again shortly.');
    }
  }

  Future<Object?> _send(String method, String url,
      {Object? body, String? idempotencyKey}) async {
    final client = _clientFactory()
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.openUrl(method, Uri.parse(url));
      if (idempotencyKey != null) {
        request.headers.set('X-Idempotency-Key', idempotencyKey);
      }
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
      }
      final response =
          await request.close().timeout(const Duration(seconds: 12));
      final responseBody = await response.transform(utf8.decoder).join();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        var message = switch (response.statusCode) {
          401 || 403 => 'You do not have permission to do that.',
          404 => 'That record could not be found. Refresh and try again.',
          409 =>
            'The data changed or is already assigned. Review it and try again.',
          422 => 'Some details are invalid. Check the fields and try again.',
          >= 500 =>
            'The server could not complete the request. It will be retried when online.',
          _ =>
            'The request could not be completed (HTTP ${response.statusCode}).',
        };
        if (responseBody.isNotEmpty) {
          try {
            final decoded = jsonDecode(responseBody);
            if (decoded is Map<String, dynamic> &&
                decoded['detail'] is String) {
              message = decoded['detail']! as String;
            }
          } on FormatException {
            // Keep the status-specific message for non-JSON error responses.
          }
        }
        throw FleetApiException(message, statusCode: response.statusCode);
      }
      if (response.statusCode == HttpStatus.noContent || responseBody.isEmpty) {
        return null;
      }
      return jsonDecode(responseBody);
    } finally {
      client.close(force: true);
    }
  }

  Object? _queuedResponse(
      String method, String path, Map<String, dynamic> body, int localId) {
    if (method == 'DELETE') {
      return null;
    }
    if (path == '/api/v1/payments') {
      return {
        'id': localId,
        'amount_received': body['amount_received'],
        'payment_date': body['payment_date'],
        'note': body['note'],
        'method': body['method'] ?? 'other',
        'confirmed_at': DateTime.now().toIso8601String(),
        'idempotency_key': body['idempotency_key'] ?? _mutationKey(),
      };
    }
    if (path == '/api/v1/reminders/bulk-cleanup') {
      return {'deleted_ids': body['ids'], 'dismissed_ids': []};
    }
    if (path.startsWith('/api/v1/drivers/') &&
        body.containsKey('effective_date')) {
      return {
        ...body,
        'id': int.tryParse(path.split('/').last) ?? localId,
        'first_due_date': body['effective_date'],
        'vehicle_registration': null,
        'is_active': true,
      };
    }
    if (path == '/api/v1/expenses') {
      return {
        ...body,
        'id': localId,
        'vehicle_registration': 'Pending sync',
        'driver_name': null,
        'maintenance_id': null,
      };
    }
    if (path == '/api/v1/maintenance') {
      return {
        ...body,
        'id': localId,
        'vehicle_registration': 'Pending sync',
        'status': body['status'] ?? 'scheduled',
      };
    }
    if (path == '/api/v1/documents') {
      return {
        ...body,
        'id': localId,
        'vehicle_registration': 'Pending sync',
      };
    }
    return {
      ...body,
      'id': int.tryParse(path.split('/').last) ?? localId,
      'is_active': true,
      'is_read': false,
      'status': body['status'] ?? 'upcoming',
    };
  }
}

class FleetApiException implements Exception {
  const FleetApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

class ApiStatus {
  const ApiStatus({required this.name});

  final String name;
}

enum VehicleStatus {
  active,
  maintenance,
  inactive;

  String get label => switch (this) {
        VehicleStatus.active => 'Active',
        VehicleStatus.maintenance => 'Maintenance',
        VehicleStatus.inactive => 'Inactive',
      };

  static VehicleStatus fromApi(String value) => switch (value) {
        'active' => VehicleStatus.active,
        'maintenance' => VehicleStatus.maintenance,
        'inactive' => VehicleStatus.inactive,
        _ => throw FormatException('Unknown vehicle status: $value'),
      };
}

class Vehicle {
  const Vehicle({
    required this.id,
    required this.registration,
    required this.make,
    required this.model,
    required this.year,
    required this.status,
    required this.odometerKm,
    this.vehicleType,
    this.purchaseDate,
    this.licenseExpiry,
    this.notes,
  });

  final int id;
  final String registration;
  final String make;
  final String model;
  final int year;
  final VehicleStatus status;
  final int? odometerKm;
  final String? vehicleType;
  final DateTime? purchaseDate;
  final DateTime? licenseExpiry;
  final String? notes;

  factory Vehicle.fromJson(Map<String, dynamic> json) {
    if (json['id'] is! int ||
        json['registration'] is! String ||
        json['make'] is! String ||
        json['model'] is! String ||
        json['year'] is! int ||
        json['status'] is! String ||
        (json['odometer_km'] != null && json['odometer_km'] is! int)) {
      throw const FormatException(
          'Fleet API returned an invalid vehicle record.');
    }
    return Vehicle(
      id: json['id']! as int,
      registration: json['registration']! as String,
      make: json['make']! as String,
      model: json['model']! as String,
      year: json['year']! as int,
      status: VehicleStatus.fromApi(json['status']! as String),
      odometerKm: json['odometer_km'] as int?,
      vehicleType: json['vehicle_type'] as String?,
      purchaseDate: json['purchase_date'] == null
          ? null
          : DateTime.parse(json['purchase_date'] as String),
      licenseExpiry: json['license_expiry'] == null
          ? null
          : DateTime.parse(json['license_expiry'] as String),
      notes: json['notes'] as String?,
    );
  }
}

class VehicleDraft {
  const VehicleDraft({
    required this.registration,
    required this.make,
    required this.model,
    required this.year,
    required this.status,
    this.odometerKm,
    this.vehicleType,
    this.purchaseDate,
    this.licenseExpiry,
    this.notes,
  });

  final String registration;
  final String make;
  final String model;
  final int year;
  final VehicleStatus status;
  final int? odometerKm;
  final String? vehicleType;
  final DateTime? purchaseDate;
  final DateTime? licenseExpiry;
  final String? notes;

  Map<String, Object?> toJson() => {
        'registration': registration,
        'make': make,
        'model': model,
        'year': year,
        'status': status.name,
        'odometer_km': odometerKm,
        'vehicle_type': vehicleType,
        'purchase_date': purchaseDate == null ? null : _dateOnly(purchaseDate!),
        'license_expiry':
            licenseExpiry == null ? null : _dateOnly(licenseExpiry!),
        'notes': notes,
      };
}

enum PaymentFrequency {
  weekly,
  monthly;

  String get label => this == PaymentFrequency.weekly ? 'Weekly' : 'Monthly';
}

class Driver {
  const Driver({
    required this.id,
    required this.name,
    required this.phone,
    required this.vehicleId,
    required this.vehicleRegistration,
    required this.paymentAmount,
    required this.paymentFrequency,
    required this.firstDueDate,
    this.identificationNumber,
    this.agreementEndDate,
    this.isActive = true,
  });

  final int id;
  final String name;
  final String? phone;
  final int? vehicleId;
  final String? vehicleRegistration;
  final double paymentAmount;
  final PaymentFrequency paymentFrequency;
  final DateTime firstDueDate;
  final String? identificationNumber;
  final DateTime? agreementEndDate;
  final bool isActive;

  factory Driver.fromJson(Map<String, dynamic> json) {
    final frequency = switch (json['payment_frequency']) {
      'weekly' => PaymentFrequency.weekly,
      'monthly' => PaymentFrequency.monthly,
      _ => throw const FormatException(
          'Fleet API returned an invalid payment frequency.'),
    };
    if (json['id'] is! int ||
        json['name'] is! String ||
        (json['phone'] != null && json['phone'] is! String) ||
        (json['vehicle_id'] != null && json['vehicle_id'] is! int) ||
        (json['vehicle_registration'] != null &&
            json['vehicle_registration'] is! String) ||
        json['first_due_date'] is! String) {
      throw const FormatException(
          'Fleet API returned an invalid driver record.');
    }
    return Driver(
      id: json['id']! as int,
      name: json['name']! as String,
      phone: json['phone'] as String?,
      vehicleId: json['vehicle_id'] as int?,
      vehicleRegistration: json['vehicle_registration'] as String?,
      paymentAmount: _parseAmount(json['payment_amount']),
      paymentFrequency: frequency,
      firstDueDate: DateTime.parse(json['first_due_date']! as String),
      identificationNumber: json['identification_number'] as String?,
      agreementEndDate: json['agreement_end_date'] == null
          ? null
          : DateTime.parse(json['agreement_end_date'] as String),
      isActive: json['is_active'] as bool? ?? true,
    );
  }
}

class DriverDraft {
  const DriverDraft({
    required this.name,
    required this.phone,
    required this.vehicleId,
    required this.paymentAmount,
    required this.paymentFrequency,
    required this.firstDueDate,
    this.identificationNumber,
    this.agreementEndDate,
  });

  final String name;
  final String? phone;
  final int? vehicleId;
  final double paymentAmount;
  final PaymentFrequency paymentFrequency;
  final DateTime firstDueDate;
  final String? identificationNumber;
  final DateTime? agreementEndDate;

  Map<String, Object?> toJson() => {
        'name': name,
        'phone': phone,
        'vehicle_id': vehicleId,
        'payment_amount': paymentAmount.toStringAsFixed(2),
        'payment_frequency': paymentFrequency.name,
        'first_due_date': _dateOnly(firstDueDate),
        'identification_number': identificationNumber,
        'agreement_end_date':
            agreementEndDate == null ? null : _dateOnly(agreementEndDate!),
      };
}

class DriverEditDraft {
  const DriverEditDraft({
    required this.name,
    required this.phone,
    required this.identificationNumber,
    required this.vehicleId,
    required this.paymentAmount,
    required this.paymentFrequency,
    required this.effectiveDate,
    this.agreementEndDate,
  });

  final String name;
  final String? phone;
  final String? identificationNumber;
  final int vehicleId;
  final double paymentAmount;
  final PaymentFrequency paymentFrequency;
  final DateTime effectiveDate;
  final DateTime? agreementEndDate;

  Map<String, Object?> toJson() => {
        'name': name,
        'phone': phone,
        'identification_number': identificationNumber,
        'vehicle_id': vehicleId,
        'payment_amount': paymentAmount.toStringAsFixed(2),
        'payment_frequency': paymentFrequency.name,
        'effective_date': _dateOnly(effectiveDate),
        'agreement_end_date':
            agreementEndDate == null ? null : _dateOnly(agreementEndDate!),
      };
}

enum PaymentStatus {
  upcoming,
  due,
  partiallyPaid,
  overdue,
  paid;

  String get label => switch (this) {
        PaymentStatus.upcoming => 'Upcoming',
        PaymentStatus.due => 'Due',
        PaymentStatus.partiallyPaid => 'Partially paid',
        PaymentStatus.overdue => 'Overdue',
        PaymentStatus.paid => 'Paid',
      };

  factory PaymentStatus.fromApi(String value) => switch (value) {
        'upcoming' => PaymentStatus.upcoming,
        'due' => PaymentStatus.due,
        'partially_paid' => PaymentStatus.partiallyPaid,
        'overdue' => PaymentStatus.overdue,
        'paid' => PaymentStatus.paid,
        _ => throw FormatException('Unknown payment status: $value'),
      };
}

class PaymentObligation {
  const PaymentObligation({
    required this.id,
    required this.driverId,
    required this.driverName,
    required this.vehicleRegistration,
    required this.dueDate,
    required this.expectedAmount,
    required this.amountReceived,
    required this.outstandingAmount,
    required this.status,
    required this.payments,
    this.vehicleId,
    this.isExcludedFromProjection = false,
  });

  final int id;
  final int? driverId;
  final String driverName;
  final String? vehicleRegistration;
  final DateTime dueDate;
  final double expectedAmount;
  final double amountReceived;
  final double outstandingAmount;
  final PaymentStatus status;
  final List<PaymentRecord> payments;
  final int? vehicleId;
  final bool isExcludedFromProjection;

  factory PaymentObligation.fromJson(Map<String, dynamic> json) {
    if (json['id'] is! int ||
        (json['driver_id'] != null && json['driver_id'] is! int) ||
        json['driver_name'] is! String ||
        (json['vehicle_registration'] != null &&
            json['vehicle_registration'] is! String) ||
        json['due_date'] is! String ||
        json['status'] is! String ||
        json['payments'] is! List) {
      throw const FormatException('Fleet API returned an invalid obligation.');
    }
    return PaymentObligation(
      id: json['id']! as int,
      driverId: json['driver_id'] as int?,
      driverName: json['driver_name']! as String,
      vehicleRegistration: json['vehicle_registration'] as String?,
      dueDate: DateTime.parse(json['due_date']! as String),
      expectedAmount: _parseAmount(json['expected_amount']),
      amountReceived: _parseAmount(json['amount_received']),
      outstandingAmount: _parseAmount(json['outstanding_amount']),
      status: PaymentStatus.fromApi(json['status']! as String),
      payments: (json['payments']! as List).map((item) {
        if (item is! Map<String, dynamic>) {
          throw const FormatException(
              'Fleet API returned an invalid payment record.');
        }
        return PaymentRecord.fromJson(item);
      }).toList(),
      vehicleId: json['vehicle_id'] as int?,
      isExcludedFromProjection:
          json['is_excluded_from_projection'] as bool? ?? false,
    );
  }
}

class PaymentRecord {
  const PaymentRecord({
    required this.id,
    required this.amountReceived,
    required this.paymentDate,
    required this.note,
    required this.confirmedAt,
    this.method = 'other',
    this.receiptReference,
    this.idempotencyKey,
  });

  final int id;
  final double amountReceived;
  final DateTime paymentDate;
  final String? note;
  final DateTime confirmedAt;
  final String method;
  final String? receiptReference;
  final String? idempotencyKey;

  factory PaymentRecord.fromJson(Map<String, dynamic> json) {
    if (json['id'] is! int ||
        json['payment_date'] is! String ||
        json['confirmed_at'] is! String ||
        (json['note'] != null && json['note'] is! String)) {
      throw const FormatException(
          'Fleet API returned an invalid payment record.');
    }
    return PaymentRecord(
      id: json['id']! as int,
      amountReceived: _parseAmount(json['amount_received']),
      paymentDate: DateTime.parse(json['payment_date']! as String),
      note: json['note'] as String?,
      confirmedAt: DateTime.parse(json['confirmed_at']! as String),
      method: json['method'] as String? ?? 'other',
      receiptReference: json['receipt_reference'] as String?,
      idempotencyKey: json['idempotency_key'] as String?,
    );
  }
}

class FleetExpense {
  const FleetExpense(
      {required this.id,
      required this.description,
      required this.category,
      required this.amount,
      required this.expenseDate,
      required this.vehicleId,
      required this.vehicleRegistration,
      this.driverId,
      this.driverName,
      required this.responsibleParty,
      required this.paymentStatus,
      this.note,
      this.receiptReference});
  final int id;
  final String description;
  final String category;
  final double amount;
  final DateTime expenseDate;
  final int? vehicleId;
  final String vehicleRegistration;
  final int? driverId;
  final String? driverName;
  final String responsibleParty;
  final String paymentStatus;
  final String? note;
  final String? receiptReference;
  factory FleetExpense.fromJson(Map<String, dynamic> json) => FleetExpense(
        id: json['id'] as int,
        description: json['description'] as String,
        category: json['category'] as String,
        amount: _parseAmount(json['amount']),
        expenseDate: DateTime.parse(json['expense_date'] as String),
        vehicleId: json['vehicle_id'] as int?,
        vehicleRegistration: json['vehicle_registration'] as String,
        driverId: json['driver_id'] as int?,
        driverName: json['driver_name'] as String?,
        responsibleParty: json['responsible_party'] as String,
        paymentStatus: json['payment_status'] as String,
        note: json['note'] as String?,
        receiptReference: json['receipt_reference'] as String?,
      );
}

class ExpenseDraft {
  const ExpenseDraft(
      {required this.description,
      required this.category,
      required this.amount,
      required this.expenseDate,
      required this.vehicleId,
      this.driverId,
      required this.responsibleParty,
      required this.paymentStatus,
      this.note,
      this.receiptReference});
  final String description;
  final String category;
  final double amount;
  final DateTime expenseDate;
  final int vehicleId;
  final int? driverId;
  final String responsibleParty;
  final String paymentStatus;
  final String? note;
  final String? receiptReference;
  Map<String, Object?> toJson() => {
        'description': description,
        'category': category,
        'amount': amount.toStringAsFixed(2),
        'expense_date': _dateOnly(expenseDate),
        'vehicle_id': vehicleId,
        'driver_id': driverId,
        'responsible_party': responsibleParty,
        'payment_status': paymentStatus,
        'note': note,
        'receipt_reference': receiptReference,
      };
}

class MaintenanceRecord {
  const MaintenanceRecord(
      {required this.id,
      required this.vehicleId,
      required this.vehicleRegistration,
      required this.category,
      required this.description,
      this.serviceDate,
      this.currentMileageKm,
      this.nextServiceMileageKm,
      this.nextServiceDate,
      this.estimatedCost,
      this.actualCost,
      required this.status,
      this.notes});
  final int id;
  final int? vehicleId;
  final String vehicleRegistration;
  final String category;
  final String description;
  final DateTime? serviceDate;
  final int? currentMileageKm;
  final int? nextServiceMileageKm;
  final DateTime? nextServiceDate;
  final double? estimatedCost;
  final double? actualCost;
  final String status;
  final String? notes;
  factory MaintenanceRecord.fromJson(Map<String, dynamic> json) =>
      MaintenanceRecord(
        id: json['id'] as int,
        vehicleId: json['vehicle_id'] as int?,
        vehicleRegistration: json['vehicle_registration'] as String,
        category: json['category'] as String,
        description: json['description'] as String,
        serviceDate: json['service_date'] == null
            ? null
            : DateTime.parse(json['service_date'] as String),
        currentMileageKm: json['current_mileage_km'] as int?,
        nextServiceMileageKm: json['next_service_mileage_km'] as int?,
        nextServiceDate: json['next_service_date'] == null
            ? null
            : DateTime.parse(json['next_service_date'] as String),
        estimatedCost: json['estimated_cost'] == null
            ? null
            : _parseAmount(json['estimated_cost']),
        actualCost: json['actual_cost'] == null
            ? null
            : _parseAmount(json['actual_cost']),
        status: json['status'] as String,
        notes: json['notes'] as String?,
      );
}

class MaintenanceDraft {
  const MaintenanceDraft(
      {required this.vehicleId,
      required this.category,
      required this.description,
      this.serviceDate,
      this.currentMileageKm,
      this.nextServiceMileageKm,
      this.nextServiceDate,
      this.estimatedCost,
      this.notes});
  final int vehicleId;
  final String category;
  final String description;
  final DateTime? serviceDate;
  final int? currentMileageKm;
  final int? nextServiceMileageKm;
  final DateTime? nextServiceDate;
  final double? estimatedCost;
  final String? notes;
  Map<String, Object?> toJson() => {
        'vehicle_id': vehicleId,
        'category': category,
        'description': description,
        'service_date': serviceDate == null ? null : _dateOnly(serviceDate!),
        'current_mileage_km': currentMileageKm,
        'next_service_mileage_km': nextServiceMileageKm,
        'next_service_date':
            nextServiceDate == null ? null : _dateOnly(nextServiceDate!),
        'estimated_cost': estimatedCost?.toStringAsFixed(2),
        'notes': notes,
      };
}

class VehicleDocument {
  const VehicleDocument(
      {required this.id,
      required this.vehicleId,
      required this.vehicleRegistration,
      required this.name,
      this.documentNumber,
      this.issueDate,
      this.expiryDate,
      this.fileReference});
  final int id;
  final int? vehicleId;
  final String vehicleRegistration;
  final String name;
  final String? documentNumber;
  final DateTime? issueDate;
  final DateTime? expiryDate;
  final String? fileReference;
  factory VehicleDocument.fromJson(Map<String, dynamic> json) =>
      VehicleDocument(
        id: json['id'] as int,
        vehicleId: json['vehicle_id'] as int?,
        vehicleRegistration: json['vehicle_registration'] as String,
        name: json['name'] as String,
        documentNumber: json['document_number'] as String?,
        issueDate: json['issue_date'] == null
            ? null
            : DateTime.parse(json['issue_date'] as String),
        expiryDate: json['expiry_date'] == null
            ? null
            : DateTime.parse(json['expiry_date'] as String),
        fileReference: json['file_reference'] as String?,
      );
}

class DocumentDraft {
  const DocumentDraft(
      {required this.vehicleId,
      required this.name,
      this.documentNumber,
      this.issueDate,
      this.expiryDate,
      this.fileReference});
  final int vehicleId;
  final String name;
  final String? documentNumber;
  final DateTime? issueDate;
  final DateTime? expiryDate;
  final String? fileReference;
  Map<String, Object?> toJson() => {
        'vehicle_id': vehicleId,
        'name': name,
        'document_number': documentNumber,
        'issue_date': issueDate == null ? null : _dateOnly(issueDate!),
        'expiry_date': expiryDate == null ? null : _dateOnly(expiryDate!),
        'file_reference': fileReference,
      };
}

class FleetReminder {
  const FleetReminder(
      {required this.id,
      required this.category,
      required this.title,
      required this.description,
      this.dueDate,
      this.dueMileageKm,
      required this.priority,
      required this.status,
      required this.isRead,
      this.vehicleId,
      this.vehicleRegistration,
      this.driverId,
      this.driverName,
      this.maintenanceId,
      this.documentId,
      this.obligationId});
  final int id;
  final String category;
  final String title;
  final String description;
  final DateTime? dueDate;
  final int? dueMileageKm;
  final String priority;
  final String status;
  final bool isRead;
  final int? vehicleId;
  final String? vehicleRegistration;
  final int? driverId;
  final String? driverName;
  final int? maintenanceId;
  final int? documentId;
  final int? obligationId;
  factory FleetReminder.fromJson(Map<String, dynamic> json) => FleetReminder(
        id: json['id'] as int,
        category: json['category'] as String,
        title: json['title'] as String,
        description: json['description'] as String,
        dueDate: json['due_date'] == null
            ? null
            : DateTime.parse(json['due_date'] as String),
        dueMileageKm: json['due_mileage_km'] as int?,
        priority: json['priority'] as String,
        status: json['status'] as String,
        isRead: json['is_read'] as bool,
        vehicleId: json['vehicle_id'] as int?,
        vehicleRegistration: json['vehicle_registration'] as String?,
        driverId: json['driver_id'] as int?,
        driverName: json['driver_name'] as String?,
        maintenanceId: json['maintenance_id'] as int?,
        documentId: json['document_id'] as int?,
        obligationId: json['obligation_id'] as int?,
      );
}

class ReminderDraft {
  const ReminderDraft(
      {required this.title,
      required this.description,
      this.dueDate,
      this.dueMileageKm,
      required this.priority,
      this.vehicleId,
      this.driverId});
  final String title;
  final String description;
  final DateTime? dueDate;
  final int? dueMileageKm;
  final String priority;
  final int? vehicleId;
  final int? driverId;
  Map<String, Object?> toJson() => {
        'category': 'custom',
        'title': title,
        'description': description,
        'due_date': dueDate == null ? null : _dateOnly(dueDate!),
        'due_mileage_km': dueMileageKm,
        'priority': priority,
        'vehicle_id': vehicleId,
        'driver_id': driverId,
      };
}

double _parseAmount(Object? value) {
  if (value is String) {
    final parsed = double.tryParse(value);
    if (parsed != null) return parsed;
  } else if (value is num) {
    return value.toDouble();
  }
  throw const FormatException('Fleet API returned an invalid amount.');
}

String _dateOnly(DateTime value) => '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';
