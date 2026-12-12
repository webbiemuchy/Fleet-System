import 'package:material_ui/material_ui.dart';

import '../services/fleet_api.dart';

class PaymentsPage extends StatefulWidget {
  const PaymentsPage({required this.api, super.key});

  final FleetApi api;

  @override
  State<PaymentsPage> createState() => _PaymentsPageState();
}

class _PaymentsPageState extends State<PaymentsPage> {
  String _filter = 'unpaid';
  late Future<List<PaymentObligation>> _obligations;

  @override
  void initState() {
    super.initState();
    _obligations = widget.api.fetchPayments();
  }

  void _reload() {
    setState(() {
      _obligations = widget.api.fetchPayments();
    });
  }

  Future<void> _recordPayment(PaymentObligation obligation) async {
    if (await showRecordPaymentSheet(context, widget.api, obligation) &&
        mounted) {
      _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<PaymentObligation>>(
      future: _obligations,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return _PaymentsError(
            message: 'Could not load payments: ${snapshot.error}',
            onRetry: _reload,
          );
        }
        final all = snapshot.data ?? const <PaymentObligation>[];
        final filtered = all.where(_matchesFilter).toList();
        final outstandingTotal = all
            .where((obligation) => !obligation.isExcludedFromProjection)
            .fold<double>(
              0,
              (sum, obligation) => sum + obligation.outstandingAmount,
            );
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Still to collect',
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                          const SizedBox(height: 3),
                          Text(
                            _formatMoney(outstandingTotal),
                            style: Theme.of(context).textTheme.headlineSmall,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'For records only. Payments are made directly to you; MxM does not collect or transfer money.',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  DropdownButton<String>(
                    value: _filter,
                    isExpanded: true,
                    underline: const SizedBox.shrink(),
                    items: const [
                      DropdownMenuItem(
                          value: 'unpaid', child: Text('Unpaid and upcoming')),
                      DropdownMenuItem(
                          value: 'all', child: Text('All payment history')),
                      DropdownMenuItem(value: 'due', child: Text('Due today')),
                      DropdownMenuItem(
                          value: 'overdue', child: Text('Overdue')),
                      DropdownMenuItem(
                        value: 'partially_paid',
                        child: Text('Partially paid'),
                      ),
                      DropdownMenuItem(value: 'paid', child: Text('Paid')),
                    ],
                    onChanged: (value) {
                      if (value != null) setState(() => _filter = value);
                    },
                  ),
                ],
              ),
            ),
            Expanded(
              child: filtered.isEmpty
                  ? _EmptyPayments(filter: _filter)
                  : RefreshIndicator(
                      onRefresh: () async => _reload(),
                      child: ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                        itemCount: filtered.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 6),
                        itemBuilder: (context, index) => _ObligationCard(
                          obligation: filtered[index],
                          onRecord: () => _recordPayment(filtered[index]),
                        ),
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }

  bool _matchesFilter(PaymentObligation obligation) {
    if (_filter == 'all') return true;
    if (obligation.isExcludedFromProjection) return false;
    if (_filter == 'unpaid') return obligation.status != PaymentStatus.paid;
    return obligation.status == PaymentStatus.partiallyPaid
        ? _filter == 'partially_paid'
        : obligation.status.name == _filter;
  }
}

Future<bool> showRecordPaymentSheet(
  BuildContext context,
  FleetApi api,
  PaymentObligation obligation,
) async {
  final draft = await showModalBottomSheet<_PaymentDraft>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => _PaymentFormSheet(obligation: obligation),
  );
  if (draft == null || !context.mounted) return false;
  try {
    final payment = await api.recordPayment(
      obligationId: obligation.id,
      amountReceived: draft.amount,
      paymentDate: draft.date,
      note: draft.note,
      method: draft.method,
      idempotencyKey: DateTime.now().microsecondsSinceEpoch.toString(),
    );
    if (!context.mounted) return true;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
            content: Text(payment.id < 0
                ? 'Payment saved offline and queued to sync.'
                : 'Payment recorded as received.')),
      );
    return true;
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
            SnackBar(content: Text('Could not record payment: $error')));
    }
    return false;
  }
}

class _ObligationCard extends StatelessWidget {
  const _ObligationCard({
    required this.obligation,
    required this.onRecord,
  });

