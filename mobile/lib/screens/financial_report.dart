import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../services/fleet_api.dart';

Future<void> showFinancialReportDialog(BuildContext context, FleetApi api) =>
    showDialog<void>(
      context: context,
      builder: (_) => _FinancialReportDialog(api: api),
    );

class _FinancialReportDialog extends StatefulWidget {
  const _FinancialReportDialog({required this.api});
  final FleetApi api;

  @override
  State<_FinancialReportDialog> createState() => _FinancialReportDialogState();
}

class _FinancialReportDialogState extends State<_FinancialReportDialog> {
  late Future<List<Vehicle>> _vehicles;
  DateTimeRange _range = DateTimeRange(
    start: DateTime(DateTime.now().year, DateTime.now().month),
    end: DateTime.now(),
  );
  int? _vehicleId;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _vehicles = widget.api.fetchVehicles();
  }

  Future<void> _chooseRange() async {
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      initialDateRange: _range,
    );
    if (range == null || !mounted) return;
    setState(() {
      _range = range;
      _error = null;
    });
  }

  Future<void> _generate(List<Vehicle> vehicles) async {
    if (_range.end.difference(_range.start).inDays > 730) {
      setState(() => _error = 'Choose a period of two years or less.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final endOfDay =
          DateTime(_range.end.year, _range.end.month, _range.end.day);
      final selectedVehicles = _vehicleId == null
          ? vehicles
          : vehicles.where((vehicle) => vehicle.id == _vehicleId).toList();
      final performance = await widget.api.fetchVehiclePerformance(
        startDate: _range.start,
        endDate: endOfDay,
      );
      final obligations = await widget.api.fetchPayments();
      final expenses = await widget.api.fetchExpenses(
        startDate: _range.start,
        endDate: endOfDay,
      );
      final vehicleIds = selectedVehicles.map((vehicle) => vehicle.id).toSet();
      final totals = performance
          .where((row) => vehicleIds.contains(row['vehicle_id']))
          .toList();
      final expected = _sum(totals, 'expected_income');
      final collected = _sum(totals, 'collected_income');
      final outstanding = _sum(totals, 'outstanding_payments');
      final reportExpenses = expenses
          .where((expense) =>
              expense.paymentStatus == 'paid' &&
              (expense.vehicleId == null
                  ? _vehicleId == null
                  : vehicleIds.contains(expense.vehicleId)))
          .toList()
        ..sort((a, b) => a.expenseDate.compareTo(b.expenseDate));
      final expenseTotal = reportExpenses.fold<double>(
          0, (total, expense) => total + expense.amount);
      final incomeRows = obligations.where((obligation) {
        return !obligation.isExcludedFromProjection &&
            obligation.dueDate.compareTo(_range.start) >= 0 &&
            obligation.dueDate.compareTo(endOfDay) <= 0 &&
            obligation.vehicleId != null &&
            vehicleIds.contains(obligation.vehicleId);
      }).toList()
        ..sort((a, b) => a.dueDate.compareTo(b.dueDate));
      final pdfBytes = await _buildReport(
        selectedVehicles: selectedVehicles,
        start: _range.start,
        end: endOfDay,
        expected: expected,
        collected: collected,
        outstanding: outstanding,
        expensesTotal: expenseTotal,
        incomeRows: incomeRows,
        expenseRows: reportExpenses,
      );
      if (!mounted) return;
      final vehicleLabel = _vehicleId == null
          ? 'all_vehicles'
          : _safeFilename(selectedVehicles.first.registration);
      final timestamp = _filenameDate(DateTime.now());
      await Printing.sharePdf(
        bytes: pdfBytes,
        filename: 'fleet_overview_${vehicleLabel}_$timestamp.pdf',
      );
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted)
        setState(() => _error = 'Could not generate the PDF: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Financial PDF overview'),
        content: SizedBox(
          width: 440,
          child: FutureBuilder<List<Vehicle>>(
            future: _vehicles,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const SizedBox(
                    height: 100,
                    child: Center(child: CircularProgressIndicator()));
              }
              if (snapshot.hasError) {
                return Text('Could not load vehicles: ${snapshot.error}');
              }
              final vehicles = snapshot.data ?? const <Vehicle>[];
              return Column(mainAxisSize: MainAxisSize.min, children: [
                DropdownButtonFormField<int?>(
                  initialValue: _vehicleId,
                  decoration: const InputDecoration(labelText: 'Vehicle'),
                  items: [
                    const DropdownMenuItem<int?>(
                        value: null, child: Text('All vehicles')),
                    for (final vehicle in vehicles)
                      DropdownMenuItem<int?>(
                          value: vehicle.id, child: Text(vehicle.registration)),
                  ],
                  onChanged: _busy
                      ? null
                      : (value) => setState(() => _vehicleId = value),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _chooseRange,
                    icon: const Icon(Icons.date_range),
                    label: Text(
                        '${_formatDate(_range.start)} – ${_formatDate(_range.end)}'),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(_error!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
                ],
              ]);
            },
          ),
        ),
        actions: [
          TextButton(
              onPressed: _busy ? null : () => Navigator.of(context).pop(),
              child: const Text('Cancel')),
          FilledButton.icon(
            onPressed: _busy
                ? null
                : () async {
                    try {
                      final result = await _vehicles;
                      if (mounted) await _generate(result);
                    } catch (error) {
                      if (mounted) {
                        setState(
                            () => _error = 'Could not load vehicles: $error');
                      }
                    }
                  },
            icon: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.picture_as_pdf),
            label: Text(_busy ? 'Preparing…' : 'Generate and share'),
          ),
        ],
      );
}

