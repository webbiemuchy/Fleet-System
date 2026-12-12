import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:image/image.dart' as img;

import '../services/fleet_api.dart';
import '../services/photo_picker.dart';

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
  late final TextEditingController _qualificationsController;
  late final TextEditingController _nextOfKinNameController;
  late final TextEditingController _nextOfKinPhoneController;
  late final TextEditingController _nextOfKinIdController;
  late int? _vehicleId;
  late PaymentFrequency _frequency;
  late DateTime _firstDueDate;
  DateTime? _agreementEndDate;
  String? _photoData;
  String? _idDocumentData;
  String? _licenseDocumentData;
  DateTime? _licenseExpiry;
  DateTime? _joinedDate;
  String _dutyStatus = 'on_duty';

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
    _qualificationsController =
        TextEditingController(text: driver?.qualifications ?? '');
    _nextOfKinNameController =
        TextEditingController(text: driver?.nextOfKinName ?? '');
    _nextOfKinPhoneController =
        TextEditingController(text: driver?.nextOfKinPhone ?? '');
    _nextOfKinIdController =
        TextEditingController(text: driver?.nextOfKinIdNumber ?? '');
    _vehicleId = driver?.vehicleId;
    _frequency = driver?.paymentFrequency ?? PaymentFrequency.weekly;
    _firstDueDate = DateUtils.dateOnly(DateTime.now());
    _agreementEndDate = driver?.agreementEndDate;
    _photoData = driver?.photoData;
    _idDocumentData = driver?.idDocumentData;
    _licenseDocumentData = driver?.licenseDocumentData;
    _licenseExpiry = driver?.licenseExpiry;
    _joinedDate = driver?.joinedDate ??
        (driver == null ? DateUtils.dateOnly(DateTime.now()) : null);
    _dutyStatus = driver?.dutyStatus ?? 'on_duty';
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    _amountController.dispose();
    _idController.dispose();
    _qualificationsController.dispose();
    _nextOfKinNameController.dispose();
    _nextOfKinPhoneController.dispose();
    _nextOfKinIdController.dispose();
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

  Future<void> _choosePhoto() async {
    try {
      final bytes = await pickPhotoBytes();
      if (bytes == null || !mounted) return;
      setState(() => _photoData = encodeProfilePhoto(bytes, maxDimension: 512));
    } on FormatException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
  }

  Future<void> _chooseDocument({required bool identity}) async {
    try {
      final bytes = await pickPhotoBytes();
      if (bytes == null || !mounted) return;
      final decoded = img.decodeImage(bytes);
      if (decoded == null) throw const FormatException('Unsupported image');
      final resized = img.copyResize(decoded,
          width: decoded.width >= decoded.height ? 900 : null,
          height: decoded.height > decoded.width ? 900 : null);
      final data =
          'data:image/jpeg;base64,${base64Encode(img.encodeJpg(resized, quality: 72))}';
      if (data.length > 700000) {
        throw const FormatException('Image is too large');
      }
      setState(() {
        if (identity) {
          _idDocumentData = data;
        } else {
          _licenseDocumentData = data;
        }
      });
    } on FormatException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Choose a smaller JPG, PNG or WebP image.')));
      }
    }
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
        qualifications: _qualificationsController.text.trim().isEmpty
            ? null
            : _qualificationsController.text.trim(),
        nextOfKinName: _nextOfKinNameController.text.trim().isEmpty
            ? null
            : _nextOfKinNameController.text.trim(),
        nextOfKinPhone: _nextOfKinPhoneController.text.trim().isEmpty
            ? null
            : _nextOfKinPhoneController.text.trim(),
        nextOfKinIdNumber: _nextOfKinIdController.text.trim().isEmpty
            ? null
            : _nextOfKinIdController.text.trim(),
        vehicleId: _vehicleId!,
        paymentAmount: double.parse(_amountController.text.trim()),
        paymentFrequency: _frequency,
        effectiveDate: _firstDueDate,
        agreementEndDate: _agreementEndDate,
        photoData: _photoData,
        licenseExpiry: _licenseExpiry,
        idDocumentData: _idDocumentData,
        licenseDocumentData: _licenseDocumentData,
        dutyStatus: _dutyStatus,
        joinedDate: _joinedDate,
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
        qualifications: _qualificationsController.text.trim().isEmpty
            ? null
            : _qualificationsController.text.trim(),
        nextOfKinName: _nextOfKinNameController.text.trim().isEmpty
            ? null
            : _nextOfKinNameController.text.trim(),
        nextOfKinPhone: _nextOfKinPhoneController.text.trim().isEmpty
            ? null
            : _nextOfKinPhoneController.text.trim(),
        nextOfKinIdNumber: _nextOfKinIdController.text.trim().isEmpty
            ? null
            : _nextOfKinIdController.text.trim(),
        agreementEndDate: _agreementEndDate,
        photoData: _photoData,
        licenseExpiry: _licenseExpiry,
        idDocumentData: _idDocumentData,
        licenseDocumentData: _licenseDocumentData,
        dutyStatus: _dutyStatus,
        joinedDate: _joinedDate,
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
            Center(
              child: Column(children: [
                CircleAvatar(
                  radius: 42,
                  backgroundImage: _photoData == null
                      ? null
                      : MemoryImage(base64Decode(_photoData!.split(',').last)),
                  child: _photoData == null
                      ? Text(
                          _nameController.text.isEmpty
                              ? '?'
                              : _nameController.text.characters.first
                                  .toUpperCase(),
                          style: Theme.of(context).textTheme.headlineSmall)
                      : null,
                ),
                const SizedBox(height: 8),
                Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
                  OutlinedButton.icon(
                    onPressed: _choosePhoto,
                    icon: const Icon(Icons.add_a_photo_outlined),
                    label:
                        Text(_photoData == null ? 'Add photo' : 'Change photo'),
                  ),
                  if (_photoData != null)
                    TextButton.icon(
                      onPressed: () => setState(() => _photoData = null),
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('Remove'),
                    ),
                ]),
              ]),
            ),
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
                  labelText: 'National ID number (optional)',
                  border: OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _qualificationsController,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(
                  labelText: 'Qualifications / endorsements (optional)',
                  hintText: 'Add licences, certificates or qualifications',
                  border: OutlineInputBorder()),
            ),
            const SizedBox(height: 16),
            Text('NEXT OF KIN', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            TextFormField(
              controller: _nextOfKinNameController,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                  labelText: 'Full name (optional)',
                  border: OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _nextOfKinPhoneController,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                  labelText: 'Contact number (optional)',
                  border: OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _nextOfKinIdController,
              decoration: const InputDecoration(
                  labelText: 'ID number (optional)',
                  border: OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _dutyStatus,
              decoration: const InputDecoration(
                  labelText: 'Duty status', border: OutlineInputBorder()),
              items: const [
                DropdownMenuItem(value: 'on_duty', child: Text('On duty')),
                DropdownMenuItem(value: 'off_duty', child: Text('Off duty')),
                DropdownMenuItem(value: 'on_leave', child: Text('On leave'))
              ],
              onChanged: (value) {
                if (value != null) setState(() => _dutyStatus = value);
              },
            ),
            const SizedBox(height: 12),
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
                icon: const Icon(Icons.badge_outlined),
                label: Text(_licenseExpiry == null
                    ? 'Licence expiry (optional)'
                    : 'Licence expires: ${_formatDate(_licenseExpiry!)}')),
            const SizedBox(height: 8),
            OutlinedButton.icon(
                onPressed: () => _chooseDocument(identity: true),
                icon: const Icon(Icons.badge_outlined),
                label: Text(_idDocumentData == null
                    ? 'Upload ID picture (optional)'
                    : 'Change ID picture')),
            if (_idDocumentData != null) ...[
              ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.memory(
                      base64Decode(_idDocumentData!.split(',').last),
                      height: 110,
                      fit: BoxFit.contain)),
              TextButton.icon(
                  onPressed: () => setState(() => _idDocumentData = null),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Remove ID picture'))
            ],
            OutlinedButton.icon(
                onPressed: () => _chooseDocument(identity: false),
                icon: const Icon(Icons.credit_card_outlined),
                label: Text(_licenseDocumentData == null
                    ? 'Upload licence picture (optional)'
                    : 'Change licence picture')),
            if (_licenseDocumentData != null) ...[
              ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.memory(
                      base64Decode(_licenseDocumentData!.split(',').last),
                      height: 110,
                      fit: BoxFit.contain)),
              TextButton.icon(
                  onPressed: () => setState(() => _licenseDocumentData = null),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Remove licence picture'))
            ],
            const SizedBox(height: 8),
            OutlinedButton.icon(
                onPressed: () async {
                  final value = await showDatePicker(
                      context: context,
                      initialDate: _joinedDate ?? DateTime.now(),
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100));
                  if (value != null) setState(() => _joinedDate = value);
                },
                icon: const Icon(Icons.event_available_outlined),
                label: Text(_joinedDate == null
                    ? 'Joined date (optional)'
                    : 'Joined: ${_formatDate(_joinedDate!)}')),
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
    ImageProvider? photo;
    try {
      if (driver.photoData != null) {
        photo = MemoryImage(base64Decode(driver.photoData!.split(',').last));
      }
    } on FormatException {
      photo = null;
    }
    return Card(
      child: ListTile(
        leading: CircleAvatar(
          backgroundImage: photo,
          child: photo == null
              ? Text(driver.name.characters.first.toUpperCase())
              : null,
        ),
        title: Text(driver.name),
        subtitle: Text(
          '${driver.vehicleRegistration ?? 'No vehicle'}'
          '${driver.phone == null ? '' : ' · ${driver.phone}'}\n'
          '${_formatMoney(driver.paymentAmount)} ${driver.paymentFrequency.label.toLowerCase()}'
          ' · first due ${_formatDate(driver.firstDueDate)}',
        ),
        isThreeLine: true,
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(
            tooltip: 'Delete driver',
            onPressed: onDelete,
            icon: Icon(Icons.delete_outline,
                color: Theme.of(context).colorScheme.error),
          ),
          PopupMenuButton<String>(
              onSelected: (value) {
                if (value == 'assign') onAssign();
                if (value == 'edit') onEdit();
              },
              itemBuilder: (_) => const [
                    PopupMenuItem(
                        value: 'assign', child: Text('Assign vehicle')),
                    PopupMenuItem(value: 'edit', child: Text('Edit driver')),
                  ]),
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
