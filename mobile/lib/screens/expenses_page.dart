import 'package:material_ui/material_ui.dart';

import '../services/fleet_api.dart';

class ExpensesPage extends StatefulWidget {
  const ExpensesPage({required this.api, super.key});
  final FleetApi api;
  @override
  State<ExpensesPage> createState() => _ExpensesPageState();
}

class _ExpensesPageState extends State<ExpensesPage> {
  String _category = 'all';
  String _responsibility = 'all';
  late Future<List<FleetExpense>> _expenses;

  @override
  void initState() {
    super.initState();
    _expenses = _load();
  }

  Future<List<FleetExpense>> _load() => widget.api
      .fetchExpenses(category: _category, responsibility: _responsibility);
  void _reload() {
    setState(() {
      _expenses = _load();
    });
  }

  Future<void> _addExpense() async {
    try {
      final results = await Future.wait(
          [widget.api.fetchVehicles(), widget.api.fetchDrivers()]);
      if (!mounted) return;
      final draft = await showModalBottomSheet<ExpenseDraft>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => _ExpenseForm(
            vehicles: results[0] as List<Vehicle>,
            drivers: results[1] as List<Driver>),
      );
      if (draft == null) return;
      await widget.api.createExpense(draft);
      if (!mounted) return;
      _reload();
      _message('Expense saved.');
    } catch (error) {
      _message('Could not add expense: $error');
    }
  }

  Future<void> _delete(FleetExpense expense) async {
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
              title: const Text('Delete expense?'),
              content: Text(
                  'Delete “${expense.description}” (${_money(expense.amount)})?'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('Cancel')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('Delete'))
              ],
            ));
    if (confirmed != true) return;
    try {
      await widget.api.deleteExpense(expense.id);
      _reload();
    } catch (error) {
      _message('Could not delete expense: $error');
    }
  }

  void _message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Column(children: [
          Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Row(children: [
                Expanded(
                    child: DropdownButton<String>(
                        value: _category,
                        isExpanded: true,
                        items: const [
                          DropdownMenuItem(
                              value: 'all', child: Text('All categories')),
                          DropdownMenuItem(value: 'fuel', child: Text('Fuel')),
                          DropdownMenuItem(value: 'fine', child: Text('Fines')),
                          DropdownMenuItem(
                              value: 'maintenance', child: Text('Maintenance')),
                          DropdownMenuItem(
                              value: 'licensing', child: Text('Licensing')),
                          DropdownMenuItem(
                              value: 'insurance', child: Text('Insurance')),
                          DropdownMenuItem(
                              value: 'repairs', child: Text('Repairs')),
                          DropdownMenuItem(
                              value: 'tolls', child: Text('Tolls')),
                          DropdownMenuItem(
                              value: 'other', child: Text('Other')),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            setState(() {
                              _category = value;
                              _expenses = _load();
                            });
                          }
                        })),
                const SizedBox(width: 10),
                Expanded(
                    child: DropdownButton<String>(
                        value: _responsibility,
                        isExpanded: true,
                        items: const [
                          DropdownMenuItem(
                              value: 'all',
                              child: Text('Everyone responsible')),
                          DropdownMenuItem(
                              value: 'owner', child: Text('Owner')),
                          DropdownMenuItem(
                              value: 'driver', child: Text('Driver')),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            setState(() {
                              _responsibility = value;
                              _expenses = _load();
                            });
                          }
                        })),
              ])),
          Expanded(
              child: FutureBuilder<List<FleetExpense>>(
            future: _expenses,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return _ErrorState(
                    message: 'Could not load expenses: ${snapshot.error}',
                    onRetry: _reload);
              }
              final records = snapshot.data ?? [];
              if (records.isEmpty) return const _EmptyState();
              final total = records
                  .where((item) => item.paymentStatus == 'paid')
                  .fold<double>(0, (sum, item) => sum + item.amount);
              return RefreshIndicator(
                  onRefresh: () async => _reload(),
                  child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                      children: [
                        Card(
                            child: ListTile(
                                leading: const Icon(
                                    Icons.account_balance_wallet_outlined,
                                    color: Color(0xFFF2B544)),
                                title: const Text('Paid expenses in view'),
                                subtitle: Text('${records.length} records'),
                                trailing: Text(_money(total),
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium))),
                        for (final item in records)
                          Card(
                              child: ListTile(
                            leading: CircleAvatar(
                                child: Icon(_categoryIcon(item.category))),
                            title: Text(item.description),
                            subtitle: Text(
                                '${item.vehicleRegistration} · ${item.category}\n${item.responsibleParty == 'owner' ? 'Owner responsible' : '${item.driverName ?? 'Driver'} responsible'} · ${_date(item.expenseDate)} · ${item.paymentStatus}'),
                            isThreeLine: true,
                            trailing: PopupMenuButton<String>(
                                onSelected: (_) => _delete(item),
                                itemBuilder: (_) => const [
                                      PopupMenuItem(
                                          value: 'delete',
                                          child: Text('Delete'))
                                    ]),
                            leadingAndTrailingTextStyle:
                                Theme.of(context).textTheme.labelLarge,
                            onTap: () => showDialog<void>(
                                context: context,
                                builder: (_) => AlertDialog(
                                        title: Text(item.description),
                                        content: Text(
                                            'Responsibility: ${item.responsibleParty}\nAmount: ${_money(item.amount)}\n${item.note ?? ''}\n${item.receiptReference ?? ''}'),
                                        actions: [
                                          TextButton(
                                              onPressed: () =>
                                                  Navigator.pop(context),
                                              child: const Text('Close'))
                                        ])),
                          )),
                      ]));
            },
          )),
        ]),
        floatingActionButton: FloatingActionButton.extended(
            onPressed: _addExpense,
            icon: const Icon(Icons.add),
            label: const Text('Add expense')),
      );
}

