import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../services/fleet_api.dart';
import '../services/reminder_notification_service.dart';

class RemindersPage extends StatefulWidget {
  const RemindersPage({required this.api, super.key});
  final FleetApi api;
  @override
  State<RemindersPage> createState() => _RemindersPageState();
}

class _RemindersPageState extends State<RemindersPage> {
  String _status = 'all';
  final Set<int> _selected = {};
  late Future<List<FleetReminder>> _items;
  bool _notificationsEnabled = false;
  bool _notificationsReady = false;
  bool _notificationsBusy = false;
  String? _notificationError;
  @override
  void initState() {
    super.initState();
    _items = widget.api.fetchReminders();
    unawaited(_loadNotificationSetting());
  }

  Future<void> _loadNotificationSetting() async {
    final enabled = await ReminderNotificationService.instance.isEnabled();
    if (!mounted) return;
    setState(() {
      _notificationsEnabled = enabled;
      _notificationsReady = true;
    });
  }

  Future<void> _setNotificationsEnabled(bool enabled) async {
    setState(() {
      _notificationsBusy = true;
      _notificationError = null;
    });
    try {
      final updated = await ReminderNotificationService.instance
          .setEnabled(enabled, widget.api);
      if (!mounted) return;
      setState(() {
        _notificationsEnabled = updated ? enabled : false;
        _notificationError = updated
            ? null
            : 'Allow notifications in Android settings to receive alerts.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(
          () => _notificationError = 'Could not update notifications: $error');
    } finally {
      if (mounted) setState(() => _notificationsBusy = false);
    }
  }

  void _reload() {
    setState(() {
      _items = widget.api.fetchReminders(status: _status);
    });
  }

  Future<void> _update(FleetReminder item, Map<String, Object?> changes) async {
    try {
      await widget.api.updateReminder(item.id, changes);
      _reload();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not update reminder: $error')));
      }
    }
  }

  Future<void> _add() async {
    final draft = await showModalBottomSheet<ReminderDraft>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => const _ReminderForm());
    if (draft == null) return;
    try {
      await widget.api.createReminder(draft);
      _reload();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not save reminder: $error')));
      }
    }
  }

  Future<void> _cleanupSelected() async {
    final ids = _selected.toList();
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
              title: const Text('Clean up selected reminders?'),
              content: Text(
                  '${ids.length} reminder(s) will be removed or dismissed. Generated reminders are dismissed so history stays intact.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('Cancel')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('Continue'))
              ],
            ));
    if (confirmed != true) return;
    try {
      await widget.api.bulkCleanupReminders(ids);
      if (!mounted) return;
      setState(() => _selected.clear());
      _reload();
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Reminder cleanup saved.')));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not clean up reminders: $error')));
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Column(children: [
          Card(
              margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: SwitchListTile(
                secondary: const Icon(Icons.notifications_active_outlined,
                    color: Color(0xFFF2B544)),
                title: const Text('Android notifications'),
                subtitle: Text(_notificationError ??
                    'Alert at 9:00 AM the day before and on the due date. Mileage reminders stay in the app.'),
                value: _notificationsEnabled,
                onChanged: !_notificationsReady || _notificationsBusy
                    ? null
                    : _setNotificationsEnabled,
              )),
          Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: DropdownButton<String>(
                  value: _status,
                  isExpanded: true,
                  items: const [
                    DropdownMenuItem(
                        value: 'all', child: Text('All reminders')),
                    DropdownMenuItem(
                        value: 'upcoming', child: Text('Upcoming')),
                    DropdownMenuItem(value: 'due', child: Text('Due today')),
                    DropdownMenuItem(value: 'overdue', child: Text('Overdue')),
                    DropdownMenuItem(
                        value: 'completed', child: Text('Completed')),
                    DropdownMenuItem(
                        value: 'dismissed', child: Text('Dismissed'))
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      setState(() {
                        _status = v;
                        _items = widget.api.fetchReminders(status: v);
                      });
                    }
                  })),
          if (_selected.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(children: [
                Expanded(child: Text('${_selected.length} selected')),
                TextButton(
                    onPressed: () => setState(_selected.clear),
                    child: const Text('Clear')),
                FilledButton.icon(
                    onPressed: _cleanupSelected,
                    icon: const Icon(Icons.delete_sweep_outlined),
                    label: const Text('Clean up')),
              ]),
            ),
          Expanded(
              child: FutureBuilder<List<FleetReminder>>(
                  future: _items,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (snapshot.hasError) {
                      return _ReminderState(
                          message:
                              'Could not load reminders: ${snapshot.error}',
                          action: 'Retry',
                          onTap: _reload);
                    }
                    final reminders = snapshot.data ?? [];
                    if (reminders.isEmpty) {
                      return const Center(
                          child: Padding(
                              padding: EdgeInsets.all(28),
                              child: Text('No reminders for this view.',
                                  textAlign: TextAlign.center)));
                    }
                    return RefreshIndicator(
                        onRefresh: () async => _reload(),
                        child: ListView(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                            children: [
                              for (final item in reminders)
                                Card(
                                    child: ListTile(
                                  leading: SizedBox(
                                    width: 58,
                                    child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          SizedBox(
                                              width: 26,
                                              child: Checkbox(
                                                value:
                                                    _selected.contains(item.id),
                                                onChanged: (selected) =>
                                                    setState(() => selected ==
                                                            true
                                                        ? _selected.add(item.id)
                                                        : _selected
                                                            .remove(item.id)),
                                              )),
                                          Icon(_icon(item.category),
                                              size: 20,
                                              color: item.priority == 'high'
                                                  ? Theme.of(context)
                                                      .colorScheme
                                                      .error
                                                  : const Color(0xFFF2B544)),
                                        ]),
                                  ),
                                  title: Text(item.title,
                                      style: TextStyle(
                                          fontWeight: item.isRead
                                              ? FontWeight.normal
                                              : FontWeight.w700)),
                                  subtitle: Text(
                                      '${item.description}\n${item.dueDate == null ? 'At ${item.dueMileageKm} km' : 'Due ${_date(item.dueDate!)}'} · ${item.status}'),
                                  isThreeLine: true,
                                  trailing: PopupMenuButton<String>(
                                      onSelected: (action) {
                                        if (action == 'complete') {
                                          _update(
                                              item, {'status': 'completed'});
                                        }
                                        if (action == 'dismiss') {
                                          _update(
                                              item, {'status': 'dismissed'});
                                        }
                                        if (action == 'read') {
                                          _update(item, {'is_read': true});
                                        }
                                      },
                                      itemBuilder: (_) => const [
                                            PopupMenuItem(
                                                value: 'complete',
                                                child: Text('Mark complete')),
                                            PopupMenuItem(
                                                value: 'dismiss',
                                                child: Text('Dismiss')),
                                            PopupMenuItem(
                                                value: 'read',
                                                child: Text('Mark read'))
                                          ]),
                                  onTap: () {
                                    if (!item.isRead) {
                                      _update(item, {'is_read': true});
                                    }
                                  },
                                )),
                            ]));
                  })),
        ]),
        floatingActionButton: FloatingActionButton.extended(
            onPressed: _add,
            icon: const Icon(Icons.add),
            label: const Text('Add reminder')),
      );
}

