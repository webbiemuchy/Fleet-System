import 'package:material_ui/material_ui.dart';

import '../services/fleet_api.dart';

class DriversPage extends StatefulWidget {
  const DriversPage({required this.api, super.key});

  final FleetApi api;

  @override
  State<DriversPage> createState() => _DriversPageState();
}

class _DriversPageState extends State<DriversPage> {
  late Future<List<Driver>> _drivers;

  @override
  void initState() {
    super.initState();
    _drivers = widget.api.fetchDrivers();
  }

  void _reload() {
    setState(() {
      _drivers = widget.api.fetchDrivers();
    });
  }

  Future<void> _addDriver() async {
    List<Vehicle> vehicles;
    try {
      vehicles = await widget.api.fetchVehicles(availableOnly: true);
    } catch (error) {
      _showMessage('Could not load vehicles: $error');
      return;
    }
    if (vehicles.isEmpty) {
      _showMessage(
          'Add an active vehicle with no driver before adding a driver.');
      return;
    }
    if (!mounted) return;
    final draft = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => DriverFormSheet(vehicles: vehicles),
    );
    if (draft == null || !mounted) return;
    try {
      await widget.api.createDriver(draft as DriverDraft);
      if (!mounted) return;
      _reload();
      _showMessage('Driver added. Payment obligations have been scheduled.');
    } catch (error) {
      _showMessage('Could not add driver: $error');
    }
  }

  Future<void> _editDriver(Driver driver) async {
    try {
      final all = await widget.api.fetchVehicles(includeInactive: true);
      final free = await widget.api.fetchVehicles(availableOnly: true);
      final vehicles = [
        ...free,
        ...all.where(
            (v) => v.id == driver.vehicleId && !free.any((f) => f.id == v.id))
      ];
      if (!mounted) return;
      final draft = await showModalBottomSheet<Object>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => DriverFormSheet(vehicles: vehicles, driver: driver),
      );
      if (draft == null || !mounted) return;
      await widget.api.editDriver(driver.id, draft as DriverEditDraft);
      _reload();
      _showMessage('Driver details and agreement updated.');
    } catch (error) {
      _showMessage('Could not update driver: $error');
    }
  }

  Future<void> _assignVehicle(Driver driver) async {
    try {
      final vehicles = await widget.api.fetchVehicles(availableOnly: true);
      if (!mounted) return;
      final choice = await showModalBottomSheet<(int, DateTime)>(
        context: context,
        useSafeArea: true,
        builder: (_) => _AssignVehicleSheet(vehicles: vehicles),
      );
      if (choice == null) return;
      await widget.api.assignDriver(driver.id, choice.$1, choice.$2);
      _reload();
      _showMessage(
          'Vehicle assignment saved. Previous assignment history is retained.');
    } catch (error) {
      _showMessage('Could not assign vehicle: $error');
    }
  }

  Future<void> _deleteDriver(Driver driver) async {
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
              title: const Text('Delete driver permanently?'),
              content: Text(
                  'Delete ${driver.name}? Payment and assignment history will remain with the name saved as a historical label. Contact and identification details will be removed.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('Cancel')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('Delete permanently'))
              ],
            ));
    if (confirmed != true) return;
    try {
      await widget.api.archiveDriver(driver.id);
      _reload();
    } catch (error) {
      _showMessage('Could not archive driver: $error');
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: FutureBuilder<List<Driver>>(
        future: _drivers,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return _LoadError(
              message: 'Could not load drivers: ${snapshot.error}',
              onRetry: _reload,
            );
          }
          final drivers = snapshot.data ?? const <Driver>[];
          if (drivers.isEmpty) {
            return const _EmptyDrivers();
          }
          return RefreshIndicator(
            onRefresh: () async => _reload(),
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
              itemCount: drivers.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, index) => _DriverCard(
                driver: drivers[index],
                onAssign: () => _assignVehicle(drivers[index]),
                onEdit: () => _editDriver(drivers[index]),
                onDelete: () => _deleteDriver(drivers[index]),
              ),
            ),
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addDriver,
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('Add Driver'),
      ),
    );
  }
}

class _AssignVehicleSheet extends StatefulWidget {
  const _AssignVehicleSheet({required this.vehicles});
  final List<Vehicle> vehicles;
  @override
  State<_AssignVehicleSheet> createState() => _AssignVehicleSheetState();
}

