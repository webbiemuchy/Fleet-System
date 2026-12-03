import 'package:material_ui/material_ui.dart';

import '../services/fleet_api.dart';

class MaintenancePage extends StatefulWidget {
  const MaintenancePage({required this.api, super.key});
  final FleetApi api;
  @override
  State<MaintenancePage> createState() => _MaintenancePageState();
}

class _MaintenancePageState extends State<MaintenancePage> {
  late Future<List<MaintenanceRecord>> _records;
  @override
  void initState() {
    super.initState();
    _records = widget.api.fetchMaintenance();
  }

  void _reload() {
    setState(() {
      _records = widget.api.fetchMaintenance();
    });
  }

  Future<void> _add() async {
    try {
      final vehicles = await widget.api.fetchVehicles();
      if (!mounted) return;
      final draft = await showModalBottomSheet<MaintenanceDraft>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          builder: (_) => _MaintenanceForm(vehicles: vehicles));
      if (draft == null) return;
      await widget.api.createMaintenance(draft);
      _reload();
      _message('Service schedule saved.');
    } catch (error) {
      _message('Could not save service: $error');
    }
  }

  Future<void> _complete(MaintenanceRecord record) async {
    if (record.vehicleId == null) {
      _message('This vehicle was deleted. The service record is read only.');
      return;
    }
    final controller = TextEditingController(
        text: record.estimatedCost?.toStringAsFixed(2) ?? '');
    final amount = await showDialog<double?>(
        context: context,
        builder: (context) => AlertDialog(
              title: const Text('Complete service'),
              content: TextField(
                  controller: controller,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                      labelText: 'Actual cost', prefixText: '\$ ')),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel')),
                FilledButton(
                    onPressed: () => Navigator.pop(
                        context, double.tryParse(controller.text)),
                    child: const Text('Complete'))
              ],
            ));
    controller.dispose();
    if (amount == null || amount <= 0) return;
    try {
      await widget.api.updateMaintenance(record.id, {
        'status': 'completed',
        'actual_cost': amount.toStringAsFixed(2),
        'service_date': _iso(DateTime.now())
      });
      _reload();
      _message('Service completed and owner cost recorded.');
    } catch (error) {
      _message('Could not complete service: $error');
    }
  }

  void _message(String value) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(value)));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: FutureBuilder<List<MaintenanceRecord>>(
            future: _records,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return _MaintenanceState(
                    message: 'Could not load maintenance: ${snapshot.error}',
                    action: 'Retry',
                    onTap: _reload);
              }
              final rows = snapshot.data ?? [];
              if (rows.isEmpty) {
                return _MaintenanceState(
                    message:
                        'No service records yet. Schedule maintenance to keep vehicle history here.',
                    action: 'Schedule service',
                    onTap: _add);
              }
              final open = rows
                  .where((record) =>
                      record.status == 'scheduled' ||
                      record.status == 'in_progress')
                  .length;
              return RefreshIndicator(
                  onRefresh: () async => _reload(),
                  child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 100),
                      children: [
                        Row(children: [
                          Expanded(
                              child: _Summary(
                                  label: 'Open services', value: '$open')),
                          const SizedBox(width: 8),
                          Expanded(
                              child: _Summary(
                                  label: 'Completed',
                                  value:
                                      '${rows.where((r) => r.status == 'completed').length}'))
                        ]),
                        const SizedBox(height: 12),
                        for (final item in rows)
                          Card(
                              child: ListTile(
                            leading: CircleAvatar(
                                child: Icon(
                                    item.status == 'completed'
                                        ? Icons.check
                                        : Icons.build_outlined,
                                    color: const Color(0xFFF2B544))),
                            title: Text(item.description),
                            subtitle: Text(
                                '${item.vehicleRegistration} · ${item.category}\n${item.status.toUpperCase()}${item.nextServiceDate == null ? '' : ' · due ${_date(item.nextServiceDate!)}'}${item.nextServiceMileageKm == null ? '' : ' · ${item.nextServiceMileageKm} km'}\n${item.actualCost == null ? 'Estimate ${_money(item.estimatedCost)}' : 'Actual ${_money(item.actualCost)}'}'),
                            isThreeLine: true,
                            trailing: item.vehicleId == null ||
                                    item.status == 'completed' ||
                                    item.status == 'cancelled'
                                ? null
                                : IconButton(
                                    tooltip: 'Mark service completed',
                                    onPressed: () => _complete(item),
                                    icon:
                                        const Icon(Icons.check_circle_outline)),
                          )),
                      ]));
            }),
        floatingActionButton: FloatingActionButton.extended(
            onPressed: _add,
            icon: const Icon(Icons.add),
            label: const Text('Schedule service')),
      );
}

class _MaintenanceForm extends StatefulWidget {
  const _MaintenanceForm({required this.vehicles});
  final List<Vehicle> vehicles;
  @override
  State<_MaintenanceForm> createState() => _MaintenanceFormState();
}