class _ExpenseForm extends StatefulWidget {
  const _ExpenseForm({required this.vehicles, required this.drivers});
  final List<Vehicle> vehicles;
  final List<Driver> drivers;
  @override
  State<_ExpenseForm> createState() => _ExpenseFormState();
}

class _ExpenseFormState extends State<_ExpenseForm> {
  final _form = GlobalKey<FormState>();
  final _description = TextEditingController();
  final _amount = TextEditingController();
  final _note = TextEditingController();
  final _receipt = TextEditingController();
  String _category = 'fuel';
  String _responsibility = 'owner';
  String _paymentStatus = 'paid';
  int? _vehicleId;
  int? _driverId;
  DateTime _date = DateUtils.dateOnly(DateTime.now());
  @override
  void dispose() {
    _description.dispose();
    _amount.dispose();
    _note.dispose();
    _receipt.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_form.currentState!.validate() || _vehicleId == null) return;
    Navigator.pop(
        context,
        ExpenseDraft(
            description: _description.text.trim(),
            category: _category,
            amount: double.parse(_amount.text),
            expenseDate: _date,
            vehicleId: _vehicleId!,
            driverId: _driverId,
            responsibleParty: _responsibility,
            paymentStatus: _paymentStatus,
            note: _note.text.trim().isEmpty ? null : _note.text.trim(),
            receiptReference:
                _receipt.text.trim().isEmpty ? null : _receipt.text.trim()));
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
                Text('Add expense',
                    style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 12),
                TextFormField(
                    controller: _description,
                    decoration: const InputDecoration(labelText: 'Description'),
                    validator: _required),
                TextFormField(
                    controller: _amount,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                        labelText: 'Amount', prefixText: '\$ '),
                    validator: (v) => (double.tryParse(v ?? '') ?? 0) <= 0
                        ? 'Enter an amount greater than zero'
                        : null),
                DropdownButtonFormField<String>(
                    initialValue: _category,
                    decoration: const InputDecoration(labelText: 'Category'),
                    items: const [
                      DropdownMenuItem(value: 'fuel', child: Text('Fuel')),
                      DropdownMenuItem(value: 'fine', child: Text('Fine')),
                      DropdownMenuItem(
                          value: 'maintenance', child: Text('Maintenance')),
                      DropdownMenuItem(
                          value: 'licensing', child: Text('Licensing')),
                      DropdownMenuItem(
                          value: 'insurance', child: Text('Insurance')),
                      DropdownMenuItem(
                          value: 'repairs', child: Text('Repairs')),
                      DropdownMenuItem(value: 'tolls', child: Text('Tolls')),
                      DropdownMenuItem(value: 'other', child: Text('Other'))
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _category = v);
                    }),
                DropdownButtonFormField<int>(
                    initialValue: _vehicleId,
                    decoration: const InputDecoration(labelText: 'Vehicle'),
                    items: [
                      for (final v in widget.vehicles)
                        DropdownMenuItem(
                            value: v.id,
                            child: Text(
                                '${v.registration} · ${v.make} ${v.model}'))
                    ],
                    onChanged: (v) => setState(() => _vehicleId = v),
                    validator: (v) => v == null ? 'Choose a vehicle' : null),
                DropdownButtonFormField<String>(
                    initialValue: _responsibility,
                    decoration:
                        const InputDecoration(labelText: 'Responsible party'),
                    items: const [
                      DropdownMenuItem(value: 'owner', child: Text('Owner')),
                      DropdownMenuItem(value: 'driver', child: Text('Driver'))
                    ],
                    onChanged: (v) => setState(() {
                          _responsibility = v!;
                          if (v == 'owner') _driverId = null;
                        })),
                if (_responsibility == 'driver')
                  DropdownButtonFormField<int>(
                      initialValue: _driverId,
                      decoration: const InputDecoration(labelText: 'Driver'),
                      items: [
                        for (final d in widget.drivers)
                          DropdownMenuItem(value: d.id, child: Text(d.name))
                      ],
                      onChanged: (v) => setState(() => _driverId = v),
                      validator: (v) => _responsibility == 'driver' && v == null
                          ? 'Choose a driver'
                          : null),
                DropdownButtonFormField<String>(
                    initialValue: _paymentStatus,
                    decoration:
                        const InputDecoration(labelText: 'Payment status'),
                    items: const [
                      DropdownMenuItem(value: 'paid', child: Text('Paid')),
                      DropdownMenuItem(value: 'unpaid', child: Text('Unpaid'))
                    ],
                    onChanged: (v) => setState(() => _paymentStatus = v!)),
                OutlinedButton.icon(
                    onPressed: () async {
                      final picked = await showDatePicker(
                          context: context,
                          initialDate: _date,
                          firstDate: DateTime(2000),
                          lastDate: DateTime(2100));
                      if (picked != null) setState(() => _date = picked);
                    },
                    icon: const Icon(Icons.calendar_month),
                    label: Text(
                        'Date: ${_date.day}/${_date.month}/${_date.year}')),
                TextFormField(
                    controller: _receipt,
                    decoration: const InputDecoration(
                        labelText: 'Receipt reference (optional)')),
                TextFormField(
                    controller: _note,
                    decoration:
                        const InputDecoration(labelText: 'Note (optional)')),
                const SizedBox(height: 14),
                FilledButton(
                    onPressed: _submit, child: const Text('Save expense')),
              ])));
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => Center(
      child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(message, textAlign: TextAlign.center),
            TextButton(onPressed: onRetry, child: const Text('Retry'))
          ])));
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();
  @override
  Widget build(BuildContext context) => const Center(
      child: Padding(
          padding: EdgeInsets.all(28),
          child: Text(
              'No expenses yet. Add one to start tracking vehicle costs.',
              textAlign: TextAlign.center)));
}

String? _required(String? value) =>
    value == null || value.trim().isEmpty ? 'Required' : null;
String _money(double amount) => '\$${amount.toStringAsFixed(2)}';
String _date(DateTime date) =>
    '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
IconData _categoryIcon(String category) => switch (category) {
      'fuel' => Icons.local_gas_station,
      'fine' => Icons.warning_amber,
      'maintenance' => Icons.build,
      'licensing' => Icons.description,
      _ => Icons.receipt_long
    };