class _AssignVehicleSheetState extends State<_AssignVehicleSheet> {
  int? _vehicleId;
  DateTime _startDate = DateUtils.dateOnly(DateTime.now());
  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(
            20, 20, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Assign vehicle',
                  style: Theme.of(context).textTheme.titleLarge),
              DropdownButton<int>(
                  value: _vehicleId,
                  hint: const Text('Choose a vehicle'),
                  isExpanded: true,
                  items: [
                    for (final vehicle in widget.vehicles)
                      DropdownMenuItem(
                          value: vehicle.id,
                          child: Text(
                              '${vehicle.registration} · ${vehicle.make} ${vehicle.model}'))
                  ],
                  onChanged: (value) => setState(() => _vehicleId = value)),
              OutlinedButton(
                  onPressed: () async {
                    final value = await showDatePicker(
                        context: context,
                        initialDate: _startDate,
                        firstDate: DateTime(2000),
                        lastDate: DateTime(2100));
                    if (value != null) setState(() => _startDate = value);
                  },
                  child: Text('Assignment starts ${_formatDate(_startDate)}')),
              FilledButton(
                  onPressed: _vehicleId == null
                      ? null
                      : () => Navigator.pop(context, (_vehicleId!, _startDate)),
                  child: const Text('Save assignment')),
            ]),
      );
}

class DriverFormSheet extends StatefulWidget {
  const DriverFormSheet({required this.vehicles, this.driver, super.key});

  final List<Vehicle> vehicles;
  final Driver? driver;

  @override
  State<DriverFormSheet> createState() => _DriverFormSheetState();
}

class _DriverFormSheetState extends State<DriverFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _phoneController;
  late final TextEditingController _amountController;
  late final TextEditingController _idController;
  late int? _vehicleId;
  late PaymentFrequency _frequency;
  late DateTime _firstDueDate;
  DateTime? _agreementEndDate;

  @override
  void initState() {
    super.initState();
    final driver = widget.driver;
    _nameController = TextEditingController(text: driver?.name ?? '');
    _phoneController = TextEditingController(text: driver?.phone ?? '');
    _amountController = TextEditingController(
        text: driver?.paymentAmount.toStringAsFixed(2) ?? '');
    _idController =
        TextEditingController(text: driver?.identificationNumber ?? '');
    _vehicleId = driver?.vehicleId;
    _frequency = driver?.paymentFrequency ?? PaymentFrequency.weekly;
    _firstDueDate = DateUtils.dateOnly(DateTime.now());
    _agreementEndDate = driver?.agreementEndDate;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    _amountController.dispose();
    _idController.dispose();
    super.dispose();
  }

  String? _validateAmount(String? value) {
    final amount = double.tryParse(value?.trim() ?? '');
    if (amount == null || !amount.isFinite || amount <= 0) {
      return 'Enter an amount greater than zero';
    }
    if ((amount * 100).round() != amount * 100) {
      return 'Use no more than two decimal places';
    }
    return null;
  }

  Future<void> _chooseDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _firstDueDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: 'Select the first payment due date',
    );
    if (selected != null) setState(() => _firstDueDate = selected);
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    final driver = widget.driver;
    if (driver != null) {
      Navigator.of(context).pop(DriverEditDraft(
        name: _nameController.text.trim(),
        phone: _phoneController.text.trim().isEmpty
            ? null
            : _phoneController.text.trim(),
        identificationNumber: _idController.text.trim().isEmpty
            ? null
            : _idController.text.trim(),
        vehicleId: _vehicleId!,
        paymentAmount: double.parse(_amountController.text.trim()),
        paymentFrequency: _frequency,
        effectiveDate: _firstDueDate,
        agreementEndDate: _agreementEndDate,
      ));
      return;
    }
    Navigator.of(context).pop(
      DriverDraft(
        name: _nameController.text.trim(),
        phone: _phoneController.text.trim().isEmpty
            ? null
            : _phoneController.text.trim(),
        vehicleId: _vehicleId,
        paymentAmount: double.parse(_amountController.text.trim()),
        paymentFrequency: _frequency,
        firstDueDate: _firstDueDate,
        identificationNumber: _idController.text.trim().isEmpty
            ? null
            : _idController.text.trim(),
        agreementEndDate: _agreementEndDate,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        20,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.driver == null ? 'Add Driver' : 'Edit Driver',
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            TextFormField(
              controller: _nameController,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Driver name',
                border: OutlineInputBorder(),
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Enter a driver name'
                  : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _phoneController,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'Phone (optional)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _idController,
              decoration: const InputDecoration(
                  labelText: 'Identification number (optional)',
                  border: OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              initialValue: _vehicleId,
              decoration: const InputDecoration(
                labelText: 'Vehicle',
                border: OutlineInputBorder(),
              ),
              items: [
                for (final vehicle in widget.vehicles)
                  DropdownMenuItem<int>(
                    value: vehicle.id,
                    child: Text(vehicle.registration),
                  ),
              ],
              validator: (value) =>
                  value == null ? 'Choose a free vehicle' : null,
              onChanged: (value) => setState(() => _vehicleId = value),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _amountController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Agreed payment amount',
                prefixText: '\$ ',
                border: OutlineInputBorder(),
              ),
              validator: _validateAmount,
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<PaymentFrequency>(
              initialValue: _frequency,
              decoration: const InputDecoration(
                labelText: 'Payment schedule',
                border: OutlineInputBorder(),
              ),
              items: [
                for (final frequency in PaymentFrequency.values)
                  DropdownMenuItem(
                    value: frequency,
                    child: Text(frequency.label),
                  ),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _frequency = value);
              },
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _chooseDate,
              icon: const Icon(Icons.calendar_today_outlined),
              label: Text(widget.driver == null
                  ? 'First due: ${_formatDate(_firstDueDate)}'
                  : 'New agreement starts: ${_formatDate(_firstDueDate)}'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () async {
                final selected = await showDatePicker(
                    context: context,
                    initialDate: _agreementEndDate ??
                        _firstDueDate.add(const Duration(days: 180)),
                    firstDate: _firstDueDate,
                    lastDate: DateTime(2100),
                    helpText: 'Optional agreement end date');
                if (selected != null) {
                  setState(() => _agreementEndDate = selected);
                }
              },
              icon: const Icon(Icons.event_busy_outlined),
              label: Text(_agreementEndDate == null
                  ? 'No agreement end date'
                  : 'Agreement ends: ${_formatDate(_agreementEndDate!)}'),
            ),
            const SizedBox(height: 8),
            Text(
              'Payment schedules are reminders only. Record payments after you receive them directly.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            FilledButton(
                onPressed: _submit,
                child:
                    Text(widget.driver == null ? 'Add Driver' : 'Save Driver')),
          ],
        ),
      ),
    );
  }
}

