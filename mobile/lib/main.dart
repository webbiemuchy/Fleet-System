import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'screens/documents_page.dart';
import 'screens/expenses_page.dart';
import 'screens/finance_page.dart';
import 'screens/maintenance_page.dart';
import 'screens/reminders_page.dart';
import 'screens/vehicles_hub_page.dart';
import 'services/fleet_api.dart';
import 'services/reminder_notification_service.dart';
import 'mxm_wordmark.dart';
import 'operations_app.dart';

void main() => runApp(const OperationsApp());

class MxmFleetApp extends StatefulWidget {
  const MxmFleetApp({super.key});

  @override
  State<MxmFleetApp> createState() => _MxmFleetAppState();
}

class _MxmFleetAppState extends State<MxmFleetApp> {
  bool _dark = true;
  bool _loaded = false;
  String? _preferredName;

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _preferredName = prefs.getString('preferred_name')?.trim();
      _loaded = true;
    });
  }

  Future<void> _saveName(String name) async {
    final cleanName = name.trim();
    if (cleanName.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('preferred_name', cleanName);
    if (mounted) setState(() => _preferredName = cleanName);
  }

  @override
  Widget build(BuildContext context) {
    const gold = Color(0xFFF2B544);
    final scheme = ColorScheme.fromSeed(
      seedColor: gold,
      brightness: _dark ? Brightness.dark : Brightness.light,
      surface: _dark ? const Color(0xFF111A25) : const Color(0xFFF7F8FA),
    );
    return MaterialApp(
      title: 'Management',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: scheme,
        useMaterial3: true,
        scaffoldBackgroundColor:
            _dark ? const Color(0xFF070D15) : const Color(0xFFF3F5F8),
        appBarTheme: AppBarTheme(
          backgroundColor: _dark ? const Color(0xFF080E17) : scheme.surface,
          foregroundColor: scheme.onSurface,
          elevation: 0,
        ),
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: _dark ? const Color(0xFF0A111B) : scheme.surface,
          indicatorColor: gold.withValues(alpha: .18),
          labelTextStyle: WidgetStateProperty.resolveWith((states) => TextStyle(
                color: states.contains(WidgetState.selected) ? gold : null,
                fontWeight: states.contains(WidgetState.selected)
                    ? FontWeight.w700
                    : FontWeight.w500,
              )),
        ),
        cardTheme: CardThemeData(
          color: _dark ? const Color(0xFF121B27) : Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(
              color: _dark ? const Color(0xFF293441) : const Color(0xFFE3E7EC),
            ),
          ),
        ),
      ),
      home: !_loaded
          ? const _BrandLoadingScreen()
          : _preferredName == null || _preferredName!.isEmpty
              ? _NameSetup(onSave: _saveName)
              : FleetHomePage(
                  dark: _dark,
                  preferredName: _preferredName!,
                  onSaveName: _saveName,
                  onToggleTheme: () => setState(() => _dark = !_dark),
                ),
    );
  }
}

class _NameSetup extends StatefulWidget {
  const _NameSetup({required this.onSave});
  final ValueChanged<String> onSave;
  @override
  State<_NameSetup> createState() => _NameSetupState();
}

class _NameSetupState extends State<_NameSetup> {
  final _controller = TextEditingController();
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const MxmWordmark(fontSize: 54),
              const SizedBox(height: 18),
              Text('What should we call you?',
                  style: Theme.of(context).textTheme.headlineSmall,
                  textAlign: TextAlign.center),
              const SizedBox(height: 8),
              const Text('We’ll use your preferred name in greetings.'),
              const SizedBox(height: 20),
              TextField(
                  controller: _controller,
                  textCapitalization: TextCapitalization.words,
                  autofocus: true,
                  decoration: const InputDecoration(
                      labelText: 'Your name', border: OutlineInputBorder())),
              const SizedBox(height: 16),
              FilledButton(
                  onPressed: () {
                    final name = _controller.text.trim();
                    if (name.isNotEmpty) widget.onSave(name);
                  },
                  child: const Text('Continue')),
            ]),
          ),
        ),
      );
}