  final PaymentObligation obligation;
  final VoidCallback onRecord;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final statusColor = switch (obligation.status) {
      PaymentStatus.upcoming => theme.colorScheme.primary,
      PaymentStatus.due => const Color(0xFFB36B00),
      PaymentStatus.partiallyPaid => const Color(0xFF8068D6),
      PaymentStatus.overdue => theme.colorScheme.error,
      PaymentStatus.paid => const Color(0xFF27875F),
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    obligation.driverName,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                Text(
                  obligation.isExcludedFromProjection
                      ? 'Excluded from totals'
                      : obligation.status.label,
                  style: TextStyle(
                    color: statusColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            Text(
              '${obligation.vehicleRegistration ?? 'No vehicle'}'
              ' · due ${_formatDate(obligation.dueDate)}',
              style: theme.textTheme.bodySmall,
            ),
            if (obligation.isExcludedFromProjection)
              Text(
                'The related driver or vehicle was deleted. Recorded payment history is retained.',
                style: theme.textTheme.bodySmall,
              ),
            const SizedBox(height: 10),
            _AmountRow('Expected', obligation.expectedAmount),
            if (obligation.amountReceived > 0)
              _AmountRow('Received', obligation.amountReceived),
            _AmountRow(
              'Outstanding',
              obligation.outstandingAmount,
              emphasized: obligation.outstandingAmount > 0,
            ),
            if (obligation.payments.isNotEmpty) ...[
              const Divider(height: 20),
              Text('Payment history', style: theme.textTheme.labelLarge),
              const SizedBox(height: 4),
              for (final payment in obligation.payments)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          '${_formatDate(payment.paymentDate)}'
                          '${payment.note == null ? '' : ' · ${payment.note}'}',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                      Text(
                        _formatMoney(payment.amountReceived),
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
            ],
            if (obligation.outstandingAmount > 0) ...[
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: onRecord,
                icon: const Icon(Icons.check),
                label: const Text('Record Payment'),
              ),
              Text(
                'This records money you have already received directly.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AmountRow extends StatelessWidget {
  const _AmountRow(
    this.label,
    this.amount, {
    this.emphasized = false,
  });

  final String label;
  final double amount;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final style = emphasized
        ? Theme.of(context).textTheme.titleSmall
        : Theme.of(context).textTheme.bodyMedium;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          Text(_formatMoney(amount), style: style),
        ],
      ),
    );
  }
}

class _PaymentDraft {
  const _PaymentDraft({
    required this.amount,
    required this.date,
    required this.note,
    required this.method,
  });

  final double amount;
  final DateTime date;
  final String? note;
  final String method;
}

class _PaymentFormSheet extends StatefulWidget {
  const _PaymentFormSheet({required this.obligation});

  final PaymentObligation obligation;

  @override
  State<_PaymentFormSheet> createState() => _PaymentFormSheetState();
}

class _PaymentFormSheetState extends State<_PaymentFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _amountController;
  final _noteController = TextEditingController();
  String _method = 'cash';
  DateTime _paymentDate = DateUtils.dateOnly(DateTime.now());

  @override
  void initState() {
    super.initState();
    _amountController = TextEditingController(
      text: widget.obligation.outstandingAmount.toStringAsFixed(2),
    );
  }

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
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
    if (amount - widget.obligation.outstandingAmount > 0.000001) {
      return 'Cannot exceed ${_formatMoney(widget.obligation.outstandingAmount)} outstanding';
    }
    return null;
  }

  Future<void> _chooseDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _paymentDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: 'Select the date you received the payment',
    );
    if (selected != null) setState(() => _paymentDate = selected);
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.of(context).pop(
      _PaymentDraft(
        amount: double.parse(_amountController.text.trim()),
        date: _paymentDate,
        note: _noteController.text.trim().isEmpty
            ? null
            : _noteController.text.trim(),
        method: _method,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final obligation = widget.obligation;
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
            Text('Mark as Paid', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              '${obligation.driverName} · ${_formatDate(obligation.dueDate)} due',
            ),
            const SizedBox(height: 8),
            Text(
              'Only record cash or other payment you have already received directly. MxM does not process or transfer money.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _amountController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Amount received',
                prefixText: '\$ ',
                border: OutlineInputBorder(),
              ),
              validator: _validateAmount,
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _method,
              decoration: const InputDecoration(
                  labelText: 'Payment method', border: OutlineInputBorder()),
              items: const [
                DropdownMenuItem(value: 'cash', child: Text('Cash')),
                DropdownMenuItem(
                    value: 'bank_transfer', child: Text('Bank transfer')),
                DropdownMenuItem(value: 'card', child: Text('Card')),
                DropdownMenuItem(value: 'other', child: Text('Other'))
              ],
              onChanged: (value) {
                if (value != null) setState(() => _method = value);
              },
            ),
            const SizedBox(height: 6),
            Text(
              '${_formatMoney(obligation.outstandingAmount)} outstanding. Enter a smaller amount to record a partial payment.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _chooseDate,
              icon: const Icon(Icons.calendar_today_outlined),
              label: Text('Payment date: ${_formatDate(_paymentDate)}'),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _noteController,
              textCapitalization: TextCapitalization.sentences,
              maxLength: 500,
              decoration: const InputDecoration(
                labelText: 'Note (optional)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _submit,
              child: const Text('Confirm amount received'),
            ),
          ],
        ),
      ),
    );
  }
}

class _PaymentsError extends StatelessWidget {
  const _PaymentsError({required this.message, required this.onRetry});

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

class _EmptyPayments extends StatelessWidget {
  const _EmptyPayments({required this.filter});

  final String filter;

  @override
  Widget build(BuildContext context) {
    final message = switch (filter) {
      'paid' => 'No paid obligations yet.',
      'all' => 'No payment obligations yet. Add a driver and their agreement.',
      'due' => 'No payments are due today.',
      'overdue' => 'No overdue payments.',
      'partially_paid' => 'No partially paid obligations.',
      _ => 'No upcoming or outstanding obligations.',
    };
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(message, textAlign: TextAlign.center),
      ),
    );
  }
}

String _formatMoney(double amount) => '\$${amount.toStringAsFixed(2)}';

String _formatDate(DateTime date) => '${date.day.toString().padLeft(2, '0')}/'
    '${date.month.toString().padLeft(2, '0')}/${date.year}';