class _DriverCard extends StatelessWidget {
  const _DriverCard(
      {required this.driver,
      required this.onAssign,
      required this.onEdit,
      required this.onDelete});

  final Driver driver;
  final VoidCallback onAssign;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        leading: CircleAvatar(child: Text(driver.name.characters.first)),
        title: Text(driver.name),
        subtitle: Text(
          '${driver.vehicleRegistration ?? 'No vehicle'}'
          '${driver.phone == null ? '' : ' · ${driver.phone}'}\n'
          '${_formatMoney(driver.paymentAmount)} ${driver.paymentFrequency.label.toLowerCase()}'
          ' · first due ${_formatDate(driver.firstDueDate)}',
        ),
        isThreeLine: true,
        trailing: PopupMenuButton<String>(
            onSelected: (value) {
              if (value == 'assign') onAssign();
              if (value == 'edit') onEdit();
              if (value == 'delete') onDelete();
            },
            itemBuilder: (_) => const [
                  PopupMenuItem(value: 'assign', child: Text('Assign vehicle')),
                  PopupMenuItem(value: 'edit', child: Text('Edit driver')),
                  PopupMenuItem(
                      value: 'delete', child: Text('Delete permanently'))
                ]),
      ),
    );
  }
}

class _EmptyDrivers extends StatelessWidget {
  const _EmptyDrivers();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.people_outline, size: 48),
            const SizedBox(height: 12),
            Text('No drivers yet',
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 6),
            const Text(
              'Add a driver and their payment agreement to schedule obligations.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class _LoadError extends StatelessWidget {
  const _LoadError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(message, textAlign: TextAlign.center),
            TextButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

String _formatMoney(double amount) => '\$${amount.toStringAsFixed(2)}';

String _formatDate(DateTime date) => '${date.day.toString().padLeft(2, '0')}/'
    '${date.month.toString().padLeft(2, '0')}/${date.year}';