String _timeGreeting() {
  final hour = DateTime.now().hour;
  if (hour >= 5 && hour < 12) return 'Good morning';
  if (hour >= 12 && hour < 17) return 'Good afternoon';
  return 'Good evening';
}

class FleetHomePage extends StatefulWidget {
  const FleetHomePage(
      {required this.dark,
      required this.onToggleTheme,
      this.api,
      this.preferredName = 'Owner',
      this.onSaveName,
      super.key});

  final bool dark;
  final VoidCallback onToggleTheme;
  final FleetApi? api;
  final String preferredName;
  final Future<void> Function(String)? onSaveName;

  @override
  State<FleetHomePage> createState() => _FleetHomePageState();
}

class _FleetHomePageState extends State<FleetHomePage> {
  late final FleetApi _api = widget.api ?? FleetApi();
  String _module = 'Home';
  String _period = 'This Week';
  late DateTime _start;
  late DateTime _end;
  late Future<Map<String, dynamic>> _summary;
  int _seenDataRevision = 0;

  @override
  void initState() {
    super.initState();
    _setPeriodDates('This Week');
    _summary = _loadSummary();
    _seenDataRevision = _api.dataRevision;
    _api.addListener(_handleDataChange);
    unawaited(_initializeReminderNotifications());
    if (widget.api == null) _api.startAutoSync();
  }

  Future<void> _initializeReminderNotifications() async {
    try {
      final notifications = ReminderNotificationService.instance;
      await notifications.initialize(onNotificationTap: _openReminders);
      if (await notifications.wasLaunchedFromNotification()) _openReminders();
      await notifications.syncIfEnabled(_api);
    } catch (error) {
      debugPrint('Could not initialize reminder notifications: $error');
    }
  }

  void _openReminders() {
    if (!mounted) return;
    setState(() => _module = 'Reminders');
  }

  Future<void> _refreshReminderNotifications() async {
    try {
      await ReminderNotificationService.instance.syncIfEnabled(_api);
    } catch (error) {
      debugPrint('Could not refresh reminder notifications: $error');
    }
  }

  void _handleDataChange() {
    if (!mounted || _api.dataRevision == _seenDataRevision) return;
    _seenDataRevision = _api.dataRevision;
    unawaited(_refreshReminderNotifications());
    if (_module == 'Home') {
      setState(() => _summary = _loadSummary());
    }
  }

  @override
  void dispose() {
    _api.removeListener(_handleDataChange);
    super.dispose();
  }

  void _setPeriodDates(String period) {
    final today = DateUtils.dateOnly(DateTime.now());
    switch (period) {
      case 'This Month':
        _start = DateTime(today.year, today.month);
        _end = DateTime(today.year, today.month + 1, 0);
      case 'Last Month':
        _start = DateTime(today.year, today.month - 1);
        _end = DateTime(today.year, today.month, 0);
      case 'This Year':
        _start = DateTime(today.year);
        _end = DateTime(today.year, 12, 31);
      default:
        _start = today.subtract(Duration(days: today.weekday - 1));
        _end = _start.add(const Duration(days: 6));
    }
  }

  Future<Map<String, dynamic>> _loadSummary() =>
      _api.fetchDashboard(startDate: _start, endDate: _end);

  void _refreshSummary() {
    setState(() {
      _summary = _loadSummary();
    });
  }

  void _selectPeriod(String period) {
    setState(() {
      _period = period;
      if (period != 'Custom') _setPeriodDates(period);
      _summary = _loadSummary();
    });
    if (period == 'Custom') _chooseCustomRange();
  }