class _MaintenanceFormState extends State<_MaintenanceForm> {
  final _form = GlobalKey<FormState>();
  final _description = TextEditingController();
  final _currentKm = TextEditingController();
  final _nextKm = TextEditingController();
  final _estimate = TextEditingController();
  final _notes = TextEditingController();
  int? _vehicleId;
  String _category = 'service';
  DateTime? _serviceDate;
  DateTime? _nextDate;
  @override
  void dispose() {
    _description.dispose();
    _currentKm.dispose();
    _nextKm.dispose();
    _estimate.dispose();
    _notes.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_form.currentState!.validate() || _vehicleId == null) return;
    Navigator.pop(
        context,
        MaintenanceDraft(
            vehicleId: _vehicleId!,
            category: _category,
            description: _description.text.trim(),
            serviceDate: _serviceDate,
            currentMileageKm: int.tryParse(_currentKm.text),
            nextServiceMileageKm: int.tryParse(_nextKm.text),
            nextServiceDate: _nextDate,
            estimatedCost: double.tryParse(_estimate.text),
            notes: _notes.text.trim().isEmpty ? null : _notes.text.trim()));
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
          20, 18, 20, MediaQuery.viewInsetsOf(context).bottom + 20),
      child: Form(
          key: _form,
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Schedule service',
                    style: Theme.of(context).textTheme.titleLarge),
                DropdownButtonFormField<int>(
                    initialValue: _vehicleId,
                    decoration: const InputDecoration(labelText: 'Vehicle'),
                    items: [
                      for (final v in widget.vehicles)
                        DropdownMenuItem(
                            value: v.id, child: Text(v.registration))
                    ],
                    onChanged: (v) => setState(() => _vehicleId = v),
                    validator: (v) => v == null ? 'Choose a vehicle' : null),
                DropdownButtonFormField<String>(
                    initialValue: _category,
                    decoration: const InputDecoration(labelText: 'Category'),
                    items: const [
                      DropdownMenuItem(
                          value: 'service', child: Text('Routine service')),
                      DropdownMenuItem(value: 'oil', child: Text('Oil change')),
                      DropdownMenuItem(
                          value: 'brakes', child: Text('Brake inspection')),
                      DropdownMenuItem(value: 'tyres', child: Text('Tyres')),
                      DropdownMenuItem(value: 'repair', child: Text('Repair')),
                      DropdownMenuItem(value: 'other', child: Text('Other'))
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _category = v);
                    }),
                TextFormField(
                    controller: _description,
                    decoration: const InputDecoration(labelText: 'Description'),
                    validator: (v) =>
                        v == null || v.trim().isEmpty ? 'Required' : null),
                TextFormField(
                  controller: _currentKm,
                  keyboardType: TextInputType.number,
                  decoration:
                      const InputDecoration(labelText: 'Current mileage (km)'),
                ),
                TextFormField(
                  controller: _nextKm,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText: 'Next service at mileage (km)'),
                ),
                OutlinedButton(
                    onPressed: () async {
                      final d = await showDatePicker(
                          context: context,
                          initialDate: _serviceDate ?? DateTime.now(),
                          firstDate: DateTime(2000),
                          lastDate: DateTime(2100));
                      if (d != null) setState(() => _serviceDate = d);
                    },
                    child: Text(_serviceDate == null
                        ? 'Service date (optional)'
                        : 'Service date: ${_date(_serviceDate!)}')),
                OutlinedButton(
                    onPressed: () async {
                      final d = await showDatePicker(
                          context: context,
                          initialDate: _nextDate ??
                              DateTime.now().add(const Duration(days: 90)),
                          firstDate: DateTime(2000),
                          lastDate: DateTime(2100));
                      if (d != null) setState(() => _nextDate = d);
                    },
                    child: Text(_nextDate == null
                        ? 'Next service date (optional)'
                        : 'Next service: ${_date(_nextDate!)}')),
                TextFormField(
                    controller: _estimate,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                        labelText: 'Estimated cost', prefixText: '\$ ')),
                TextFormField(
                    controller: _notes,
                    decoration:
                        const InputDecoration(labelText: 'Notes (optional)')),
                const SizedBox(height: 12),
                FilledButton(
                    onPressed: _submit, child: const Text('Save schedule')),
              ])));
}

class _Summary extends StatelessWidget {
  const _Summary({required this.label, required this.value});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Card(
      child: ListTile(
          title: Text(label),
          subtitle:
              Text(value, style: Theme.of(context).textTheme.titleLarge)));
}

class _MaintenanceState extends StatelessWidget {
  const _MaintenanceState(
      {required this.message, required this.action, required this.onTap});
  final String message, action;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Center(
      child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(message, textAlign: TextAlign.center),
            TextButton(onPressed: onTap, child: Text(action))
          ])));
}

String _money(double? amount) =>
    amount == null ? 'No estimate' : '\$${amount.toStringAsFixed(2)}';
String _date(DateTime date) =>
    '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
String _iso(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
