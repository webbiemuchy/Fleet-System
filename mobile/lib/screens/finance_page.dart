import 'package:material_ui/material_ui.dart';

import '../services/fleet_api.dart';
import 'expenses_page.dart';
import 'financial_report.dart';
import 'payments_page.dart';

class FinancePage extends StatelessWidget {
  const FinancePage({required this.api, super.key});
  final FleetApi api;

  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 3,
        child: Column(children: [
          const TabBar(tabs: [
            Tab(text: 'Payments'),
            Tab(text: 'Expenses'),
            Tab(text: 'Reports')
          ]),
          Expanded(
              child: TabBarView(children: [
            PaymentsPage(api: api),
            ExpensesPage(api: api),
            _VehicleReports(api: api),
          ])),
        ]),
      );
}

class _VehicleReports extends StatefulWidget {
  const _VehicleReports({required this.api});
  final FleetApi api;
  @override
  State<_VehicleReports> createState() => _VehicleReportsState();
}

class _VehicleReportsState extends State<_VehicleReports> {
  late Future<List<Map<String, dynamic>>> _report;
  @override
  void initState() {
    super.initState();
    _report = widget.api.fetchVehiclePerformance();
  }

  void _reload() {
    setState(() {
      _report = widget.api.fetchVehiclePerformance();
    });
  }

  @override
  Widget build(BuildContext context) => Column(children: [
        Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                    onPressed: () =>
                        showFinancialReportDialog(context, widget.api),
                    icon: const Icon(Icons.picture_as_pdf_outlined),
                    label: const Text('Generate PDF overview')))),
        Expanded(
            child: FutureBuilder<List<Map<String, dynamic>>>(
          future: _report,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text('Could not load reports: ${snapshot.error}',
                    textAlign: TextAlign.center),
                TextButton(onPressed: _reload, child: const Text('Retry'))
              ]));
            }
            final rows = snapshot.data ?? [];
            if (rows.isEmpty) {
              return const Center(
                  child: Text('Add a vehicle to see performance reports.'));
            }
            return ListView(padding: const EdgeInsets.all(16), children: [
              Text('Vehicle performance',
                  style: Theme.of(context).textTheme.titleLarge),
              const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                      'Collected income less paid owner expenses. This is not accounting profit.')),
              for (final row in rows)
                Card(
                    child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                  '${row['registration']} · ${row['make']} ${row['model']}',
                                  style:
                                      Theme.of(context).textTheme.titleMedium),
                              const SizedBox(height: 10),
                              _ReportLine(
                                  label: 'Expected income',
                                  amount: row['expected_income']),
                              _ReportLine(
                                  label: 'Collected',
                                  amount: row['collected_income']),
                              _ReportLine(
                                  label: 'Outstanding',
                                  amount: row['outstanding_payments']),
                              _ReportLine(
                                  label: 'Owner expenses',
                                  amount: row['owner_expenses']),
                              _ReportLine(
                                  label: 'Maintenance',
                                  amount: row['maintenance_expenses']),
                              const Divider(),
                              _ReportLine(
                                  label: 'Operating balance',
                                  amount: row['net_operating_balance'],
                                  bold: true),
                            ]))),
            ]);
          },
        )),
      ]);
}

class _ReportLine extends StatelessWidget {
  const _ReportLine(
      {required this.label, required this.amount, this.bold = false});
  final String label;
  final Object? amount;
  final bool bold;
  @override
  Widget build(BuildContext context) {
    final number = amount is num
        ? (amount as num).toDouble()
        : double.tryParse('$amount') ?? 0;
    final style = bold
        ? Theme.of(context).textTheme.titleSmall
        : Theme.of(context).textTheme.bodyMedium;
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Expanded(child: Text(label, style: style)),
          Text('\$${number.toStringAsFixed(2)}', style: style)
        ]));
  }
}
