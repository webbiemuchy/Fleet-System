import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../services/fleet_api.dart';
import '../services/photo_picker.dart';

class VehiclesPage extends StatefulWidget {
  const VehiclesPage({required this.api, super.key});

  final FleetApi api;

  @override
  State<VehiclesPage> createState() => _VehiclesPageState();
}

String _formatDate(DateTime value) =>
    '${value.day.toString().padLeft(2, '0')}/${value.month.toString().padLeft(2, '0')}/${value.year}';

class _VehiclesPageState extends State<VehiclesPage> {
  final _searchController = TextEditingController();
  String _statusFilter = 'all';
  late Future<List<Vehicle>> _vehicles;

  @override
  void initState() {
    super.initState();
    _vehicles = _loadVehicles();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _reload() {
    setState(() {
      _vehicles = _loadVehicles();
    });
  }

  Future<List<Vehicle>> _loadVehicles() async {
    final search = _searchController.text.trim().toLowerCase();
    final status = _statusFilter;
    return widget.api.fetchVehicles(search: search, status: status);
  }

  Future<void> _showVehicleForm({Vehicle? vehicle}) async {
    final draft = await showModalBottomSheet<VehicleDraft>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => VehicleFormSheet(vehicle: vehicle),
    );
    if (draft == null || !mounted) return;
    try {
      if (vehicle == null) {
        await widget.api.createVehicle(draft);
      } else {
        await widget.api.updateVehicle(vehicle.id, draft);
      }
      if (!mounted) return;
      _reload();
      _showMessage(vehicle == null ? 'Vehicle added.' : 'Vehicle updated.');
    } catch (error) {
      _showMessage('Could not save vehicle: $error');
    }
  }

  Future<void> _deleteVehicle(Vehicle vehicle) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete vehicle permanently?'),
        content: Text(
            'Delete ${vehicle.registration}? Expenses, documents, maintenance, payment and assignment history will remain with this registration saved as a historical label.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete permanently'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.api.deleteVehicle(vehicle.id);
      if (!mounted) return;
      _reload();
      _showMessage('Vehicle deleted. Historical records were retained.');
    } catch (error) {
      _showMessage('Could not delete vehicle: $error');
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
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _searchController,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _reload(),
                        decoration: const InputDecoration(
                          hintText: 'Search registration, make or model',
                          prefixIcon: Icon(Icons.search),
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      tooltip: 'Search vehicles',
                      onPressed: _reload,
                      icon: const Icon(Icons.search),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: DropdownButton<String>(
                    value: _statusFilter,
                    isExpanded: true,
                    underline: const SizedBox.shrink(),
                    items: [
                      const DropdownMenuItem(
                        value: 'all',
                        child: Text('All statuses'),
                      ),
                      for (final status in VehicleStatus.values)
                        DropdownMenuItem(
                          value: status.name,
                          child: Text(status.label),
                        ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() => _statusFilter = value);
                      _reload();
                    },
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: FutureBuilder<List<Vehicle>>(
              future: _vehicles,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: const [
                      SizedBox(height: 100),
                      Center(child: CircularProgressIndicator()),
                    ],
                  );
                }
                if (snapshot.hasError) {
                  return ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(24),
                    children: [
                      const SizedBox(height: 60),
                      const Icon(Icons.cloud_off_outlined, size: 44),
                      const SizedBox(height: 12),
                      Text(
                        'Could not load vehicles: ${snapshot.error}',
                        textAlign: TextAlign.center,
                      ),
                      Center(
                        child: TextButton.icon(
                          onPressed: _reload,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Retry'),
                        ),
                      ),
                    ],
                  );
                }
                final vehicles = snapshot.data ?? const <Vehicle>[];
                if (vehicles.isEmpty) {
                  return ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(24),
                    children: const [
                      SizedBox(height: 60),
                      Icon(Icons.directions_car_outlined, size: 48),
                      SizedBox(height: 12),
                      Text(
                        'No vehicles found. Add a vehicle to get started.',
                        textAlign: TextAlign.center,
                      ),
                    ],
                  );
                }
                return ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  children: [
                    for (final vehicle in vehicles)
                      _VehicleCard(
                        vehicle: vehicle,
                        onEdit: () => _showVehicleForm(vehicle: vehicle),
                        onDelete: () => _deleteVehicle(vehicle),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showVehicleForm,
        icon: const Icon(Icons.add),
        label: const Text('Add vehicle'),
      ),
    );
  }
}

