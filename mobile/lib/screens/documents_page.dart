import 'package:material_ui/material_ui.dart';

import '../services/fleet_api.dart';

class DocumentsPage extends StatefulWidget {
  const DocumentsPage({required this.api, super.key});
  final FleetApi api;
  @override
  State<DocumentsPage> createState() => _DocumentsPageState();
}

class _DocumentsPageState extends State<DocumentsPage> {
  late Future<List<VehicleDocument>> _documents;
  @override
  void initState() {
    super.initState();
    _documents = widget.api.fetchDocuments();
  }

  void _reload() {
    setState(() {
      _documents = widget.api.fetchDocuments();
    });
  }

  Future<void> _add() async {
    try {
      final vehicles = await widget.api.fetchVehicles();
      if (!mounted) return;
      final draft = await showModalBottomSheet<DocumentDraft>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          builder: (_) => _DocumentForm(vehicles: vehicles));
      if (draft == null) return;
      await widget.api.createDocument(draft);
      _reload();
      _message('Document details saved.');
    } catch (error) {
      _message('Could not save document: $error');
    }
  }

  Future<void> _delete(VehicleDocument item) async {
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
                title: const Text('Delete document record?'),
                content: Text(
                    'Remove ${item.name} for ${item.vehicleRegistration}?'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Cancel')),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Delete'))
                ]));
    if (confirmed != true) return;
    try {
      await widget.api.deleteDocument(item.id);
      _reload();
    } catch (error) {
      _message('Could not delete document: $error');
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
        body: FutureBuilder<List<VehicleDocument>>(
            future: _documents,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return _DocumentState(
                    message: 'Could not load documents: ${snapshot.error}',
                    action: 'Retry',
                    onTap: _reload);
              }
              final records = snapshot.data ?? [];
              if (records.isEmpty) {
                return _DocumentState(
                    message:
                        'No document records. Add licence, insurance, inspection, or registration details.',
                    action: 'Add document',
                    onTap: _add);
              }
              return RefreshIndicator(
                  onRefresh: () async => _reload(),
                  child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
                      children: [
                        const Card(
                            child: ListTile(
                                leading: Icon(Icons.info_outline,
                                    color: Color(0xFFF2B544)),
                                title: Text('Document details only'),
                                subtitle: Text(
                                    'File uploads are not enabled yet. Expiry dates create in-app reminders.'))),
                        for (final item in records)
                          Card(
                              child: ListTile(
                            leading: const CircleAvatar(
                                child: Icon(Icons.description_outlined,
                                    color: Color(0xFFF2B544))),
                            title: Text(item.name),
                            subtitle: Text(
                                '${item.vehicleRegistration}${item.documentNumber == null ? '' : ' · ${item.documentNumber}'}\n${item.expiryDate == null ? 'No expiry date' : 'Expires ${_date(item.expiryDate!)}'}'),
                            isThreeLine: true,
                            trailing: IconButton(
                                tooltip: 'Delete document',
                                onPressed: () => _delete(item),
                                icon: const Icon(Icons.delete_outline)),
                          )),
                      ]));
            }),
        floatingActionButton: FloatingActionButton.extended(
            onPressed: _add,
            icon: const Icon(Icons.add),
            label: const Text('Add document')),
      );
}

class _DocumentForm extends StatefulWidget {
  const _DocumentForm({required this.vehicles});
  final List<Vehicle> vehicles;
  @override
  State<_DocumentForm> createState() => _DocumentFormState();
}

class _DocumentFormState extends State<_DocumentForm> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _number = TextEditingController();
  int? _vehicleId;
  DateTime? _issue;
  DateTime? _expiry;
  @override
  void dispose() {
    _name.dispose();
    _number.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_form.currentState!.validate() || _vehicleId == null) return;
    Navigator.pop(
        context,
        DocumentDraft(
            vehicleId: _vehicleId!,
            name: _name.text.trim(),
            documentNumber:
                _number.text.trim().isEmpty ? null : _number.text.trim(),
            issueDate: _issue,
            expiryDate: _expiry));
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
          20, 20, 20, MediaQuery.viewInsetsOf(context).bottom + 20),
      child: Form(
          key: _form,
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Add vehicle document',
                    style: Theme.of(context).textTheme.titleLarge),
                TextFormField(
                    controller: _name,
                    decoration:
                        const InputDecoration(labelText: 'Document name'),
                    validator: (v) =>
                        v == null || v.trim().isEmpty ? 'Required' : null),
                TextFormField(
                    controller: _number,
                    decoration: const InputDecoration(
                        labelText: 'Document number (optional)')),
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
                OutlinedButton(
                    onPressed: () async {
                      final d = await showDatePicker(
                          context: context,
                          initialDate: _issue ?? DateTime.now(),
                          firstDate: DateTime(2000),
                          lastDate: DateTime(2100));
                      if (d != null) setState(() => _issue = d);
                    },
                    child: Text(_issue == null
                        ? 'Issue date (optional)'
                        : 'Issued ${_date(_issue!)}')),
                OutlinedButton(
                    onPressed: () async {
                      final d = await showDatePicker(
                          context: context,
                          initialDate: _expiry ??
                              DateTime.now().add(const Duration(days: 365)),
                          firstDate: DateTime(2000),
                          lastDate: DateTime(2100));
                      if (d != null) setState(() => _expiry = d);
                    },
                    child: Text(_expiry == null
                        ? 'Expiry date (optional)'
                        : 'Expires ${_date(_expiry!)}')),
                const SizedBox(height: 12),
                FilledButton(
                    onPressed: _submit,
                    child: const Text('Save document details')),
              ])));
}

class _DocumentState extends StatelessWidget {
  const _DocumentState(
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

String _date(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