  Future<void> _chooseCustomRange() async {
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      initialDateRange: DateTimeRange(start: _start, end: _end),
    );
    if (range == null || !mounted) return;
    setState(() {
      _start = range.start;
      _end = range.end;
      _summary = _loadSummary();
    });
  }

  void _navigate(String module) {
    setState(() {
      _module = module;
      if (module == 'Home') {
        _seenDataRevision = _api.dataRevision;
        _summary = _loadSummary();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final title = switch (_module) {
      'Home' => _timeGreeting(),
      'Finance' => 'Finance',
      _ => _module,
    };
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 76,
        title: Row(
          children: [
            const Icon(Icons.directions_car_filled_outlined,
                color: Color(0xFFF2B544), size: 31),
            const SizedBox(width: 8),
            const Text('MxM',
                style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFFF2B544),
                    letterSpacing: 1)),
            const SizedBox(width: 12),
            if (_module != 'Home')
              Text(title, style: Theme.of(context).textTheme.titleLarge),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Reminders',
            onPressed: () => _navigate('Reminders'),
            icon: const Icon(Icons.notifications_none_rounded),
          ),
          Padding(
            padding: EdgeInsets.only(left: 4, right: 16),
            child: CircleAvatar(
              radius: 19,
              backgroundColor: Color(0xFF273240),
              child: Text(widget.preferredName.characters.first.toUpperCase(),
                  style: TextStyle(
                      color: Color(0xFFF2B544), fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
      body: Column(children: [
        AnimatedBuilder(
          animation: _api,
          builder: (context, _) => (_api.isOnline && _api.pendingCount == 0)
              ? const SizedBox.shrink()
              : MaterialBanner(
                  content: Text(_api.isOnline
                      ? '${_api.pendingCount} change(s) waiting to sync'
                      : 'Offline · showing saved data${_api.pendingCount == 0 ? '' : ' · ${_api.pendingCount} change(s) queued'}'),
                  leading: Icon(_api.isOnline ? Icons.sync : Icons.cloud_off),
                  actions: [
                    TextButton(
                        onPressed: () => _api.syncPending(retryConflicts: true),
                        child: const Text('SYNC'))
                  ],
                ),
        ),
        Expanded(
            child: switch (_module) {
          'Home' => _Dashboard(
              summary: _summary,
              preferredName: widget.preferredName,
              greeting: _timeGreeting(),
              period: _period,
              start: _start,
              end: _end,
              onPeriod: _selectPeriod,
              onRefresh: _refreshSummary,
              onNavigate: _navigate,
            ),
          'Vehicles' => VehiclesHubPage(api: _api),
          'Finance' => FinancePage(api: _api),
          'Reminders' => RemindersPage(api: _api),
          'Maintenance' => MaintenancePage(api: _api),
          'Documents' => DocumentsPage(api: _api),
          'Expenses' => ExpensesPage(api: _api),
          'More' => _MorePage(
              dark: widget.dark,
              preferredName: widget.preferredName,
              api: _api,
              onToggleTheme: widget.onToggleTheme,
              onSaveName: widget.onSaveName,
              onSelect: _navigate),
          _ => _MorePage(
              dark: widget.dark,
              preferredName: widget.preferredName,
              api: _api,
              onToggleTheme: widget.onToggleTheme,
              onSaveName: widget.onSaveName,
              onSelect: _navigate),
        }),
      ]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: switch (_module) {
          'Vehicles' => 1,
          'Finance' || 'Expenses' => 2,
          'Maintenance' => 3,
          'More' || 'Reminders' || 'Documents' => 4,
          _ => 0,
        },
        onDestinationSelected: (index) => _navigate(const [
          'Home',
          'Vehicles',
          'Finance',
          'Maintenance',
          'More'
        ][index]),
        destinations: const [
          NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home_rounded),
              label: 'Home'),
          NavigationDestination(
              icon: Icon(Icons.directions_car_outlined),
              selectedIcon: Icon(Icons.directions_car),
              label: 'Vehicles'),
          NavigationDestination(
              icon: Icon(Icons.account_balance_wallet_outlined),
              selectedIcon: Icon(Icons.account_balance_wallet),
              label: 'Finance'),
          NavigationDestination(
              icon: Icon(Icons.build_outlined),
              selectedIcon: Icon(Icons.build),
              label: 'Maintenance'),
          NavigationDestination(icon: Icon(Icons.more_horiz), label: 'More'),
        ],
      ),
    );
  }
}

class _Dashboard extends StatelessWidget {
  const _Dashboard(
      {required this.summary,
      required this.preferredName,
      required this.greeting,
      required this.period,
      required this.start,
      required this.end,
      required this.onPeriod,
      required this.onRefresh,
      required this.onNavigate});
  final Future<Map<String, dynamic>> summary;
  final String preferredName;
  final String greeting;
  final String period;
  final DateTime start;
  final DateTime end;
  final ValueChanged<String> onPeriod;
  final VoidCallback onRefresh;
  final ValueChanged<String> onNavigate;

  @override
  Widget build(BuildContext context) => RefreshIndicator(
        onRefresh: () async => onRefresh(),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 26),
          children: [
            Row(
              children: [
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text('$greeting, $preferredName!',
                          style: Theme.of(context)
                              .textTheme
                              .headlineSmall
                              ?.copyWith(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 3),
                      Text('Here’s your business overview',
                          style: Theme.of(context)
                              .textTheme
                              .bodyLarge
                              ?.copyWith(color: Colors.white70)),
                    ])),
                PopupMenuButton<String>(
                  initialValue: period,
                  onSelected: onPeriod,
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'This Week', child: Text('This Week')),
                    PopupMenuItem(
                        value: 'This Month', child: Text('This Month')),
                    PopupMenuItem(
                        value: 'Last Month', child: Text('Last Month')),
                    PopupMenuItem(value: 'This Year', child: Text('This Year')),
                    PopupMenuItem(value: 'Custom', child: Text('Custom range')),
                  ],
                  child: Chip(
                      avatar: const Icon(Icons.calendar_month, size: 18),
                      label: Text(period)),
                ),
              ],
            ),
            const SizedBox(height: 18),
            FutureBuilder<Map<String, dynamic>>(
              future: summary,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const SizedBox(
                      height: 280,
                      child: Center(child: CircularProgressIndicator()));
                }
                if (snapshot.hasError) {
                  return Card(
                      child: ListTile(
                    leading:
                        const Icon(Icons.cloud_off, color: Color(0xFFF2B544)),
                    title: const Text('Business overview unavailable'),
                    subtitle: Text('${snapshot.error}'),
                    trailing: IconButton(
                        onPressed: onRefresh, icon: const Icon(Icons.refresh)),
                  ));
                }
                final data = snapshot.data!;
                final expected = _amount(data['expected_income']);
                final collected = _amount(data['collected_income']);
                final outstanding = _amount(data['outstanding_payments']);
                final expenses = _amount(data['total_expenses']);
                final overdueCount = data['overdue_count'] as int? ?? 0;
                final income = (data['income_series'] as List? ?? [])
                    .cast<Map<String, dynamic>>();
                final costs = (data['expense_series'] as List? ?? [])
                    .cast<Map<String, dynamic>>();
                final reminders = (data['upcoming_reminders'] as List? ?? [])
                    .cast<Map<String, dynamic>>();
                return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      GridView.count(
                        crossAxisCount: 2,
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 10,
                        childAspectRatio: 1.65,
                        children: [
                          _MetricCard(
                              label: 'Expected income',
                              amount: expected,
                              icon: Icons.account_balance_wallet_outlined),
                          _MetricCard(
                              label: 'Collected',
                              amount: collected,
                              icon: Icons.check_circle_outline,
                              progress: expected <= 0
                                  ? 0
                                  : (collected / expected).clamp(0, 1)),
                          _MetricCard(
                              label: 'Outstanding',
                              amount: outstanding,
                              icon: Icons.warning_amber_rounded,
                              onTap: () => onNavigate('Finance')),
                          _MetricCard(
                              label: 'Total expenses',
                              amount: expenses,
                              icon: Icons.local_gas_station_outlined,
                              onTap: () => onNavigate('Expenses')),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Card(
                          child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(children: [
                                      const Icon(Icons.bar_chart_rounded,
                                          color: Color(0xFFF2B544)),
                                      const SizedBox(width: 10),
                                      Expanded(
                                          child: Text('Business Performance',
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .titleLarge
                                                  ?.copyWith(
                                                      fontWeight:
                                                          FontWeight.w700))),
                                      TextButton(
                                          onPressed: () =>
                                              onNavigate('Finance'),
                                          child: const Text('View report'))
                                    ]),
                                    const SizedBox(height: 8),
                                    const Row(children: [
                                      _Legend(
                                          color: Color(0xFFF2B544),
                                          label: 'Income'),
                                      SizedBox(width: 18),
                                      _Legend(
                                          color: Color(0xFFA5AAB3),
                                          label: 'Expenses')
                                    ]),
                                    const SizedBox(height: 14),
                                    SizedBox(
                                        height: 170,
                                        child: _PerformanceChart(
                                            income: income, expenses: costs)),
                                    Text(
                                        '${_formatDate(start)} – ${_formatDate(end)} · Collected income vs paid expenses',
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(color: Colors.white60)),
                                  ]))),
                      const SizedBox(height: 12),
                      Card(
                          color: const Color(0xFF211D16),
                          child: ListTile(
                            leading: const Icon(Icons.notifications_active,
                                color: Color(0xFFF2B544), size: 30),
                            title: const Text('Action Required',
                                style: TextStyle(
                                    color: Color(0xFFF2B544),
                                    fontWeight: FontWeight.w700)),
                            subtitle: Text(overdueCount == 0
                                ? 'No overdue payments'
                                : '$overdueCount payment${overdueCount == 1 ? '' : 's'} overdue'),
                            trailing: TextButton(
                                onPressed: () => onNavigate('Finance'),
                                child: const Text('View all →')),
                          )),
                      const SizedBox(height: 12),
                      Card(
                          child: Column(children: [
                        ListTile(
                            leading: const Icon(Icons.calendar_month,
                                color: Color(0xFFF2B544)),
                            title: const Text('Upcoming Reminders'),
                            trailing: TextButton(
                                onPressed: () => onNavigate('Reminders'),
                                child: const Text('View all →'))),
                        if (reminders.isEmpty)
                          const ListTile(title: Text('No upcoming reminders')),
                        for (final reminder in reminders.take(4))
                          ListTile(
                            dense: true,
                            leading: Icon(
                                reminder['due_mileage_km'] != null
                                    ? Icons.build_outlined
                                    : Icons.event_note_outlined,
                                color: const Color(0xFFF2B544)),
                            title: Text(
                                reminder['title'] as String? ?? 'Reminder'),
                            subtitle:
                                Text(reminder['description'] as String? ?? ''),
                            trailing: Text(reminder['due_date'] == null
                                ? '${reminder['due_mileage_km']} km'
                                : _formatIsoDate(
                                    reminder['due_date'] as String)),
                          ),
                      ])),
                      const SizedBox(height: 12),
                      Text(
                          'Net operating balance: ${_money(_amount(data['net_operating_balance']))}',
                          style: Theme.of(context).textTheme.titleMedium),
                      Text(
                          'Collected income less paid owner expenses for the selected period. This is not accounting profit.',
                          style: Theme.of(context).textTheme.bodySmall),
                    ]);
              },
            ),
          ],
        ),
      );
}