Future<Uint8List> _buildReport({
  required List<Vehicle> selectedVehicles,
  required DateTime start,
  required DateTime end,
  required double expected,
  required double collected,
  required double outstanding,
  required double expensesTotal,
  required List<PaymentObligation> incomeRows,
  required List<FleetExpense> expenseRows,
}) async {
  final generatedAt = DateTime.now();
  final document = pw.Document();
  final vehicleTitle = selectedVehicles.isEmpty
      ? 'All vehicles'
      : selectedVehicles.map((vehicle) => vehicle.registration).join(', ');
  document.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4.landscape,
    margin: const pw.EdgeInsets.all(28),
    build: (_) => [
      pw.Text('Fleet financial overview',
          style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold)),
      pw.SizedBox(height: 5),
      pw.Text('Vehicle: $vehicleTitle'),
      pw.Text('Period: ${_formatDate(start)} – ${_formatDate(end)}'),
      pw.Text('Generated: ${_formatDateTime(generatedAt)}'),
      pw.SizedBox(height: 16),
      pw.TableHelper.fromTextArray(
        headers: const [
          'Expected income',
          'Collected',
          'Outstanding',
          'Expenses',
          'Net balance'
        ],
        data: [
          [
            _money(expected),
            _money(collected),
            _money(outstanding),
            _money(expensesTotal),
            _money(collected - expensesTotal),
          ]
        ],
        headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold),
        headerDecoration: const pw.BoxDecoration(color: PdfColors.amber100),
        cellAlignment: pw.Alignment.centerRight,
      ),
      pw.SizedBox(height: 18),
      pw.Text('Expected income by payment date',
          style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold)),
      pw.SizedBox(height: 6),
      pw.TableHelper.fromTextArray(
        headers: const [
          'Due date',
          'Vehicle',
          'Driver',
          'Expected',
          'Received',
          'Outstanding'
        ],
        data: incomeRows.isEmpty
            ? const [
                ['No scheduled income for this period.', '', '', '', '', '']
              ]
            : incomeRows
                .map((obligation) => [
                      _formatDate(obligation.dueDate),
                      obligation.vehicleRegistration ?? '—',
                      obligation.driverName,
                      _money(obligation.expectedAmount),
                      _money(obligation.amountReceived),
                      _money(obligation.outstandingAmount),
                    ])
                .toList(),
        headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold),
        headerDecoration: const pw.BoxDecoration(color: PdfColors.amber100),
        cellStyle: const pw.TextStyle(fontSize: 8),
      ),
      pw.SizedBox(height: 18),
      pw.Text('Paid expenses',
          style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold)),
      pw.SizedBox(height: 6),
      pw.TableHelper.fromTextArray(
        headers: const ['Date', 'Vehicle', 'Category', 'Description', 'Amount'],
        data: expenseRows.isEmpty
            ? const [
                ['No paid expenses for this period.', '', '', '', '']
              ]
            : expenseRows
                .map((expense) => [
                      _formatDate(expense.expenseDate),
                      expense.vehicleRegistration,
                      expense.category,
                      expense.description,
                      _money(expense.amount),
                    ])
                .toList(),
        headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold),
        headerDecoration: const pw.BoxDecoration(color: PdfColors.amber100),
        cellStyle: const pw.TextStyle(fontSize: 8),
      ),
    ],
  ));
  return document.save();
}

double _sum(List<Map<String, dynamic>> rows, String key) =>
    rows.fold<double>(0, (total, row) => total + _number(row[key]));

double _number(Object? value) =>
    value is num ? value.toDouble() : double.tryParse('$value') ?? 0;

String _money(double amount) => '\$${amount.toStringAsFixed(2)}';

String _formatDate(DateTime value) =>
    '${value.day.toString().padLeft(2, '0')}/${value.month.toString().padLeft(2, '0')}/${value.year}';

String _formatDateTime(DateTime value) =>
    '${_formatDate(value)} ${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';

String _filenameDate(DateTime value) =>
    '${value.year}${value.month.toString().padLeft(2, '0')}${value.day.toString().padLeft(2, '0')}_${value.hour.toString().padLeft(2, '0')}${value.minute.toString().padLeft(2, '0')}';

String _safeFilename(String value) =>
    value.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