class _VehicleCard extends StatelessWidget {
  const _VehicleCard({
    required this.vehicle,
    required this.onEdit,
    required this.onDelete,
  });

  final Vehicle vehicle;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final statusColor = switch (vehicle.status) {
      VehicleStatus.active => const Color(0xFF27875F),
      VehicleStatus.maintenance => const Color(0xFFB36B00),
      VehicleStatus.inactive => colorScheme.onSurfaceVariant,
    };
    final odometer = vehicle.odometerKm == null
        ? 'Odometer not set'
        : '${vehicle.odometerKm} km';
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 8, 12),
        child: Column(
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: colorScheme.primaryContainer,
                  foregroundColor: colorScheme.onPrimaryContainer,
                  child: const Icon(Icons.directions_car_outlined),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        vehicle.registration,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text('${vehicle.year} ${vehicle.make} ${vehicle.model}'),
                    ],
                  ),
                ),
                if (vehicle.id > 0)
                  PopupMenuButton<String>(
                    tooltip: 'Vehicle actions',
                    onSelected: (action) {
                      if (action == 'edit') onEdit();
                      if (action == 'delete') onDelete();
                    },
                    itemBuilder: (context) => const [
                      PopupMenuItem(value: 'edit', child: Text('Edit')),
                      PopupMenuItem(value: 'delete', child: Text('Delete')),
                    ],
                  ),
              ],
            ),
            const Divider(height: 20),
            Row(
              children: [
                Icon(Icons.speed_outlined,
                    size: 18, color: colorScheme.secondary),
                const SizedBox(width: 6),
                Text(odometer),
                const Spacer(),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    child: Text(
                      vehicle.status.label,
                      style: TextStyle(
                        color: statusColor,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class VehicleFormSheet extends StatefulWidget {
  const VehicleFormSheet({this.vehicle, super.key});

  final Vehicle? vehicle;

  @override
  State<VehicleFormSheet> createState() => _VehicleFormSheetState();
}

class _VehicleFormSheetState extends State<VehicleFormSheet> {
  static const _checklistLabels = <String>[
    'Tyres and spare',
    'Lights and indicators',
    'Brakes',
    'Mirrors and windscreen',
    'Bodywork',
    'Safety equipment',
    'Documents'
  ];

  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _registration;
  late final TextEditingController _make;
  late final TextEditingController _model;
  late final TextEditingController _year;
  late final TextEditingController _odometer;
  late final TextEditingController _type;
  late final TextEditingController _notes;
  late final TextEditingController _vin;
  late final TextEditingController _chassis;
  late final TextEditingController _colour;
  late final TextEditingController _fuel;
  late final TextEditingController _weeklyRent;
  String? _photoData;
  DateTime? _purchaseDate;
  DateTime? _licenseExpiry;
  DateTime? _insuranceExpiry;
  late Map<String, bool> _checklist;
  late VehicleStatus _status;

  @override
  void initState() {
    super.initState();
    final vehicle = widget.vehicle;
    _registration = TextEditingController(text: vehicle?.registration ?? '');
    _make = TextEditingController(text: vehicle?.make ?? '');
    _model = TextEditingController(text: vehicle?.model ?? '');
    _year = TextEditingController(text: vehicle?.year.toString() ?? '');
    _odometer = TextEditingController(
      text: vehicle?.odometerKm?.toString() ?? '',
    );
    _type = TextEditingController(text: vehicle?.vehicleType ?? '');
    _notes = TextEditingController(text: vehicle?.notes ?? '');
    _vin = TextEditingController(text: vehicle?.vin ?? '');
    _chassis = TextEditingController(text: vehicle?.chassisNumber ?? '');
    _colour = TextEditingController(text: vehicle?.colour ?? '');
    _fuel = TextEditingController(text: vehicle?.fuelType ?? '');
    _weeklyRent = TextEditingController(
      text: vehicle?.weeklyRentAmount?.toStringAsFixed(2) ?? '',
    );
    _photoData = vehicle?.photoData;
    _purchaseDate = vehicle?.purchaseDate;
    _licenseExpiry = vehicle?.licenseExpiry;
    _insuranceExpiry = vehicle?.insuranceExpiry;
    _checklist = {
      for (final label in _checklistLabels)
        label: vehicle?.checklist[label] ?? false
    };
    _status = vehicle?.status ?? VehicleStatus.active;
  }

  @override
  void dispose() {
    _registration.dispose();
    _make.dispose();
    _model.dispose();
    _year.dispose();
    _odometer.dispose();
    _type.dispose();
    _notes.dispose();
    _vin.dispose();
    _chassis.dispose();
    _colour.dispose();
    _fuel.dispose();
    _weeklyRent.dispose();
    super.dispose();
  }

  String? _requiredText(String? value) =>
      value == null || value.trim().isEmpty ? 'Required' : null;

  String? _validYear(String? value) {
    final parsed = int.tryParse(value ?? '');
    if (parsed == null || parsed < 1886 || parsed > 2100) {
      return 'Enter a year from 1886 to 2100';
    }
    return null;
  }

  String? _validOdometer(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    final parsed = int.tryParse(value);
    if (parsed == null || parsed < 0) return 'Enter a non-negative number';
    return null;
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.of(context).pop(
      VehicleDraft(
        registration: _registration.text.trim().toUpperCase(),
        make: _make.text.trim(),
        model: _model.text.trim(),
        year: int.parse(_year.text),
        status: _status,
        odometerKm:
            _odometer.text.trim().isEmpty ? null : int.parse(_odometer.text),
        vehicleType: _type.text.trim().isEmpty ? null : _type.text.trim(),
        purchaseDate: _purchaseDate,
        licenseExpiry: _licenseExpiry,
        insuranceExpiry: _insuranceExpiry,
        notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
        vin: _vin.text.trim().isEmpty ? null : _vin.text.trim(),
        chassisNumber:
            _chassis.text.trim().isEmpty ? null : _chassis.text.trim(),
        colour: _colour.text.trim().isEmpty ? null : _colour.text.trim(),
        checklist: _checklist,
        fuelType: _fuel.text.trim().isEmpty ? null : _fuel.text.trim(),
        weeklyRentAmount: _weeklyRent.text.trim().isEmpty
            ? null
            : double.parse(_weeklyRent.text.trim()),
        photoData: _photoData,
      ),
    );
  }

  Future<void> _choosePhoto() async {
    try {
      final bytes = await pickPhotoBytes();
      if (bytes == null || !mounted) return;
      setState(() => _photoData = encodeProfilePhoto(bytes, maxDimension: 720));
    } on FormatException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.vehicle != null;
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
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              editing ? 'Edit vehicle' : 'Add vehicle',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 16),
            Center(
                child: Column(children: [
              ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: _photoData == null
                      ? Container(
                          width: 140,
                          height: 88,
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHighest,
                          child: const Icon(Icons.directions_car_outlined,
                              size: 36))
                      : Image.memory(base64Decode(_photoData!.split(',').last),
                          width: 140, height: 88, fit: BoxFit.cover)),
              TextButton.icon(
                  onPressed: _choosePhoto,
                  icon: const Icon(Icons.add_a_photo_outlined),
                  label: Text(_photoData == null
                      ? 'Add vehicle photo'
                      : 'Change photo')),
              if (_photoData != null)
                TextButton(
                    onPressed: () => setState(() => _photoData = null),
                    child: const Text('Remove photo')),
            ])),
            const SizedBox(height: 8),
            TextFormField(
              controller: _registration,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: 'Registration',
                border: OutlineInputBorder(),
              ),
              validator: _requiredText,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _make,
                    decoration: const InputDecoration(
                      labelText: 'Make',
                      border: OutlineInputBorder(),
                    ),
                    validator: _requiredText,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    controller: _model,
                    decoration: const InputDecoration(
                      labelText: 'Model',
                      border: OutlineInputBorder(),
                    ),
                    validator: _requiredText,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _year,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Year',
                      border: OutlineInputBorder(),
                    ),
                    validator: _validYear,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButtonFormField<VehicleStatus>(
                    initialValue: _status,
                    decoration: const InputDecoration(
                      labelText: 'Status',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      for (final status in VehicleStatus.values)
                        DropdownMenuItem(
                          value: status,
                          child: Text(status.label),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) setState(() => _status = value);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _odometer,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Mileage (km, optional)',
                border: OutlineInputBorder(),
              ),
              validator: _validOdometer,
            ),
            const SizedBox(height: 12),
            TextFormField(
                controller: _weeklyRent,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                    labelText: 'Weekly rent',
                    prefixText: '\$ ',
                    border: OutlineInputBorder())),
            const SizedBox(height: 12),
            TextFormField(
                controller: _vin,
                decoration: const InputDecoration(
                    labelText: 'VIN (optional)', border: OutlineInputBorder())),
            const SizedBox(height: 12),
            TextFormField(
                controller: _chassis,
                decoration: const InputDecoration(
                    labelText: 'Chassis number (optional)',
                    border: OutlineInputBorder())),
            const SizedBox(height: 12),
            TextFormField(
                controller: _colour,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                    labelText: 'Colour (optional)',
                    border: OutlineInputBorder())),
            const SizedBox(height: 12),
            TextFormField(
                controller: _fuel,
                decoration: const InputDecoration(
                    labelText: 'Fuel type (optional)',
                    border: OutlineInputBorder())),
            const SizedBox(height: 12),
            TextFormField(
              controller: _type,
              decoration: const InputDecoration(
                  labelText: 'Vehicle type (optional)',
                  border: OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () async {
                final value = await showDatePicker(
                    context: context,
                    initialDate: _purchaseDate ?? DateTime.now(),
                    firstDate: DateTime(1900),
                    lastDate: DateTime(2100));
                if (value != null) setState(() => _purchaseDate = value);
              },
              icon: const Icon(Icons.calendar_month),
              label: Text(_purchaseDate == null
                  ? 'Date of collection (optional)'
                  : 'Collected ${_formatDate(_purchaseDate!)}'),
            ),
            OutlinedButton.icon(
              onPressed: () async {
                final value = await showDatePicker(
                    context: context,
                    initialDate: _licenseExpiry ??
                        DateTime.now().add(const Duration(days: 365)),
                    firstDate: DateTime(2000),
                    lastDate: DateTime(2100));
                if (value != null) setState(() => _licenseExpiry = value);
              },
              icon: const Icon(Icons.event_available_outlined),
              label: Text(_licenseExpiry == null
                  ? 'Licence expiry (optional)'
                  : 'Licence expires ${_formatDate(_licenseExpiry!)}'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () async {
                final value = await showDatePicker(
                    context: context,
                    initialDate: _insuranceExpiry ??
                        DateTime.now().add(const Duration(days: 365)),
                    firstDate: DateTime(2000),
                    lastDate: DateTime(2100));
                if (value != null) setState(() => _insuranceExpiry = value);
              },
              icon: const Icon(Icons.shield_outlined),
              label: Text(_insuranceExpiry == null
                  ? 'Insurance expiry (optional)'
                  : 'Insurance expires ${_formatDate(_insuranceExpiry!)}'),
            ),
            const SizedBox(height: 12),
            TextFormField(
                controller: _notes,
                maxLines: 3,
                decoration: const InputDecoration(
                    labelText: 'Notes (optional)',
                    border: OutlineInputBorder())),
            const SizedBox(height: 12),
            Card(
                child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Vehicle checklist',
                              style: Theme.of(context).textTheme.titleSmall),
                          for (final label in _checklistLabels)
                            CheckboxListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text(label),
                                value: _checklist[label] ?? false,
                                onChanged: (checked) => setState(
                                    () => _checklist[label] = checked ?? false))
                        ]))),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _submit,
              child: Text(editing ? 'Save changes' : 'Add vehicle'),
            ),
          ],
        ),
      ),
    );
  }
}