class _MetricCard extends StatelessWidget {
  const _MetricCard(
      {required this.label,
      required this.amount,
      required this.icon,
      this.progress,
      this.onTap});
  final String label;
  final double amount;
  final IconData icon;
  final double? progress;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Card(
      child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(20),
          child: Padding(
              padding: const EdgeInsets.all(13),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(icon, color: const Color(0xFFF2B544), size: 24),
                    const Spacer(),
                    Text(label, style: Theme.of(context).textTheme.bodySmall),
                    const SizedBox(height: 3),
                    Text(_money(amount),
                        style: Theme.of(context)
                            .textTheme
                            .titleLarge
                            ?.copyWith(fontWeight: FontWeight.w800)),
                    if (progress != null) ...[
                      const SizedBox(height: 5),
                      LinearProgressIndicator(
                          value: progress,
                          minHeight: 5,
                          color: const Color(0xFFF2B544),
                          backgroundColor: Colors.white12)
                    ],
                  ]))));
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.label});
  final Color color;
  final String label;
  @override
  Widget build(BuildContext context) => Row(children: [
        CircleAvatar(radius: 5, backgroundColor: color),
        const SizedBox(width: 6),
        Text(label)
      ]);
}

class _PerformanceChart extends StatelessWidget {
  const _PerformanceChart({required this.income, required this.expenses});
  final List<Map<String, dynamic>> income;
  final List<Map<String, dynamic>> expenses;
  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: _ChartPainter(
          income.map((item) => _amount(item['amount'])).toList(),
          expenses.map((item) => _amount(item['amount'])).toList(),
          Theme.of(context).colorScheme.onSurface.withValues(alpha: .14),
        ),
        child: const SizedBox.expand(),
      );
}