class _ReminderForm extends StatefulWidget {
  const _ReminderForm();
  @override
  State<_ReminderForm> createState() => _ReminderFormState();
}

class _ReminderFormState extends State<_ReminderForm> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _km = TextEditingController();
  String _priority = 'normal';
  DateTime? _date;
  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _km.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_form.currentState!.validate()) return;
    Navigator.pop(
        context,
        ReminderDraft(
            title: _title.text.trim(),
            description: _description.text.trim(),
            dueDate: _date,
            dueMileageKm: int.tryParse(_km.text),
            priority: _priority));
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
                Text('Add reminder',
                    style: Theme.of(context).textTheme.titleLarge),
                TextFormField(
                    controller: _title,
                    decoration: const InputDecoration(labelText: 'Reminder'),
                    validator: (v) =>
                        v == null || v.trim().isEmpty ? 'Required' : null),
                TextFormField(
                    controller: _description,
                    decoration: const InputDecoration(labelText: 'Details')),
                OutlinedButton(
                    onPressed: () async {
                      final d = await showDatePicker(
                          context: context,
                          initialDate: _date ??
                              DateTime.now().add(const Duration(days: 7)),
                          firstDate: DateTime(2000),
                          lastDate: DateTime(2100));
                      if (d != null) setState(() => _date = d);
                    },
                    child: Text(_date == null
                        ? 'Set due date'
                        : 'Due ${_date!.day}/${_date!.month}/${_date!.year}')),
                TextFormField(
                    controller: _km,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                        labelText: 'Due mileage (optional, km)'),
                    validator: (v) =>
                        _date == null && (int.tryParse(v ?? '') == null)
                            ? 'Add a date or mileage target'
                            : null),
                DropdownButtonFormField<String>(
                    initialValue: _priority,
                    decoration: const InputDecoration(labelText: 'Priority'),
                    items: const [
                      DropdownMenuItem(value: 'low', child: Text('Low')),
                      DropdownMenuItem(value: 'normal', child: Text('Normal')),
                      DropdownMenuItem(value: 'high', child: Text('High'))
                    ],
                    onChanged: (v) => setState(() => _priority = v!)),
                const SizedBox(height: 12),
                FilledButton(
                    onPressed: _submit, child: const Text('Save reminder')),
              ])));
}

class _ReminderState extends StatelessWidget {
  const _ReminderState(
      {required this.message, required this.action, required this.onTap});
  final String message, action;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(message, textAlign: TextAlign.center),
        TextButton(onPressed: onTap, child: Text(action))
      ]));
}

IconData _icon(String value) => switch (value) {
      'payment' => Icons.payments_outlined,
      'maintenance' => Icons.build_outlined,
      'document' => Icons.description_outlined,
      _ => Icons.notifications_active_outlined
    };
String _date(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