class _ChartPainter extends CustomPainter {
  _ChartPainter(this.income, this.expenses, this.gridColor);
  final List<double> income;
  final List<double> expenses;
  final Color gridColor;
  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (var i = 0; i < 4; i++) {
      final y = size.height * i / 3;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    final maxValue =
        [...income, ...expenses].fold<double>(0, (a, b) => a > b ? a : b);
    if (maxValue <= 0) return;
    void drawSeries(List<double> values, Color color) {
      if (values.isEmpty) return;
      final path = Path();
      for (var i = 0; i < values.length; i++) {
        final x = values.length == 1
            ? size.width / 2
            : size.width * i / (values.length - 1);
        final y = size.height - (values[i] / maxValue * (size.height - 12)) - 6;
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(
          path,
          Paint()
            ..color = color
            ..strokeWidth = 3
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round);
      for (var i = 0; i < values.length; i++) {
        final x = values.length == 1
            ? size.width / 2
            : size.width * i / (values.length - 1);
        final y = size.height - (values[i] / maxValue * (size.height - 12)) - 6;
        canvas.drawCircle(Offset(x, y), 4, Paint()..color = color);
      }
    }

    drawSeries(income, const Color(0xFFF2B544));
    drawSeries(expenses, const Color(0xFFA5AAB3));
  }

  @override
  bool shouldRepaint(covariant _ChartPainter oldDelegate) =>
      oldDelegate.income != income ||
      oldDelegate.expenses != expenses ||
      oldDelegate.gridColor != gridColor;
}

class _MorePage extends StatelessWidget {
  const _MorePage(
      {required this.dark,
      required this.preferredName,
      required this.api,
      required this.onToggleTheme,
      required this.onSaveName,
      required this.onSelect});
  final bool dark;
  final String preferredName;
  final FleetApi api;
  final VoidCallback onToggleTheme;
  final Future<void> Function(String)? onSaveName;
  final ValueChanged<String> onSelect;
  @override
  Widget build(BuildContext context) =>
      ListView(padding: const EdgeInsets.all(16), children: [
        Text('OPERATIONS',
            style: Theme.of(context)
                .textTheme
                .labelSmall
                ?.copyWith(color: const Color(0xFFF2B544), letterSpacing: 1.4)),
        const SizedBox(height: 8),
        for (final item in const [
          ('Reminders', Icons.notifications_none),
          ('Documents', Icons.description_outlined)
        ])
          Card(
              child: ListTile(
                  leading: Icon(item.$2, color: const Color(0xFFF2B544)),
                  title: Text(item.$1),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => onSelect(item.$1))),
        Card(
            child: ListTile(
          leading: const Icon(Icons.person_outline),
          title: const Text('Preferred name'),
          subtitle: Text(preferredName),
          trailing: const Icon(Icons.edit_outlined),
          onTap: onSaveName == null
              ? null
              : () async {
                  final name = await showDialog<String>(
                      context: context,
                      builder: (_) =>
                          _PreferredNameDialog(initialName: preferredName));
                  if (!context.mounted) return;
                  if (name != null && name.trim().isNotEmpty) {
                    await onSaveName!(name.trim());
                  }
                },
        )),
        Card(
            child: ListTile(
          leading: const Icon(Icons.sync),
          title: const Text('Offline changes and sync'),
          subtitle: AnimatedBuilder(
              animation: api,
              builder: (_, __) => Text(api.isOnline
                  ? '${api.pendingCount} changes waiting to sync'
                  : 'Offline · ${api.pendingCount} changes queued')),
          onTap: () async {
            final conflicts = await api.queuedConflicts();
            if (!context.mounted) return;
            showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                      title: const Text('Sync status'),
                      content: conflicts.isEmpty
                          ? Text(
                              '${api.pendingCount} change(s) are queued. They sync automatically when the backend is reachable.')
                          : SizedBox(
                              width: 420,
                              child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Text(
                                        'Some changes need a choice. Retrying keeps your local change; accepting server data discards the queued change.'),
                                    const SizedBox(height: 12),
                                    Flexible(
                                        child: ListView(
                                            shrinkWrap: true,
                                            children: [
                                          for (final item in conflicts)
                                            ExpansionTile(
                                              title: Text(
                                                  '${item.method} ${item.path}'),
                                              subtitle: Text(
                                                  item.error ?? 'Conflict'),
                                              children: [
                                                ListTile(
                                                  title: const Text(
                                                      'Your queued change'),
                                                  subtitle: Text(
                                                      item.body.toString()),
                                                ),
                                                FutureBuilder<Object?>(
                                                  future:
                                                      api.serverValueFor(item),
                                                  builder:
                                                      (context, snapshot) =>
                                                          ListTile(
                                                    title: const Text(
                                                        'Current server data'),
                                                    subtitle: Text(snapshot
                                                                .connectionState ==
                                                            ConnectionState
                                                                .waiting
                                                        ? 'Loading…'
                                                        : '${snapshot.data ?? snapshot.error}'),
                                                  ),
                                                ),
                                              ],
                                            )
                                        ])),
                                  ])),
                      actions: [
                        TextButton(
                            onPressed: api.isOnline
                                ? () {
                                    api.discardConflicts();
                                    Navigator.pop(context);
                                  }
                                : null,
                            child: const Text('Use server data')),
                        FilledButton(
                            onPressed: () {
                              api.syncPending(retryConflicts: true);
                              Navigator.pop(context);
                            },
                            child: const Text('Keep mine and retry')),
                      ],
                    ));
          },
        )),
        Card(
            child: SwitchListTile(
                value: dark,
                onChanged: (_) => onToggleTheme(),
                title: const Text('Dark theme'),
                secondary: const Icon(Icons.dark_mode_outlined))),
        const SizedBox(height: 18),
        const Text(
            'MxM fleet · Payments are recorded manually after you receive them directly.'),
      ]);
}

class _PreferredNameDialog extends StatefulWidget {
  const _PreferredNameDialog({required this.initialName});
  final String initialName;

  @override
  State<_PreferredNameDialog> createState() => _PreferredNameDialogState();
}

class _PreferredNameDialogState extends State<_PreferredNameDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Change preferred name'),
        content: TextField(
          controller: _controller,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Name'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, _controller.text.trim()),
              child: const Text('Save')),
        ],
      );
}

class _BrandLoadingScreen extends StatelessWidget {
  const _BrandLoadingScreen();

  @override
  Widget build(BuildContext context) => const Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            MxmWordmark(fontSize: 58),
            SizedBox(height: 24),
            SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: Color(0xFFF2B544),
              ),
            ),
          ]),
        ),
      );
}

double _amount(Object? value) =>
    value is num ? value.toDouble() : double.tryParse('$value') ?? 0;
String _money(double amount) => '\$${amount.toStringAsFixed(0)}';
String _formatDate(DateTime date) => '${date.day} ${_month(date.month)}';
String _formatIsoDate(String value) => _formatDate(DateTime.parse(value));
String _month(int month) => const [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec'
    ][month - 1];
