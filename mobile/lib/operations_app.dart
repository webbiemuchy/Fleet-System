import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'screens/drivers_page.dart';
import 'screens/financial_report.dart';
import 'screens/maintenance_page.dart';
import 'screens/payments_page.dart' show showRecordPaymentSheet;
import 'screens/reminders_page.dart';
import 'screens/vehicles_page.dart';
import 'services/csv_export.dart';
import 'services/fleet_api.dart';
import 'services/reminder_notification_service.dart';

const _lime = Color(0xFF9DBB2E);
const _ink = Color(0xFF171A12);
const _pageLight = Color(0xFFF8F6F0);
const _pageDark = Color(0xFF141613);

class OperationsApp extends StatefulWidget {
  const OperationsApp({super.key});

  @override
  State<OperationsApp> createState() => _OperationsAppState();
}

class _OperationsAppState extends State<OperationsApp> {
  final FleetApi _api = FleetApi();
  bool _dark = true;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (mounted) setState(() => _dark = prefs.getBool('mxm_dark') ?? true);
    });
  }

  void _setDark(bool value) {
    setState(() => _dark = value);
    SharedPreferences.getInstance()
        .then((prefs) => prefs.setBool('mxm_dark', value));
  }

  Route<dynamic> _route(RouteSettings settings) => MaterialPageRoute<void>(
        settings: settings,
        builder: (_) => _AuthGate(
          api: _api,
          dark: _dark,
          setDark: _setDark,
          path: settings.name ?? '/',
        ),
      );

  @override
  Widget build(BuildContext context) {
    final brightness = _dark ? Brightness.dark : Brightness.light;
    final scheme = ColorScheme.fromSeed(
        seedColor: _lime,
        brightness: brightness,
        surface: _dark ? const Color(0xFF1C2019) : Colors.white,
        error: const Color(0xFFC84840));
    return MaterialApp(
      title: 'MxM Management',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: brightness,
        colorScheme: scheme,
        scaffoldBackgroundColor: _dark ? _pageDark : _pageLight,
        fontFamily: 'Inter Tight',
        textTheme: ThemeData(brightness: brightness).textTheme.apply(
              fontFamily: 'Inter Tight',
              bodyColor:
                  _dark ? const Color(0xFFE8EADD) : const Color(0xFF20221A),
              displayColor:
                  _dark ? const Color(0xFFE8EADD) : const Color(0xFF20221A),
            ),
        appBarTheme: AppBarTheme(
          backgroundColor: _dark ? _pageDark : _pageLight,
          foregroundColor: scheme.onSurface,
          elevation: 0,
        ),
        cardTheme: CardThemeData(
          color: scheme.surface,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(
                color:
                    _dark ? const Color(0xFF30342B) : const Color(0xFFE5E2D9)),
          ),
        ),
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: scheme.surface,
          indicatorColor: _lime.withValues(alpha: .22),
          height: 68,
        ),
        floatingActionButtonTheme: const FloatingActionButtonThemeData(
          backgroundColor: _lime,
          foregroundColor: _ink,
        ),
      ),
      onGenerateRoute: _route,
      onGenerateInitialRoutes: (initialRoute) =>
          [_route(RouteSettings(name: initialRoute))],
      initialRoute: Uri.base.path.isEmpty ? '/' : Uri.base.path,
      builder: (context, child) => LayoutBuilder(builder: (context, bounds) {
        if (bounds.maxWidth < 768) return child ?? const SizedBox.shrink();
        return ColoredBox(
          color: _dark ? const Color(0xFF20221D) : const Color(0xFFE9E4D8),
          child: Center(
            child: Container(
              width: 430,
              height: 860,
              decoration: BoxDecoration(
                color: _dark ? _pageDark : _pageLight,
                borderRadius: BorderRadius.circular(36),
                border: Border.all(
                    color: _dark
                        ? const Color(0xFF464A40)
                        : const Color(0xFFD5D0C4)),
                boxShadow: const [
                  BoxShadow(
                      color: Color(0x33000000),
                      blurRadius: 42,
                      offset: Offset(0, 20))
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: child,
            ),
          ),
        );
      }),
    );
  }
}

class _AuthGate extends StatefulWidget {
  const _AuthGate(
      {required this.api,
      required this.dark,
      required this.setDark,
      required this.path});
  final FleetApi api;
  final bool dark;
  final ValueChanged<bool> setDark;
  final String path;

  @override
  State<_AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<_AuthGate> {
  bool _ready = false;
  Map<String, dynamic>? _user;
  String? _restoreError;

  @override
  void initState() {
    super.initState();
    widget.api.restoreSession().then((user) {
      if (!mounted) return;
      setState(() {
        _user = user;
        _ready = true;
        if (user == null && !widget.api.isOnline)
          _restoreError = 'Connect once to sign in and save your session.';
      });
      if (user != null) {
        widget.api.startAutoSync();
        unawaited(_initializeNotifications());
      }
    }).catchError((Object error) {
      if (mounted)
        setState(() {
          _ready = true;
          _restoreError = '$error';
        });
    });
  }

  Future<void> _signIn(String email, String password) async {
    final user = await widget.api.signIn(email, password);
    _finishAuthentication(user);
  }

  Future<void> _verifyEmail(String email, String code, String? password) async {
    final user = await widget.api.verifyEmail(email, code, password: password);
    _finishAuthentication(user);
  }

  void _finishAuthentication(Map<String, dynamic> user) {
    if (!mounted) return;
    widget.api.startAutoSync();
    unawaited(_initializeNotifications());
    setState(() => _user = user);
  }

  Future<void> _register(String name, String email, String password) async {
    final user = await widget.api.register(name, email, password);
    _finishAuthentication(user);
  }

  Future<void> _resendCode(String email) =>
      widget.api.resendVerification(email);

  Future<void> _initializeNotifications() async {
    try {
      final service = ReminderNotificationService.instance;
      await service.initialize(onNotificationTap: () {
        if (mounted) Navigator.of(context).pushNamed('/alerts');
      });
      await service.syncIfEnabled(widget.api);
      if (await service.wasLaunchedFromNotification() && mounted) {
        Navigator.of(context).pushNamed('/alerts');
      }
    } catch (_) {
      // Notification permission is optional; in-app alerts remain available.
    }
  }

  Future<void> _signOut() async {
    await widget.api.signOut();
    if (mounted) setState(() => _user = null);
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready)
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_user == null)
      return _SignInPage(
          onSignIn: _signIn,
          onRegister: _register,
          onVerify: _verifyEmail,
          onResend: _resendCode,
          error: _restoreError);
    final page = _buildPage(widget.path);
    return _OperationsShell(
      api: widget.api,
      user: _user!,
      dark: widget.dark,
      setDark: widget.setDark,
      onSignOut: _signOut,
      path: widget.path,
      child: page,
    );
  }

  Widget _buildPage(String path) {
    final uri = Uri.parse(path);
    final parts = uri.pathSegments;
    if (parts.isEmpty) {
      return _DashboardPage(
        api: widget.api,
        onOpen: _push,
        firstName:
            (_user!['display_name'] as String? ?? 'MxM').split(' ').first,
      );
    }
    switch (parts.first) {
      case 'vehicles':
        return parts.length > 1
            ? _VehicleDetailPage(
                api: widget.api,
                id: int.tryParse(parts[1]) ?? -1,
                onOpen: _push)
            : _FleetListPage(
                api: widget.api, onOpen: _push, showDrivers: false);
      case 'drivers':
        return parts.length > 1
            ? _DriverDetailPage(
                api: widget.api,
                id: int.tryParse(parts[1]) ?? -1,
                onOpen: _push)
            : _FleetListPage(api: widget.api, onOpen: _push, showDrivers: true);
      case 'finance':
        return _FinanceRoute(
            api: widget.api,
            vehicleId: int.tryParse(uri.queryParameters['vehicle_id'] ?? ''));
      case 'maintenance':
        return MaintenancePage(api: widget.api);
      case 'reports':
        return _ReportsPage(api: widget.api);
      case 'alerts':
        return RemindersPage(api: widget.api);
      case 'settings':
        return _SettingsPage(
            api: widget.api,
            user: _user!,
            dark: widget.dark,
            setDark: widget.setDark,
            onSignOut: _signOut);
      case 'team':
        return (_user!['role'] == 'admin')
            ? _TeamPage(api: widget.api)
            : const Center(child: Text('Workspace admin access is required.'));
      default:
        return _DashboardPage(
          api: widget.api,
          onOpen: _push,
          firstName:
              (_user!['display_name'] as String? ?? 'MxM').split(' ').first,
        );
    }
  }

  void _push(String path) => Navigator.of(context).pushNamed(path);
}

class _SignInPage extends StatefulWidget {
  const _SignInPage(
      {required this.onSignIn,
      required this.onRegister,
      required this.onVerify,
      required this.onResend,
      this.error});
  final Future<void> Function(String, String) onSignIn;
  final Future<void> Function(String, String, String) onRegister;
  final Future<void> Function(String, String, String?) onVerify;
  final Future<void> Function(String) onResend;
  final String? error;
  @override
  State<_SignInPage> createState() => _SignInPageStateV2();
}

class _SignInPageStateV2 extends State<_SignInPage> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  String _mode = 'signin';
  bool _registrationStarted = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_mode == 'signin') {
        await widget.onSignIn(_email.text, _password.text);
      } else if (_mode == 'register') {
        if (_password.text.length < 12) {
          throw const FormatException(
              'Use a password with at least 12 characters.');
        }
        await widget.onRegister(_name.text, _email.text, _password.text);
      } else {
        await widget.onVerify(
            _email.text,
            _code.text,
            _registrationStarted || _password.text.isEmpty
                ? null
                : _password.text);
      }
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resend() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onResend(_email.text);
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
            child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 370),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Center(child: _BrandMark(size: 48)),
                  const SizedBox(height: 18),
                  Text('MxM Management',
                      textAlign: TextAlign.center,
                      style: Theme.of(context)
                          .textTheme
                          .headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  Text(
                      switch (_mode) {
                        'register' => 'Create your private fleet workspace.',
                        'verify' => 'Enter the code sent to your email.',
                        _ => 'Sign in to manage your fleet.'
                      },
                      textAlign: TextAlign.center),
                  const SizedBox(height: 26),
                  if (_mode == 'register') ...[
                    TextField(
                        controller: _name,
                        textCapitalization: TextCapitalization.words,
                        decoration: const InputDecoration(
                            labelText: 'FULL NAME',
                            border: OutlineInputBorder())),
                    const SizedBox(height: 12),
                  ],
                  TextField(
                      controller: _email,
                      enabled: _mode != 'verify',
                      keyboardType: TextInputType.emailAddress,
                      autofillHints: const [AutofillHints.username],
                      decoration: const InputDecoration(
                          labelText: 'EMAIL', border: OutlineInputBorder())),
                  if (_mode == 'signin' ||
                      _mode == 'register' ||
                      (_mode == 'verify' && !_registrationStarted)) ...[
                    const SizedBox(height: 12),
                    TextField(
                        controller: _password,
                        obscureText: true,
                        autofillHints: const [AutofillHints.password],
                        decoration: InputDecoration(
                            labelText: _mode == 'verify'
                                ? 'SET PASSWORD (INVITED USERS)'
                                : 'PASSWORD',
                            helperText: _mode == 'register'
                                ? 'At least 12 characters'
                                : null,
                            border: const OutlineInputBorder())),
                  ],
                  if (_mode == 'verify') ...[
                    const SizedBox(height: 12),
                    TextField(
                        controller: _code,
                        keyboardType: TextInputType.number,
                        maxLength: 6,
                        textAlign: TextAlign.center,
                        decoration: const InputDecoration(
                            labelText: 'EMAIL CODE',
                            border: OutlineInputBorder())),
                  ],
                  if (_error != null || widget.error != null) ...[
                    const SizedBox(height: 10),
                    Text(_error ?? widget.error!,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error)),
                  ],
                  const SizedBox(height: 18),
                  FilledButton(
                      onPressed: _busy ? null : _submit,
                      style: FilledButton.styleFrom(
                          backgroundColor: _lime,
                          foregroundColor: _ink,
                          padding: const EdgeInsets.symmetric(vertical: 16)),
                      child: Text(_busy
                          ? 'Please wait…'
                          : switch (_mode) {
                              'register' => 'Create account',
                              'verify' => 'Verify email',
                              _ => 'Sign in'
                            })),
                  if (_mode == 'verify')
                    TextButton(
                        onPressed: _busy ? null : _resend,
                        child: const Text('Resend verification code'))
                  else ...[
                    TextButton(
                        onPressed: _busy
                            ? null
                            : () => setState(() {
                                  _mode = _mode == 'register'
                                      ? 'signin'
                                      : 'register';
                                  _error = null;
                                }),
                        child: Text(_mode == 'register'
                            ? 'Already have an account? Sign in'
                            : 'New here? Create an account')),
                    if (_mode == 'signin')
                      TextButton(
                          onPressed: _busy
                              ? null
                              : () => setState(() {
                                    _mode = 'verify';
                                    _registrationStarted = false;
                                    _error = null;
                                  }),
                          child: const Text('Verify an invited account')),
                  ],
                ]),
          ),
        )),
      );
}

class _OperationsShell extends StatelessWidget {
  const _OperationsShell(
      {required this.api,
      required this.user,
      required this.dark,
      required this.setDark,
      required this.onSignOut,
      required this.path,
      required this.child});
  final FleetApi api;
  final Map<String, dynamic> user;
  final bool dark;
  final ValueChanged<bool> setDark;
  final Future<void> Function() onSignOut;
  final String path;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final pageTitle = switch (Uri.parse(path).pathSegments.firstOrNull) {
      null => 'Dashboard',
      'vehicles' => 'Fleet',
      'drivers' => 'Drivers',
      'finance' => 'Finance',
      'maintenance' => 'Service',
      'reports' => 'Reports',
      'alerts' => 'Alerts',
      'settings' => 'Settings',
      _ => 'MxM Management',
    };
    final isDetail = Uri.parse(path).pathSegments.length > 1;
    final selectedIndex = switch (Uri.parse(path).pathSegments.firstOrNull) {
      'vehicles' || 'drivers' => 1,
      'finance' => 2,
      'maintenance' => 3,
      'reports' => 4,
      _ => 0
    };
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 68,
        titleSpacing: 16,
        title: Row(children: [
          const _BrandMark(size: 32),
          const SizedBox(width: 9),
          Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('MxM Management',
                    style: Theme.of(context)
                        .textTheme
                        .titleSmall
                        ?.copyWith(fontWeight: FontWeight.w700)),
                Row(children: [
                  Container(
                      width: 6,
                      height: 6,
                      decoration: const BoxDecoration(
                          color: Color(0xFF4CBA7B), shape: BoxShape.circle)),
                  const SizedBox(width: 5),
                  AnimatedBuilder(
                      animation: api,
                      builder: (_, __) => Text(
                          api.isOnline
                              ? 'SYNCED'
                              : 'OFFLINE · ${api.pendingCount} QUEUED',
                          style: const TextStyle(
                              fontFamily: 'JetBrains Mono',
                              fontSize: 8,
                              letterSpacing: 1.1)))
                ])
              ])
        ]),
        actions: [
          IconButton(
              tooltip: 'Toggle colour mode',
              onPressed: () => setDark(!dark),
              icon: Icon(
                  dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined)),
          IconButton(
              tooltip: 'Alerts',
              onPressed: () => Navigator.of(context).pushNamed('/alerts'),
              icon: const Icon(Icons.notifications_none)),
          IconButton(
              tooltip: 'Settings',
              onPressed: () => Navigator.of(context).pushNamed('/settings'),
              icon: CircleAvatar(
                  radius: 16,
                  backgroundColor: _ink,
                  foregroundColor: _lime,
                  child: Text(
                      _initials(user['display_name'] as String? ??
                          user['email'] as String? ??
                          'MxM'),
                      style: const TextStyle(fontSize: 10))))
        ],
      ),
      body: Column(children: [
        AnimatedBuilder(
          animation: api,
          builder: (context, _) {
            if (api.sessionExpired) {
              return MaterialBanner(
                backgroundColor: const Color(0xFFFFE2A3),
                content: Text(
                    'Your session expired. Saved data is available offline; sign in again to sync.'),
                leading: const Icon(Icons.lock_clock_outlined),
                actions: [
                  TextButton(
                    onPressed: onSignOut,
                    child: const Text('SIGN IN'),
                  )
                ],
              );
            }
            if (!api.isOnline ||
                api.pendingCount > 0 ||
                api.syncError != null) {
              final message = !api.isOnline
                  ? 'Working offline — ${api.pendingCount} changes queued'
                  : api.syncError ??
                      '${api.pendingCount} change(s) waiting to sync';
              return MaterialBanner(
                backgroundColor: const Color(0xFFFFE2A3),
                content: Text(message),
                leading: Icon(api.isOnline ? Icons.sync : Icons.wifi_off),
                actions: [
                  TextButton(
                    onPressed: () => api.syncPending(retryConflicts: true),
                    child: const Text('SYNC NOW'),
                  )
                ],
              );
            }
            return const SizedBox.shrink();
          },
        ),
        Expanded(child: child)
      ]),
      bottomNavigationBar: NavigationBar(
          selectedIndex: selectedIndex,
          onDestinationSelected: (index) {
            final path = const [
              '/',
              '/vehicles',
              '/finance',
              '/maintenance',
              '/reports'
            ][index];
            Navigator.of(context)
                .pushNamedAndRemoveUntil(path, (route) => route.isFirst);
          },
          destinations: const [
            NavigationDestination(
                icon: Icon(Icons.dashboard_outlined),
                selectedIcon: Icon(Icons.dashboard),
                label: 'Home'),
            NavigationDestination(
                icon: Icon(Icons.local_shipping_outlined),
                selectedIcon: Icon(Icons.local_shipping),
                label: 'Fleet'),
            NavigationDestination(
                icon: Icon(Icons.account_balance_wallet_outlined),
                selectedIcon: Icon(Icons.account_balance_wallet),
                label: 'Finance'),
            NavigationDestination(
                icon: Icon(Icons.build_outlined),
                selectedIcon: Icon(Icons.build),
                label: 'Service'),
            NavigationDestination(
                icon: Icon(Icons.bar_chart_outlined),
                selectedIcon: Icon(Icons.bar_chart),
                label: 'Reports')
          ]),
    );
  }
}

class _BrandMark extends StatelessWidget {
  const _BrandMark({required this.size});
  final double size;
  @override
  Widget build(BuildContext context) => Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration:
          BoxDecoration(color: _lime, borderRadius: BorderRadius.circular(10)),
      child: Text('M',
          style: TextStyle(
              color: _ink,
              fontSize: size * .68,
              fontWeight: FontWeight.w900,
              height: 1)));
}

class _DashboardPage extends StatefulWidget {
  const _DashboardPage(
      {required this.api, required this.onOpen, required this.firstName});
  final FleetApi api;
  final ValueChanged<String> onOpen;
  final String firstName;
  @override
  State<_DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<_DashboardPage> {
  late Future<_DashData> _data;
  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final now = DateTime.now();
    final monthStarts =
        List.generate(4, (index) => DateTime(now.year, now.month - 3 + index));
    final monthlyRequests = monthStarts.map((start) => widget.api
        .fetchVehiclePerformance(
            startDate: start,
            endDate: DateTime(start.year, start.month + 1, 0)));
    _data = Future.wait<Object>([
      widget.api.fetchDashboard(
          startDate: DateTime(now.year, now.month), endDate: now),
      widget.api.fetchVehicles(),
      widget.api.fetchDrivers(),
      widget.api.fetchMaintenance(),
      widget.api.fetchPayments(),
      widget.api.fetchReminders(),
      widget.api.fetchExpenses(),
      ...monthlyRequests,
    ]).then((r) => _DashData(
        r[0] as Map<String, dynamic>,
        r[1] as List<Vehicle>,
        r[2] as List<Driver>,
        r[3] as List<MaintenanceRecord>,
        r[4] as List<PaymentObligation>,
        r[5] as List<FleetReminder>,
        r[6] as List<FleetExpense>,
        r.skip(7).cast<List<Map<String, dynamic>>>().toList()));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_DashData>(
      future: _data,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting)
          return const Center(child: CircularProgressIndicator());
        if (snap.hasError)
          return _ErrorPanel(
              message: 'Dashboard unavailable: ${snap.error}',
              onRetry: () => setState(_load));
        final data = snap.data!;
        final now = DateTime.now();
        final weekStart = DateTime(now.year, now.month, now.day)
            .subtract(Duration(days: now.weekday - 1));
        final weekEnd = weekStart.add(const Duration(days: 6));
        final obligations = data.payments
            .where((p) =>
                !p.isExcludedFromProjection &&
                !p.dueDate.isBefore(weekStart) &&
                !p.dueDate.isAfter(weekEnd))
            .toList();
        final expected =
            obligations.fold<double>(0, (s, p) => s + p.expectedAmount);
        final collected =
            obligations.fold<double>(0, (s, p) => s + p.amountReceived);
        final paid = obligations
            .where((p) => p.amountReceived >= p.expectedAmount)
            .length;
        final activeVehicles =
            data.vehicles.where((v) => v.status == VehicleStatus.active).length;
        final duty =
            data.drivers.where((d) => d.dutyStatus == 'on_duty').length;
        final booked =
            data.services.where((s) => s.status == 'scheduled').length;
        return RefreshIndicator(
            onRefresh: () async => setState(_load),
            child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 38),
                children: [
                  Text('Welcome back, ${widget.firstName}',
                      style: Theme.of(context)
                          .textTheme
                          .headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 3),
                  Text(
                      '${_longDate(now)} · $activeVehicles of ${data.vehicles.length} vehicles active',
                      style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 18),
                  _ProfitHero(
                      profit: _amount(data.summary['net_operating_balance']),
                      income: _amount(data.summary['collected_income']),
                      costs: _amount(data.summary['total_expenses']),
                      monthly: data.monthly),
                  const SizedBox(height: 14),
                  Row(children: [
                    Expanded(
                        child: _StatTile(
                            value: '$activeVehicles/${data.vehicles.length}',
                            label: 'Vehicles active',
                            icon: Icons.local_shipping_outlined)),
                    const SizedBox(width: 8),
                    Expanded(
                        child: _StatTile(
                            value: '$duty',
                            label: 'Drivers on duty',
                            icon: Icons.people_outline)),
                    const SizedBox(width: 8),
                    Expanded(
                        child: _StatTile(
                            value: '$booked',
                            label: 'Services booked',
                            icon: Icons.build_outlined))
                  ]),
                  const SizedBox(height: 14),
                  _Panel(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        const _SectionLabel('RENT · THIS WEEK'),
                        const SizedBox(height: 10),
                        Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text('${_money(collected)} / ',
                                  style: _mono(context, 24, bold: true)),
                              Text(_money(expected),
                                  style: _mono(context, 15,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant)),
                              const Spacer(),
                              _StatusPill('$paid/${obligations.length} PAID',
                                  tone: paid == obligations.length
                                      ? 'green'
                                      : 'amber')
                            ]),
                        const SizedBox(height: 10),
                        LinearProgressIndicator(
                            value: expected == 0
                                ? 0
                                : (collected / expected).clamp(0, 1).toDouble(),
                            minHeight: 6,
                            color: _lime),
                        const SizedBox(height: 10),
                        Wrap(spacing: 6, runSpacing: 6, children: [
                          for (final item in obligations)
                            ActionChip(
                                label: Text(item.vehicleRegistration ??
                                    item.driverName),
                                onPressed: item.outstandingAmount <= 0
                                    ? null
                                    : () => _recordRent(
                                        item, () => setState(_load)),
                                backgroundColor: item.outstandingAmount <= 0
                                    ? Colors.green.withValues(alpha: .1)
                                    : Theme.of(context)
                                        .colorScheme
                                        .errorContainer)
                        ]),
                        const SizedBox(height: 5),
                        Text(
                            'Tap an outstanding vehicle to record rent received.',
                            style: Theme.of(context).textTheme.bodySmall)
                      ])),
                  const SizedBox(height: 18),
                  Row(children: [
                    const Expanded(child: _SectionLabel('FLEET STATUS')),
                    TextButton(
                        onPressed: () => widget.onOpen('/vehicles'),
                        child: const Text('ALL VEHICLES'))
                  ]),
                  for (final vehicle in data.vehicles.take(3))
                    _VehicleListCard(
                        vehicle: vehicle,
                        driver: data.drivers
                            .where((d) => d.vehicleId == vehicle.id)
                            .firstOrNull,
                        onTap: () => widget.onOpen('/vehicles/${vehicle.id}')),
                  if (data.reminders
                      .where((r) =>
                          r.status != 'completed' && r.status != 'dismissed')
                      .isNotEmpty) ...[
                    const SizedBox(height: 16),
                    const _SectionLabel('ALERTS'),
                    const SizedBox(height: 6),
                    for (final reminder in data.reminders
                        .where((r) =>
                            r.status != 'completed' && r.status != 'dismissed')
                        .take(2))
                      Card(
                          child: ListTile(
                        dense: true,
                        leading: Icon(Icons.warning_amber_rounded,
                            color: reminder.priority == 'critical'
                                ? Theme.of(context).colorScheme.error
                                : _lime),
                        title: Text(reminder.title,
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                            '${reminder.vehicleRegistration ?? reminder.driverName ?? 'Fleet'} · ${reminder.dueDate == null ? 'Due date not set' : _shortDate(reminder.dueDate!)}'),
                        trailing: const Icon(Icons.chevron_right, size: 18),
                        onTap: () => widget.onOpen(reminder.driverId != null
                            ? '/drivers/${reminder.driverId}'
                            : reminder.vehicleId != null
                                ? '/vehicles/${reminder.vehicleId}'
                                : '/alerts'),
                      )),
                  ],
                  const SizedBox(height: 16),
                  Row(children: [
                    const Expanded(child: _SectionLabel('ACTIVITY')),
                    Text('RECENT',
                        style: _mono(context, 9,
                            color:
                                Theme.of(context).colorScheme.onSurfaceVariant))
                  ]),
                  for (final expense in data.expenses.take(4))
                    ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading:
                            const Icon(Icons.circle, size: 8, color: _lime),
                        title: Text(
                            '${expense.category} logged for ${expense.vehicleRegistration}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                            '${expense.driverName ?? 'Fleet'} · ${_shortDate(expense.expenseDate)}'),
                        trailing: Text('−${_money(expense.amount)}',
                            style: _mono(context, 10))),
                ]));
      });
  Future<void> _recordRent(PaymentObligation item, VoidCallback reload) async {
    try {
      await widget.api.recordPayment(
          obligationId: item.id,
          amountReceived: item.outstandingAmount,
          paymentDate: DateTime.now(),
          method: 'other',
          note: 'Weekly rent received');
      reload();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Could not record rent: $e')));
    }
  }
}

class _DashData {
  const _DashData(this.summary, this.vehicles, this.drivers, this.services,
      this.payments, this.reminders, this.expenses, this.monthly);
  final Map<String, dynamic> summary;
  final List<Vehicle> vehicles;
  final List<Driver> drivers;
  final List<MaintenanceRecord> services;
  final List<PaymentObligation> payments;
  final List<FleetReminder> reminders;
  final List<FleetExpense> expenses;
  final List<List<Map<String, dynamic>>> monthly;
}

class _FleetListPage extends StatefulWidget {
  const _FleetListPage(
      {required this.api, required this.onOpen, required this.showDrivers});
  final FleetApi api;
  final ValueChanged<String> onOpen;
  final bool showDrivers;
  @override
  State<_FleetListPage> createState() => _FleetListPageState();
}

class _FleetListPageState extends State<_FleetListPage> {
  final _search = TextEditingController();
  String _filter = 'all';
  late Future<Object> _items;
  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _reload() {
    _items = widget.showDrivers
        ? widget.api.fetchDrivers(search: _search.text)
        : Future.wait<Object>([
            widget.api.fetchVehicles(search: _search.text, status: _filter),
            widget.api.fetchDrivers(),
          ]).then((rows) => _FleetVehicleRecords(
            rows[0] as List<Vehicle>, rows[1] as List<Driver>));
  }

  Future<void> _add() async {
    if (widget.showDrivers) {
      final vehicles = await widget.api.fetchVehicles(availableOnly: true);
      if (!mounted) return;
      if (vehicles.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Add an available vehicle first.')));
        return;
      }
      final draft = await showModalBottomSheet<Object>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          builder: (_) => DriverFormSheet(vehicles: vehicles));
      if (draft is DriverDraft) await widget.api.createDriver(draft);
    } else {
      final draft = await showModalBottomSheet<VehicleDraft>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          builder: (_) => const VehicleFormSheet());
      if (draft != null) await widget.api.createVehicle(draft);
    }
    if (mounted) setState(_reload);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Object>(
      future: _items,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting)
          return const Center(child: CircularProgressIndicator());
        if (snap.hasError)
          return _ErrorPanel(
              message: 'Could not load records: ${snap.error}',
              onRetry: () => setState(_reload));
        final drivers =
            snap.data is List<Driver> ? snap.data! as List<Driver> : null;
        final vehicleRecords = snap.data is _FleetVehicleRecords
            ? snap.data! as _FleetVehicleRecords
            : null;
        final vehicles = vehicleRecords?.vehicles;
        return Column(
          children: [
            Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Column(children: [
                  Row(children: [
                    Expanded(
                        child: Text(widget.showDrivers ? 'Drivers' : 'Vehicles',
                            style: Theme.of(context).textTheme.titleLarge)),
                    FilledButton.icon(
                        onPressed: _add,
                        icon: const Icon(Icons.add),
                        label: Text(
                            widget.showDrivers ? 'Add driver' : 'Add vehicle'))
                  ]),
                  const SizedBox(height: 10),
                  SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(value: false, label: Text('Vehicles')),
                        ButtonSegment(value: true, label: Text('Drivers'))
                      ],
                      selected: {
                        widget.showDrivers
                      },
                      onSelectionChanged: (s) => Navigator.of(context)
                          .pushReplacementNamed(
                              s.first ? '/drivers' : '/vehicles')),
                  const SizedBox(height: 10),
                  TextField(
                      controller: _search,
                      onChanged: (_) => setState(_reload),
                      decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search),
                          hintText: 'Search plate, VIN or name',
                          isDense: true,
                          border: OutlineInputBorder())),
                  if (!widget.showDrivers) ...[
                    const SizedBox(height: 8),
                    SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(children: [
                          for (final item in const [
                            ('all', 'All'),
                            ('active', 'Active'),
                            ('maintenance', 'In service'),
                            ('inactive', 'Idle')
                          ])
                            Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ChoiceChip(
                                    label: Text(item.$2),
                                    selected: _filter == item.$1,
                                    onSelected: (_) => setState(() {
                                          _filter = item.$1;
                                          _reload();
                                        })))
                        ]))
                  ],
                ])),
            Expanded(
                child: (vehicles ?? const <Vehicle>[]).isNotEmpty
                    ? ListView(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                        children: [
                            for (final vehicle in vehicles!)
                              _VehicleListCard(
                                  vehicle: vehicle,
                                  driver: vehicleRecords!.drivers
                                      .where((driver) =>
                                          driver.vehicleId == vehicle.id)
                                      .firstOrNull,
                                  onTap: () =>
                                      widget.onOpen('/vehicles/${vehicle.id}'))
                          ])
                    : drivers != null && drivers.isNotEmpty
                        ? ListView(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                            children: [
                                for (final driver in drivers)
                                  _DriverListCard(
                                      driver: driver,
                                      onTap: () => widget
                                          .onOpen('/drivers/${driver.id}'))
                              ])
                        : Center(
                            child: Text(widget.showDrivers
                                ? 'No drivers yet. Add a driver to get started.'
                                : 'No vehicles match. Try another search.'))),
            Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                    widget.showDrivers
                        ? 'Tap a driver for licence and rental terms.'
                        : 'Fleet records · tap a vehicle for details.',
                    style: Theme.of(context).textTheme.bodySmall)),
          ],
        );
      });
}

class _FleetVehicleRecords {
  const _FleetVehicleRecords(this.vehicles, this.drivers);
  final List<Vehicle> vehicles;
  final List<Driver> drivers;
}

class _VehicleDetailPage extends StatefulWidget {
  const _VehicleDetailPage(
      {required this.api, required this.id, required this.onOpen});
  final FleetApi api;
  final int id;
  final ValueChanged<String> onOpen;
  @override
  State<_VehicleDetailPage> createState() => _VehicleDetailPageState();
}

class _VehicleDetailPageState extends State<_VehicleDetailPage> {
  late Future<_VehicleData> _data;
  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _data = Future.wait<Object>([
      widget.api.fetchVehicles(includeInactive: true),
      widget.api.fetchDrivers(),
      widget.api.fetchMaintenance(),
      widget.api.fetchExpenses()
    ]).then((r) {
      final vehicles = r[0] as List<Vehicle>;
      final vehicle = vehicles.firstWhere((v) => v.id == widget.id);
      return _VehicleData(
          vehicle,
          (r[1] as List<Driver>)
              .where((d) => d.vehicleId == widget.id)
              .firstOrNull,
          (r[2] as List<MaintenanceRecord>)
              .where((m) => m.vehicleId == widget.id)
              .toList(),
          (r[3] as List<FleetExpense>)
              .where((e) => e.vehicleId == widget.id)
              .toList());
    });
  }

  Future<void> _editVehicle(Vehicle vehicle) async {
    final draft = await showModalBottomSheet<VehicleDraft>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => VehicleFormSheet(vehicle: vehicle),
    );
    if (draft == null) return;
    await widget.api.updateVehicle(vehicle.id, draft);
    if (mounted) setState(_load);
  }

  Future<void> _removeVehicle(Vehicle vehicle) async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove vehicle?'),
        content: const Text(
            'Its rent, cost and service history will stay in the records.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Remove')),
        ],
      ),
    );
    if (approved != true) return;
    try {
      await widget.api.deleteVehicle(vehicle.id);
      if (mounted) Navigator.of(context).pushReplacementNamed('/vehicles');
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not remove vehicle: $error')));
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_VehicleData>(
      future: _data,
      builder: (context, s) {
        if (s.connectionState == ConnectionState.waiting)
          return const Center(child: CircularProgressIndicator());
        if (s.hasError)
          return _ErrorPanel(
              message: 'Could not load vehicle: ${s.error}',
              onRetry: () => setState(_load));
        final d = s.data!;
        final v = d.vehicle;
        final upcomingServices = d.services
            .where((item) =>
                item.status == 'scheduled' && item.nextServiceDate != null)
            .toList()
          ..sort((a, b) => a.nextServiceDate!.compareTo(b.nextServiceDate!));
        return ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 36),
            children: [
              TextButton.icon(
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.chevron_left),
                  label: const Text('FLEET'),
                  style: TextButton.styleFrom(alignment: Alignment.centerLeft)),
              Row(children: [
                Expanded(
                    child: Text(v.registration,
                        style: Theme.of(context)
                            .textTheme
                            .headlineSmall
                            ?.copyWith(fontWeight: FontWeight.w700))),
                IconButton(
                    tooltip: 'Edit vehicle',
                    onPressed: () => _editVehicle(v),
                    icon: const Icon(Icons.edit_outlined)),
              ]),
              Text('${v.make} ${v.model} · ${v.year}'),
              const SizedBox(height: 14),
              _VehicleHero(vehicle: v),
              const SizedBox(height: 12),
              _Panel(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    const _SectionLabel('RENTAL AGREEMENT'),
                    Text(
                        '${_money(v.weeklyRentAmount ?? d.driver?.paymentAmount ?? 0)} / week',
                        style: _mono(context, 22, bold: true)),
                    Text(d.driver == null
                        ? 'No driver assigned.'
                        : '${d.driver!.name} · agreement starts ${d.driver!.firstDueDate.day}/${d.driver!.firstDueDate.month}/${d.driver!.firstDueDate.year}'),
                    const SizedBox(height: 8),
                    FilledButton(
                        onPressed: () => widget.onOpen('/finance'),
                        child: const Text('Record rent')),
                    OutlinedButton.icon(
                        onPressed: () =>
                            widget.onOpen('/finance?vehicle_id=${v.id}'),
                        icon: const Icon(Icons.receipt_long_outlined),
                        label: const Text('Monthly statement'))
                  ])),
              const SizedBox(height: 12),
              _Panel(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    const _SectionLabel('ASSIGNED DRIVER'),
                    if (d.driver == null)
                      const Text(
                          'No driver assigned — this vehicle is not earning rent.')
                    else
                      _DriverListCard(
                          driver: d.driver!,
                          onTap: () =>
                              widget.onOpen('/drivers/${d.driver!.id}'))
                  ])),
              const SizedBox(height: 12),
              _Panel(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    const _SectionLabel('IDENTITY'),
                    _InfoLine('VIN', v.vin ?? 'Not set'),
                    _InfoLine('Chassis', v.chassisNumber ?? 'Not set'),
                    _InfoLine('Colour', v.colour ?? 'Not set'),
                    _InfoLine(
                        'Date of collection',
                        v.purchaseDate == null
                            ? 'Not set'
                            : _shortDate(v.purchaseDate!)),
                    _InfoLine(
                        'Mileage',
                        v.odometerKm == null
                            ? 'Not set'
                            : '${v.odometerKm} km'),
                    _InfoLine('Fuel', v.fuelType ?? v.vehicleType ?? 'Not set'),
                    _InfoLine(
                        'Next service',
                        upcomingServices.isEmpty
                            ? 'Not set'
                            : _shortDate(
                                upcomingServices.first.nextServiceDate!)),
                    _InfoLine(
                        'Insurance due',
                        v.insuranceExpiry == null
                            ? 'Not set'
                            : _shortDate(v.insuranceExpiry!))
                  ])),
              const SizedBox(height: 12),
              _Panel(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    const _SectionLabel('VEHICLE CHECKLIST'),
                    Text(
                        '${v.checklist.values.where((checked) => checked).length} of ${v.checklist.length} items checked'),
                    for (final item in v.checklist.entries)
                      ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                              item.value
                                  ? Icons.check_circle_outline
                                  : Icons.radio_button_unchecked,
                              color: item.value ? _lime : null),
                          title: Text(item.key))
                  ])),
              const SizedBox(height: 12),
              const _SectionLabel('RECENT COSTS'),
              for (final expense in d.expenses.take(4))
                ListTile(
                    dense: true,
                    title: Text(expense.category),
                    subtitle: Text(
                        '${_shortDate(expense.expenseDate)} · ${expense.note ?? expense.description}'),
                    trailing: Text('−${_money(expense.amount)}')),
              const SizedBox(height: 12),
              const _SectionLabel('SERVICE'),
              for (final service in d.services)
                ListTile(
                    title: Text(service.description),
                    subtitle: Text(
                        '${service.status} · ${service.nextServiceDate == null ? 'Date not set' : _shortDate(service.nextServiceDate!)}'),
                    trailing: service.status == 'scheduled'
                        ? Text(_money(service.estimatedCost ?? 0))
                        : null),
              OutlinedButton.icon(
                  onPressed: () => widget.onOpen('/maintenance'),
                  icon: const Icon(Icons.build_outlined),
                  label: const Text('Manage service')),
              const SizedBox(height: 18),
              OutlinedButton.icon(
                  onPressed: () => _removeVehicle(v),
                  style: OutlinedButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.error),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Remove vehicle'))
            ]);
      });
}

class _VehicleData {
  const _VehicleData(this.vehicle, this.driver, this.services, this.expenses);
  final Vehicle vehicle;
  final Driver? driver;
  final List<MaintenanceRecord> services;
  final List<FleetExpense> expenses;
}

class _DriverDetailPage extends StatefulWidget {
  const _DriverDetailPage(
      {required this.api, required this.id, required this.onOpen});
  final FleetApi api;
  final int id;
  final ValueChanged<String> onOpen;
  @override
  State<_DriverDetailPage> createState() => _DriverDetailPageState();
}

class _DriverDetailPageState extends State<_DriverDetailPage> {
  late Future<Driver> _driver;
  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _driver = widget.api
        .fetchDrivers()
        .then((list) => list.firstWhere((d) => d.id == widget.id));
  }

  Future<void> _editDriver(Driver driver) async {
    final all = await widget.api.fetchVehicles(includeInactive: true);
    final available = await widget.api.fetchVehicles(availableOnly: true);
    final vehicles = [
      ...available,
      ...all.where((vehicle) =>
          vehicle.id == driver.vehicleId &&
          !available.any((free) => free.id == vehicle.id)),
    ];
    if (!mounted) return;
    final draft = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => DriverFormSheet(vehicles: vehicles, driver: driver),
    );
    if (draft is DriverEditDraft) {
      await widget.api.editDriver(driver.id, draft);
      if (mounted) setState(_load);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Driver>(
      future: _driver,
      builder: (context, s) {
        if (s.connectionState == ConnectionState.waiting)
          return const Center(child: CircularProgressIndicator());
        if (s.hasError)
          return _ErrorPanel(
              message: 'Could not load driver: ${s.error}',
              onRetry: () => setState(_load));
        final d = s.data!;
        return ListView(padding: const EdgeInsets.all(20), children: [
          TextButton.icon(
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const Icon(Icons.chevron_left),
              label: const Text('DRIVERS'),
              style: TextButton.styleFrom(alignment: Alignment.centerLeft)),
          Row(children: [
            _DriverAvatar(driver: d, size: 64),
            const SizedBox(width: 12),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text(d.name,
                      style: Theme.of(context).textTheme.headlineSmall),
                  _StatusPill(_dutyLabel(d.dutyStatus),
                      tone: d.dutyStatus == 'on_duty' ? 'green' : 'amber'),
                  Text(d.phone ?? 'No phone')
                ])),
            IconButton(
                tooltip: 'Edit driver',
                onPressed: () => _editDriver(d),
                icon: const Icon(Icons.edit_outlined)),
          ]),
          const SizedBox(height: 14),
          _Panel(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                const _SectionLabel('ASSIGNED VEHICLE'),
                if (d.vehicleId == null)
                  const Text('No vehicle currently assigned.')
                else
                  ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(d.vehicleRegistration ?? 'Vehicle'),
                      subtitle: Text(
                          'Pays ${_money(d.paymentAmount)}/${d.paymentFrequency == PaymentFrequency.weekly ? 'week' : 'month'}'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => widget.onOpen('/vehicles/${d.vehicleId}'))
              ])),
          const SizedBox(height: 12),
          _Panel(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                const _SectionLabel('DRIVER INFORMATION'),
                _InfoLine('National ID', d.identificationNumber ?? 'Not set'),
                _InfoLine(
                    'Expires',
                    d.licenseExpiry == null
                        ? 'Not set'
                        : _longDate(d.licenseExpiry!)),
                _InfoLine('Qualifications', d.qualifications ?? 'Not set'),
                if (d.licenseExpiry != null &&
                    d.licenseExpiry!.difference(DateTime.now()).inDays <= 35)
                  Text('Renewal is due soon.',
                      style:
                          TextStyle(color: Theme.of(context).colorScheme.error))
              ])),
          const SizedBox(height: 12),
          _Panel(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                const _SectionLabel('NEXT OF KIN'),
                _InfoLine('Name', d.nextOfKinName ?? 'Not set'),
                _InfoLine('Contact number', d.nextOfKinPhone ?? 'Not set'),
                _InfoLine('ID number', d.nextOfKinIdNumber ?? 'Not set')
              ])),
          if (d.idDocumentData != null || d.licenseDocumentData != null) ...[
            const SizedBox(height: 12),
            _Panel(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  const _SectionLabel('DRIVER DOCUMENTS'),
                  if (d.idDocumentData != null) ...[
                    const SizedBox(height: 8),
                    const Text('National ID'),
                    Image.memory(
                        base64Decode(d.idDocumentData!.split(',').last),
                        height: 180,
                        width: double.infinity,
                        fit: BoxFit.contain)
                  ],
                  if (d.licenseDocumentData != null) ...[
                    const SizedBox(height: 8),
                    const Text('Driver licence'),
                    Image.memory(
                        base64Decode(d.licenseDocumentData!.split(',').last),
                        height: 180,
                        width: double.infinity,
                        fit: BoxFit.contain)
                  ]
                ]))
          ],
          const SizedBox(height: 12),
          _Panel(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                const _SectionLabel('RENTAL TERMS'),
                Text(
                    'Weekly rental ${_money(d.paymentAmount)}. Vehicle and agreement information is retained with the live fleet records.')
              ]))
        ]);
      });
}

class _FinanceRoute extends StatefulWidget {
  const _FinanceRoute({required this.api, this.vehicleId});
  final FleetApi api;
  final int? vehicleId;
  @override
  State<_FinanceRoute> createState() => _FinanceRouteState();
}

class _FinanceRouteState extends State<_FinanceRoute> {
  String _period = 'This month';
  late DateTime _start;
  late DateTime _end;
  late Future<_FinanceData> _data;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _start = DateTime(now.year, now.month);
    _end = now;
    _load();
  }

  void _load() {
    final now = DateTime.now();
    final monthStarts =
        List.generate(4, (index) => DateTime(now.year, now.month - 3 + index));
    final monthRequests = monthStarts.map((start) => widget.api
        .fetchVehiclePerformance(
            startDate: start,
            endDate: DateTime(start.year, start.month + 1, 0)));
    _data = Future.wait<Object>([
      widget.api.fetchExpenses(
          vehicleId: widget.vehicleId, startDate: _start, endDate: _end),
      widget.api.fetchPayments(),
      widget.api.fetchVehiclePerformance(startDate: _start, endDate: _end),
      widget.api.fetchVehicles(includeInactive: widget.vehicleId != null),
      ...monthRequests,
    ]).then((rows) => _FinanceData(
        rows[0] as List<FleetExpense>,
        rows[1] as List<PaymentObligation>,
        rows[2] as List<Map<String, dynamic>>,
        rows[3] as List<Vehicle>,
        rows.skip(4).cast<List<Map<String, dynamic>>>().toList()));
  }

  void _choose(String period) {
    final now = DateTime.now();
    setState(() {
      _period = period;
      switch (period) {
        case 'Last month':
          _start = DateTime(now.year, now.month - 1);
          _end = DateTime(now.year, now.month, 0);
        case 'This quarter':
          final first = ((now.month - 1) ~/ 3) * 3 + 1;
          _start = DateTime(now.year, first);
          _end = DateTime(now.year, first + 3, 0);
        case 'This year':
          _start = DateTime(now.year);
          _end = DateTime(now.year, 12, 31);
        default:
          _start = DateTime(now.year, now.month);
          _end = now;
      }
      _load();
    });
  }

  Future<void> _logExpense(List<Vehicle> vehicles) async {
    final draft = await showModalBottomSheet<ExpenseDraft>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _FinanceExpenseSheet(vehicles: vehicles),
    );
    if (draft == null) return;
    try {
      await widget.api.createExpense(draft);
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not save expense: $error')));
    }
    if (mounted) setState(_load);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_FinanceData>(
      future: _data,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting)
          return const Center(child: CircularProgressIndicator());
        if (snap.hasError)
          return _ErrorPanel(
              message: 'Could not load finance: ${snap.error}',
              onRetry: () => setState(_load));
        final d = snap.data!;
        final payments = widget.vehicleId == null
            ? d.payments
            : d.payments
                .where((payment) => payment.vehicleId == widget.vehicleId)
                .toList();
        final collectablePayments = payments
            .where((payment) =>
                !payment.isExcludedFromProjection &&
                payment.outstandingAmount > 0)
            .toList();
        final selectedVehicle = widget.vehicleId == null
            ? null
            : d.vehicles
                .where((vehicle) => vehicle.id == widget.vehicleId)
                .firstOrNull;
        final performance = widget.vehicleId == null
            ? d.performance
            : d.performance
                .where((row) => row['vehicle_id'] == widget.vehicleId)
                .toList();
        final monthlyRows = widget.vehicleId == null
            ? d.monthly
            : d.monthly
                .map((month) => month
                    .where((row) => row['vehicle_id'] == widget.vehicleId)
                    .toList())
                .toList();
        final income = payments.fold<double>(
            0,
            (sum, p) =>
                sum +
                p.payments
                    .where((payment) =>
                        !payment.paymentDate.isBefore(_start) &&
                        !payment.paymentDate.isAfter(_end))
                    .fold<double>(
                        0,
                        (subtotal, payment) =>
                            subtotal + payment.amountReceived));
        final costs =
            d.expenses.fold<double>(0, (sum, expense) => sum + expense.amount);
        final net = income - costs;
        final categoryTotals = <String, double>{};
        for (final expense in d.expenses) {
          categoryTotals.update(
              expense.category, (value) => value + expense.amount,
              ifAbsent: () => expense.amount);
        }
        final categories = categoryTotals.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));
        final maxCategory = categories.isEmpty ? 1.0 : categories.first.value;
        final entries =
            <({DateTime date, String label, double amount, bool income})>[];
        for (final obligation in payments) {
          for (final payment in obligation.payments) {
            if (!payment.paymentDate.isBefore(_start) &&
                !payment.paymentDate.isAfter(_end)) {
              entries.add((
                date: payment.paymentDate,
                label:
                    '${obligation.vehicleRegistration ?? obligation.driverName} · Weekly rent',
                amount: payment.amountReceived,
                income: true
              ));
            }
          }
        }
        for (final expense in d.expenses) {
          entries.add((
            date: expense.expenseDate,
            label:
                '${expense.category} · ${expense.note ?? expense.description}',
            amount: expense.amount,
            income: false
          ));
        }
        entries.sort((a, b) => b.date.compareTo(a.date));
        return ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 36),
            children: [
              Row(children: [
                Expanded(
                    child: Text(
                        widget.vehicleId == null
                            ? 'Finance'
                            : 'Monthly statement${selectedVehicle == null ? '' : ' · ${selectedVehicle.registration}'}',
                        style: Theme.of(context).textTheme.headlineSmall)),
                IconButton.filled(
                    onPressed: () => _logExpense(d.vehicles),
                    icon: const Icon(Icons.add),
                    tooltip: 'Log expense')
              ]),
              const Text('Rent collected against what the fleet costs you'),
              const SizedBox(height: 14),
              const _SectionLabel('PAYMENTS TO RECORD'),
              const SizedBox(height: 6),
              if (collectablePayments.isEmpty)
                const _Panel(child: Text('No outstanding payments to record.')),
              for (final obligation in collectablePayments)
                Card(
                    child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(obligation.driverName,
                                  style:
                                      Theme.of(context).textTheme.titleSmall),
                              const SizedBox(height: 3),
                              Text(
                                  '${obligation.vehicleRegistration ?? 'No vehicle'} · due ${_shortDate(obligation.dueDate)}'),
                              const SizedBox(height: 3),
                              Text(
                                  '${_money(obligation.outstandingAmount)} outstanding'),
                              const SizedBox(height: 8),
                              FilledButton.icon(
                                  onPressed: () async {
                                    final saved = await showRecordPaymentSheet(
                                        context, widget.api, obligation);
                                    if (saved && mounted) setState(_load);
                                  },
                                  icon: const Icon(Icons.check),
                                  label: const Text('Record payment'))
                            ]))),
              const SizedBox(height: 14),
              SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    for (final period in const [
                      'This month',
                      'Last month',
                      'This quarter',
                      'This year'
                    ])
                      Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                              label: Text(period),
                              selected: period == _period,
                              onSelected: (_) => _choose(period)))
                  ])),
              const SizedBox(height: 12),
              _Panel(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    _SectionLabel('NET PROFIT · ${_period.toUpperCase()}'),
                    Text(_money(net), style: _mono(context, 30, bold: true)),
                    const SizedBox(height: 8),
                    Row(children: [
                      Expanded(
                          child: _FinanceMetric('Rent in', _money(income))),
                      Expanded(child: _FinanceMetric('Costs', _money(costs))),
                      Expanded(
                          child: _FinanceMetric('Margin',
                              '${income == 0 ? 0 : (net / income * 100).round()}%'))
                    ])
                  ])),
              const SizedBox(height: 16),
              Text(widget.vehicleId == null
                  ? 'MONTHLY FLOW'
                  : 'MONTHLY STATEMENT'),
              const SizedBox(height: 8),
              _MonthlyFlowChart(rows: monthlyRows),
              const SizedBox(height: 16),
              const _SectionLabel('WHERE THE MONEY GOES'),
              const SizedBox(height: 6),
              if (categories.isEmpty)
                const _Panel(child: Text('No expenses in this period.')),
              for (final item in categories)
                Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(children: [
                      Row(children: [
                        Expanded(child: Text(item.key)),
                        Text(
                            '${_money(item.value)} · ${costs == 0 ? 0 : (item.value / costs * 100).round()}%',
                            style: _mono(context, 11))
                      ]),
                      const SizedBox(height: 5),
                      LinearProgressIndicator(
                          value:
                              (item.value / maxCategory).clamp(0, 1).toDouble(),
                          color: _lime,
                          minHeight: 5)
                    ])),
              const SizedBox(height: 14),
              const _SectionLabel('PROFIT PER VEHICLE'),
              const SizedBox(height: 6),
              for (final row in (performance.toList()
                ..sort((a, b) => _amount(b['net_operating_balance'])
                    .compareTo(_amount(a['net_operating_balance'])))))
                Card(
                    child: ListTile(
                        onTap: () {
                          final id = row['vehicle_id'];
                          if (id is int)
                            Navigator.of(context).pushNamed('/vehicles/$id');
                        },
                        title: Text('${row['registration'] ?? 'Vehicle'}',
                            style: _mono(context, 12, bold: true)),
                        subtitle: Text(
                            'Rent collected ${_money(_amount(row['collected_income']))}'),
                        trailing: Text(
                            '${_money(_amount(row['net_operating_balance']))} net',
                            style: _mono(context, 11, bold: true)))),
              const SizedBox(height: 14),
              const _SectionLabel('RECENT ENTRIES'),
              const SizedBox(height: 6),
              if (entries.isEmpty)
                const _Panel(child: Text('No entries in this period.')),
              for (final entry in entries.take(8))
                ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(entry.label,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle:
                        Text('${_shortDate(entry.date)} · ${entry.date.year}'),
                    trailing: Text(
                        '${entry.income ? '+' : '−'}${_money(entry.amount)}',
                        style: _mono(context, 12,
                            color: entry.income ? Colors.green : null)))
            ]);
      });
}

class _FinanceData {
  const _FinanceData(this.expenses, this.payments, this.performance,
      this.vehicles, this.monthly);
  final List<FleetExpense> expenses;
  final List<PaymentObligation> payments;
  final List<Map<String, dynamic>> performance;
  final List<Vehicle> vehicles;
  final List<List<Map<String, dynamic>>> monthly;
}

class _MonthlyFlowChart extends StatelessWidget {
  const _MonthlyFlowChart({required this.rows});
  final List<List<Map<String, dynamic>>> rows;

  @override
  Widget build(BuildContext context) {
    final values = rows
        .map((items) => (
              income: items.fold<double>(
                  0, (sum, row) => sum + _amount(row['collected_income'])),
              costs: items.fold<double>(
                  0, (sum, row) => sum + _amount(row['owner_expenses'])),
            ))
        .toList();
    final maximum = values.fold<double>(
        1,
        (value, row) =>
            math.max(value, math.max(row.income, row.costs)).toDouble());
    final now = DateTime.now();
    return _Panel(
        child: Column(children: [
      SizedBox(
          height: 116,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (var index = 0; index < values.length; index++)
              Expanded(
                  child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                    Expanded(
                        child: Align(
                            alignment: Alignment.bottomCenter,
                            child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Container(
                                      width: 14,
                                      height:
                                          (values[index].income / maximum * 82)
                                              .clamp(2, 82)
                                              .toDouble(),
                                      decoration: BoxDecoration(
                                          color: _lime,
                                          borderRadius:
                                              BorderRadius.circular(4))),
                                  const SizedBox(width: 4),
                                  Container(
                                      width: 14,
                                      height:
                                          (values[index].costs / maximum * 82)
                                              .clamp(2, 82)
                                              .toDouble(),
                                      decoration: BoxDecoration(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .outlineVariant,
                                          borderRadius:
                                              BorderRadius.circular(4))),
                                ]))),
                    const SizedBox(height: 6),
                    Text(
                        _monthName(
                                DateTime(now.year, now.month - 3 + index).month)
                            .substring(0, 3),
                        style: Theme.of(context).textTheme.bodySmall),
                  ]))
          ])),
      const SizedBox(height: 10),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Container(
            width: 8,
            height: 8,
            decoration:
                const BoxDecoration(color: _lime, shape: BoxShape.circle)),
        const SizedBox(width: 5),
        const Text('Rent in'),
        const SizedBox(width: 16),
        Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.outlineVariant,
                shape: BoxShape.circle)),
        const SizedBox(width: 5),
        const Text('Costs'),
      ])
    ]));
  }
}

class _FinanceMetric extends StatelessWidget {
  const _FinanceMetric(this.label, this.value);
  final String label, value;
  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        Text(value, style: _mono(context, 13, bold: true))
      ]);
}

class _FinanceExpenseSheet extends StatefulWidget {
  const _FinanceExpenseSheet({required this.vehicles});
  final List<Vehicle> vehicles;
  @override
  State<_FinanceExpenseSheet> createState() => _FinanceExpenseSheetState();
}

class _FinanceExpenseSheetState extends State<_FinanceExpenseSheet> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  int? _vehicleId;
  String _category = 'fuel';
  DateTime _date = DateTime.now();
  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  void _submit() {
    final amount = double.tryParse(_amount.text.trim());
    final vehicleId = _vehicleId ??
        (widget.vehicles.isEmpty ? null : widget.vehicles.first.id);
    if (amount == null || amount <= 0 || vehicleId == null) return;
    Navigator.pop(
        context,
        ExpenseDraft(
          description:
              _note.text.trim().isEmpty ? _category : _note.text.trim(),
          category: _category,
          amount: amount,
          expenseDate: _date,
          vehicleId: vehicleId,
          responsibleParty: 'owner',
          paymentStatus: 'paid',
          note: _note.text.trim().isEmpty ? null : _note.text.trim(),
        ));
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(
            20, 14, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
              Center(
                  child: Container(
                      width: 34,
                      height: 4,
                      decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.outlineVariant,
                          borderRadius: BorderRadius.circular(8)))),
              const SizedBox(height: 16),
              Text('Log expense',
                  style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                  value: _vehicleId,
                  decoration: const InputDecoration(labelText: 'Vehicle'),
                  items: [
                    for (final vehicle in widget.vehicles)
                      DropdownMenuItem(
                          value: vehicle.id, child: Text(vehicle.registration))
                  ],
                  onChanged: (value) => setState(() => _vehicleId = value)),
              DropdownButtonFormField<String>(
                  value: _category,
                  decoration: const InputDecoration(labelText: 'Category'),
                  items: [
                    'fuel',
                    'maintenance',
                    'tyres',
                    'insurance',
                    'licensing',
                    'misc'
                  ]
                      .map((item) =>
                          DropdownMenuItem(value: item, child: Text(item)))
                      .toList(),
                  onChanged: (value) {
                    if (value != null) setState(() => _category = value);
                  }),
              TextField(
                  controller: _amount,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Amount (USD)')),
              TextField(
                  controller: _note,
                  decoration: const InputDecoration(labelText: 'Note')),
              Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                      onPressed: () async {
                        final value = await showDatePicker(
                            context: context,
                            initialDate: _date,
                            firstDate: DateTime(2000),
                            lastDate: DateTime(2100));
                        if (value != null) setState(() => _date = value);
                      },
                      icon: const Icon(Icons.calendar_today_outlined),
                      label: Text(_longDate(_date)))),
              const SizedBox(height: 8),
              FilledButton(
                  onPressed: _submit,
                  style: FilledButton.styleFrom(
                      backgroundColor: _lime, foregroundColor: _ink),
                  child: const Text('Save expense')),
            ])),
      );
}

class _ReportsPage extends StatefulWidget {
  const _ReportsPage({required this.api});
  final FleetApi api;
  @override
  State<_ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<_ReportsPage> {
  late Future<List<Map<String, dynamic>>> _rows;
  DateTime _start = DateTime(DateTime.now().year, DateTime.now().month);
  DateTime _end = DateTime.now();
  String _period = 'This month';
  final Set<int> _selectedVehicles = {};
  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _rows =
        widget.api.fetchVehiclePerformance(startDate: _start, endDate: _end);
  }

  void _choosePeriod(String period) {
    final now = DateTime.now();
    setState(() {
      _period = period;
      switch (period) {
        case 'Last month':
          _start = DateTime(now.year, now.month - 1);
          _end = DateTime(now.year, now.month, 0);
        case 'This quarter':
          final firstMonth = ((now.month - 1) ~/ 3) * 3 + 1;
          _start = DateTime(now.year, firstMonth);
          _end = DateTime(now.year, firstMonth + 3, 0);
        case 'This year':
          _start = DateTime(now.year);
          _end = DateTime(now.year, 12, 31);
        default:
          _start = DateTime(now.year, now.month);
          _end = now;
      }
      _selectedVehicles.clear();
      _load();
    });
  }

  Future<void> _export(List<Map<String, dynamic>> rows) async {
    final selected = rows
        .where((row) =>
            _selectedVehicles.isEmpty ||
            _selectedVehicles.contains(row['vehicle_id']))
        .toList();
    final csvRows = <List<String>>[
      ['Vehicle', 'Rent in', 'Costs', 'Net'],
      for (final row in selected)
        [
          '${row['registration'] ?? ''}',
          _amount(row['collected_income']).toStringAsFixed(2),
          _amount(row['owner_expenses']).toStringAsFixed(2),
          _amount(row['net_operating_balance']).toStringAsFixed(2),
        ],
    ];
    final csv = csvRows.map((row) => row.map(_csvCell).join(',')).join('\r\n');
    try {
      await exportCsv(
          'mxm-report-${_period.toLowerCase().replaceAll(' ', '-')}.csv', csv);
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not export CSV: $error')));
    }
  }

  @override
  Widget build(BuildContext context) =>
      FutureBuilder<List<Map<String, dynamic>>>(
          future: _rows,
          builder: (context, s) {
            if (s.connectionState == ConnectionState.waiting)
              return const Center(child: CircularProgressIndicator());
            if (s.hasError)
              return _ErrorPanel(
                  message: 'Could not load report: ${s.error}',
                  onRetry: () => setState(_load));
            final rows = s.data ?? [];
            final selectedRows = rows
                .where((row) =>
                    _selectedVehicles.isEmpty ||
                    _selectedVehicles.contains(row['vehicle_id']))
                .toList();
            final income = selectedRows.fold<double>(
                0, (sum, row) => sum + _amount(row['collected_income']));
            final costs = selectedRows.fold<double>(
                0, (sum, row) => sum + _amount(row['owner_expenses']));
            return ListView(padding: const EdgeInsets.all(20), children: [
              Text('Reports', style: Theme.of(context).textTheme.headlineSmall),
              const Text('Filter by period and choose vehicles to include.'),
              const SizedBox(height: 16),
              const _SectionLabel('PERIOD'),
              SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    for (final period in const [
                      'This month',
                      'Last month',
                      'This quarter',
                      'This year'
                    ])
                      Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                              label: Text(period),
                              selected: _period == period,
                              onSelected: (_) => _choosePeriod(period))),
                  ])),
              const SizedBox(height: 12),
              const _SectionLabel('VEHICLES'),
              Wrap(spacing: 6, children: [
                ChoiceChip(
                    label: const Text('Whole fleet'),
                    selected: _selectedVehicles.isEmpty,
                    onSelected: (_) => setState(_selectedVehicles.clear)),
                for (final row in rows)
                  ChoiceChip(
                      label: Text(row['registration'] as String? ?? 'Vehicle'),
                      selected: _selectedVehicles.contains(row['vehicle_id']),
                      onSelected: (_) => setState(() {
                            final id = row['vehicle_id'];
                            if (id is int && !_selectedVehicles.add(id))
                              _selectedVehicles.remove(id);
                          })),
              ]),
              const SizedBox(height: 12),
              _Panel(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    _SectionLabel(
                        '${_period.toUpperCase()} · ${selectedRows.length} VEHICLES'),
                    const SizedBox(height: 8),
                    Text(_money(income - costs),
                        style: _mono(context, 28, bold: true)),
                    const Text('net operating balance for the selected period'),
                    const Divider(height: 20),
                    _InfoLine('Rent in', _money(income)),
                    _InfoLine('Costs', _money(costs)),
                  ])),
              const SizedBox(height: 12),
              SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                      onPressed: () => _export(rows),
                      icon: const Icon(Icons.download_outlined),
                      label: const Text('Export CSV'))),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                  onPressed: () =>
                      showFinancialReportDialog(context, widget.api),
                  icon: const Icon(Icons.picture_as_pdf_outlined),
                  label: const Text('Generate detailed PDF')),
              const SizedBox(height: 14),
              for (final row in selectedRows)
                _Panel(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text(row['registration'] as String? ?? 'Vehicle',
                          style: Theme.of(context).textTheme.titleMedium),
                      _InfoLine('Rent collected',
                          _money(_amount(row['collected_income']))),
                      _InfoLine(
                          'Costs', _money(_amount(row['owner_expenses']))),
                      _InfoLine(
                          'Net', _money(_amount(row['net_operating_balance'])))
                    ]))
            ]);
          });
}

class _SettingsPage extends StatelessWidget {
  const _SettingsPage(
      {required this.api,
      required this.user,
      required this.dark,
      required this.setDark,
      required this.onSignOut});
  final FleetApi api;
  final Map<String, dynamic> user;
  final bool dark;
  final ValueChanged<bool> setDark;
  final Future<void> Function() onSignOut;
  @override
  Widget build(BuildContext context) =>
      ListView(padding: const EdgeInsets.all(20), children: [
        Text('Settings', style: Theme.of(context).textTheme.headlineSmall),
        const Text('Account, appearance and how the app syncs'),
        const SizedBox(height: 14),
        _Panel(
            child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                    backgroundColor: _ink,
                    foregroundColor: _lime,
                    child: Text(
                        _initials(user['display_name'] as String? ?? 'MxM'))),
                title: Text(user['display_name'] as String? ?? 'MxM user'),
                subtitle: Text(user['email'] as String? ?? ''),
                trailing: _StatusPill(
                    (user['role'] as String? ?? 'user').toUpperCase(),
                    tone: 'green'))),
        if (user['role'] == 'admin') ...[
          const SizedBox(height: 10),
          _Panel(
              child: ListTile(
            leading: const Icon(Icons.group_add_outlined),
            title: const Text('Workspace team'),
            subtitle: const Text('Invite people to share this fleet'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).pushNamed('/team'),
          )),
        ],
        const SizedBox(height: 14),
        const _SectionLabel('APPEARANCE'),
        const SizedBox(height: 8),
        SegmentedButton<bool>(segments: const [
          ButtonSegment(
              value: false,
              icon: Icon(Icons.light_mode_outlined),
              label: Text('Light')),
          ButtonSegment(
              value: true,
              icon: Icon(Icons.dark_mode_outlined),
              label: Text('Dark'))
        ], selected: {
          dark
        }, onSelectionChanged: (s) => setDark(s.first)),
        const SizedBox(height: 14),
        const _SectionLabel('OFFLINE & SYNC'),
        AnimatedBuilder(
            animation: api,
            builder: (context, _) => _Panel(
                    child: Column(children: [
                  SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Work offline'),
                      subtitle: const Text('Queue changes until you sync'),
                      value: api.workOffline,
                      onChanged: api.setWorkOffline),
                  ListTile(
                      title: const Text('Queued changes'),
                      trailing: Text('${api.pendingCount}')),
                  SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonal(
                          onPressed: api.workOffline
                              ? null
                              : () => api.syncPending(retryConflicts: true),
                          child: const Text('Sync now')))
                ]))),
        const SizedBox(height: 14),
        const _SectionLabel('NOTIFICATIONS'),
        _ReminderToggle(api: api),
        const SizedBox(height: 16),
        OutlinedButton(onPressed: onSignOut, child: const Text('Sign out')),
        const SizedBox(height: 24),
        const Text('MXM MANAGEMENT · LIVE FLEET DATA',
            textAlign: TextAlign.center,
            style: TextStyle(
                fontFamily: 'JetBrains Mono', fontSize: 9, letterSpacing: 1))
      ]);
}

class _TeamPage extends StatefulWidget {
  const _TeamPage({required this.api});
  final FleetApi api;
  @override
  State<_TeamPage> createState() => _TeamPageState();
}

class _TeamPageState extends State<_TeamPage> {
  late Future<List<Map<String, dynamic>>> _users;
  @override
  void initState() {
    super.initState();
    _users = widget.api.fetchWorkspaceUsers();
  }

  void _refresh() => setState(() => _users = widget.api.fetchWorkspaceUsers());

  Future<void> _invite() async {
    final name = TextEditingController();
    final email = TextEditingController();
    String role = 'user';
    final form = GlobalKey<FormState>();
    final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => StatefulBuilder(
            builder: (context, update) => AlertDialog(
                  title: const Text('Invite a team member'),
                  content: Form(
                      key: form,
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        TextFormField(
                            controller: name,
                            decoration:
                                const InputDecoration(labelText: 'Name'),
                            validator: (v) => v == null || v.trim().isEmpty
                                ? 'Enter a name'
                                : null),
                        TextFormField(
                            controller: email,
                            keyboardType: TextInputType.emailAddress,
                            decoration:
                                const InputDecoration(labelText: 'Email'),
                            validator: (v) => v == null || !v.contains('@')
                                ? 'Enter a valid email'
                                : null),
                        DropdownButtonFormField<String>(
                            initialValue: role,
                            decoration: const InputDecoration(
                                labelText: 'Workspace role'),
                            items: const [
                              DropdownMenuItem(
                                  value: 'user', child: Text('User')),
                              DropdownMenuItem(
                                  value: 'admin', child: Text('Admin'))
                            ],
                            onChanged: (v) => update(() => role = v ?? 'user')),
                        const SizedBox(height: 10),
                        const Text(
                            'They will receive a verification code and set their password before signing in.'),
                      ])),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('Cancel')),
                    FilledButton(
                        onPressed: () {
                          if (form.currentState!.validate()) {
                            Navigator.pop(context, true);
                          }
                        },
                        child: const Text('Send invite'))
                  ],
                )));
    if (accepted == true) {
      try {
        await widget.api.inviteWorkspaceUser(
            name: name.text, email: email.text, role: role);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Verification invite sent.')));
          _refresh();
        }
      } catch (error) {
        if (mounted)
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('$error')));
      }
    }
    name.dispose();
    email.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Workspace team')),
        floatingActionButton: FloatingActionButton.extended(
            onPressed: _invite,
            icon: const Icon(Icons.person_add_alt_1),
            label: const Text('Invite')),
        body: FutureBuilder<List<Map<String, dynamic>>>(
            future: _users,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(
                    child: Text('Could not load team: ${snapshot.error}'));
              }
              final users = snapshot.data ?? const [];
              return ListView(padding: const EdgeInsets.all(16), children: [
                const Text(
                    'Only people in this workspace can see its vehicles and records.'),
                const SizedBox(height: 12),
                for (final user in users)
                  _Panel(
                      child: ListTile(
                    leading: Icon(user['email_verified'] == true
                        ? Icons.verified_user_outlined
                        : Icons.mark_email_unread_outlined),
                    title:
                        Text(user['display_name'] as String? ?? 'Team member'),
                    subtitle: Text(
                        '${user['email'] ?? ''} · ${user['email_verified'] == true ? 'Verified' : 'Pending verification'}'),
                    trailing: _StatusPill(
                        (user['role'] as String? ?? 'user').toUpperCase(),
                        tone: user['role'] == 'admin' ? 'green' : 'neutral'),
                  )),
              ]);
            }),
      );
}

class _ReminderToggle extends StatefulWidget {
  const _ReminderToggle({required this.api});
  final FleetApi api;
  @override
  State<_ReminderToggle> createState() => _ReminderToggleState();
}

class _ReminderToggleState extends State<_ReminderToggle> {
  bool _enabled = false;
  bool _ready = false;
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    ReminderNotificationService.instance.isEnabled().then((value) {
      if (mounted) {
        setState(() {
          _enabled = value;
          _ready = true;
        });
      }
    });
  }

  Future<void> _set(bool value) async {
    setState(() => _busy = true);
    try {
      final allowed = await ReminderNotificationService.instance
          .setEnabled(value, widget.api);
      if (mounted) {
        setState(() => _enabled = allowed && value);
        if (!allowed) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text(
                  'Allow notifications in system settings to enable alerts.')));
        }
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Card(
          child: SwitchListTile(
        title: const Text('Critical push alerts'),
        subtitle: const Text('Schedule service reminders on this device.'),
        value: _enabled,
        onChanged: !_ready || _busy ? null : _set,
      ));
}

class _ProfitHero extends StatelessWidget {
  const _ProfitHero(
      {required this.profit,
      required this.income,
      required this.costs,
      required this.monthly});
  final double profit, income, costs;
  final List<List<Map<String, dynamic>>> monthly;
  @override
  Widget build(BuildContext context) => Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
          color: const Color(0xFF171A12),
          borderRadius: BorderRadius.circular(26),
          gradient: const LinearGradient(
              colors: [Color(0xFF20251A), Color(0xFF12140E)],
              begin: Alignment.topRight,
              end: Alignment.bottomLeft)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('NET PROFIT',
            style: TextStyle(
                color: Colors.white60,
                fontFamily: 'JetBrains Mono',
                fontSize: 10,
                letterSpacing: 1.6)),
        const SizedBox(height: 8),
        Text(_money(profit),
            style: const TextStyle(
                color: Color(0xFFF4F6EC),
                fontFamily: 'JetBrains Mono',
                fontSize: 36,
                fontWeight: FontWeight.w500,
                letterSpacing: -1.2)),
        Text(
            '${_monthName(DateTime.now().month)} to date · ${_money(income)} collected',
            style: const TextStyle(color: Colors.white60, fontSize: 12)),
        const SizedBox(height: 10),
        _NetProfitChart(rows: monthly),
        const SizedBox(height: 9),
        Row(children: [
          _LegendDot(color: _lime, label: 'Rent ${_money(income)}'),
          const SizedBox(width: 16),
          _LegendDot(color: Colors.white54, label: 'Costs ${_money(costs)}')
        ])
      ]));
}

class _NetProfitChart extends StatelessWidget {
  const _NetProfitChart({required this.rows});
  final List<List<Map<String, dynamic>>> rows;

  @override
  Widget build(BuildContext context) {
    final values = rows
        .map((items) => items.fold<double>(
            0,
            (sum, row) =>
                sum +
                _amount(row['collected_income']) -
                _amount(row['owner_expenses'])))
        .toList();
    final now = DateTime.now();
    return Column(children: [
      SizedBox(
          height: 88,
          width: double.infinity,
          child: CustomPaint(painter: _NetProfitChartPainter(values))),
      Row(children: [
        for (var index = 0; index < values.length; index++)
          Expanded(
              child: Text(
                  _monthName(DateTime(now.year, now.month - 3 + index).month)
                      .substring(0, 3)
                      .toUpperCase(),
                  textAlign: index == 0
                      ? TextAlign.left
                      : index == values.length - 1
                          ? TextAlign.right
                          : TextAlign.center,
                  style: const TextStyle(
                      color: Colors.white54,
                      fontFamily: 'JetBrains Mono',
                      fontSize: 9,
                      letterSpacing: 1.1)))
      ])
    ]);
  }
}

class _NetProfitChartPainter extends CustomPainter {
  _NetProfitChartPainter(this.values);
  final List<double> values;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty || size.width <= 0 || size.height <= 0) return;
    final minValue = values.reduce(math.min);
    final maxValue = values.reduce(math.max);
    final range = maxValue - minValue;
    final points = [
      for (var index = 0; index < values.length; index++)
        Offset(
            values.length == 1
                ? size.width / 2
                : size.width * index / (values.length - 1),
            size.height * .82 -
                (range == 0 ? .25 : (values[index] - minValue) / range * .62) *
                    size.height)
    ];
    final line = Path()..moveTo(points.first.dx, points.first.dy);
    for (final point in points.skip(1)) {
      line.lineTo(point.dx, point.dy);
    }
    final area = Path.from(line)
      ..lineTo(points.last.dx, size.height)
      ..lineTo(points.first.dx, size.height)
      ..close();
    canvas.drawPath(
        area,
        Paint()
          ..shader = const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x5536E27B), Color(0x0036E27B)])
              .createShader(Offset.zero & size));
    canvas.drawPath(
        line,
        Paint()
          ..color = _lime
          ..strokeWidth = 2.5
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..style = PaintingStyle.stroke);
  }

  @override
  bool shouldRepaint(covariant _NetProfitChartPainter oldDelegate) => true;
}

class _VehicleListCard extends StatelessWidget {
  const _VehicleListCard(
      {required this.vehicle, required this.driver, required this.onTap});
  final Vehicle vehicle;
  final Driver? driver;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final photo = _photoProvider(vehicle.photoData);
    return Card(
        child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(16),
            child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(children: [
                  ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: photo == null
                          ? Container(
                              width: 52,
                              height: 52,
                              color: _lime.withValues(alpha: .18),
                              child: const Icon(Icons.local_shipping_outlined,
                                  color: _lime))
                          : Image(
                              image: photo,
                              width: 52,
                              height: 52,
                              fit: BoxFit.cover)),
                  const SizedBox(width: 12),
                  Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        Row(children: [
                          Text(vehicle.registration,
                              style: _mono(context, 13, bold: true)),
                          const SizedBox(width: 6),
                          _StatusPill(
                              vehicle.status == VehicleStatus.active
                                  ? 'ACTIVE'
                                  : vehicle.status == VehicleStatus.maintenance
                                      ? 'IN SERVICE'
                                      : 'IDLE',
                              tone: vehicle.status == VehicleStatus.active
                                  ? 'green'
                                  : vehicle.status == VehicleStatus.maintenance
                                      ? 'amber'
                                      : 'muted')
                        ]),
                        Text(
                            '${vehicle.make} ${vehicle.model} · ${vehicle.year}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall),
                        Row(children: [
                          if (driver != null) ...[
                            _DriverAvatar(driver: driver!, size: 20),
                            const SizedBox(width: 5),
                          ],
                          Flexible(
                              child: Text(driver?.name ?? 'Unassigned',
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall))
                        ])
                      ])),
                  Text(
                      '${_money(vehicle.weeklyRentAmount ?? driver?.paymentAmount ?? 0)}/wk',
                      style: _mono(context, 11)),
                  const Icon(Icons.chevron_right, size: 19)
                ]))));
  }
}

class _DriverListCard extends StatelessWidget {
  const _DriverListCard({required this.driver, required this.onTap});
  final Driver driver;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Card(
      child: ListTile(
          onTap: onTap,
          leading: _DriverAvatar(driver: driver, size: 44),
          title: Row(children: [
            Expanded(child: Text(driver.name)),
            _StatusPill(_dutyLabel(driver.dutyStatus),
                tone: driver.dutyStatus == 'on_duty'
                    ? 'green'
                    : driver.dutyStatus == 'on_leave'
                        ? 'amber'
                        : 'muted')
          ]),
          subtitle: Text(
              '${driver.phone ?? 'No phone'}\n${driver.vehicleRegistration ?? 'Unassigned'}'),
          isThreeLine: true,
          trailing: const Icon(Icons.chevron_right)));
}

class _DriverAvatar extends StatelessWidget {
  const _DriverAvatar({required this.driver, required this.size});
  final Driver driver;
  final double size;
  @override
  Widget build(BuildContext context) {
    final photo = _photoProvider(driver.photoData);
    return CircleAvatar(
        radius: size / 2,
        backgroundImage: photo,
        backgroundColor: _avatarColor(driver.name),
        child: photo == null
            ? Text(_initials(driver.name),
                style: TextStyle(
                    fontFamily: 'JetBrains Mono',
                    fontSize: size * .27,
                    color: const Color(0xFF283019),
                    fontWeight: FontWeight.w600))
            : null);
  }
}

class _VehicleHero extends StatelessWidget {
  const _VehicleHero({required this.vehicle});
  final Vehicle vehicle;
  @override
  Widget build(BuildContext context) {
    final photo = _photoProvider(vehicle.photoData);
    return ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Stack(alignment: Alignment.bottomLeft, children: [
          photo == null
              ? Container(
                  height: 190,
                  width: double.infinity,
                  color: _lime.withValues(alpha: .18),
                  child: const Icon(Icons.local_shipping_outlined,
                      size: 72, color: _lime))
              : Image(
                  image: photo,
                  width: double.infinity,
                  height: 190,
                  fit: BoxFit.cover),
          Container(
              height: 90,
              decoration: const BoxDecoration(
                  gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, Color(0xCC000000)]))),
          Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                  '${vehicle.registration} · ${vehicle.make} ${vehicle.model}',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w700)))
        ]));
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) =>
      Card(child: Padding(padding: const EdgeInsets.all(16), child: child));
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Text(text,
      style: TextStyle(
          fontFamily: 'JetBrains Mono',
          fontSize: 9.5,
          letterSpacing: 1.5,
          fontWeight: FontWeight.w500,
          color: Theme.of(context).colorScheme.onSurfaceVariant));
}

class _InfoLine extends StatelessWidget {
  const _InfoLine(this.label, this.value);
  final String label, value;
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(children: [
        Expanded(
            child: Text(label, style: Theme.of(context).textTheme.bodySmall)),
        Flexible(
            child: Text(value,
                textAlign: TextAlign.right, style: _mono(context, 11)))
      ]));
}

class _StatTile extends StatelessWidget {
  const _StatTile(
      {required this.value, required this.label, required this.icon});
  final String value, label;
  final IconData icon;
  @override
  Widget build(BuildContext context) => _Panel(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: _lime, size: 20),
        const SizedBox(height: 7),
        Text(value, style: _mono(context, 17, bold: true)),
        Text(label, maxLines: 2, style: Theme.of(context).textTheme.bodySmall)
      ]));
}

class _StatusPill extends StatelessWidget {
  const _StatusPill(this.label, {required this.tone});
  final String label, tone;
  @override
  Widget build(BuildContext context) {
    final colors = switch (tone) {
      'green' => (const Color(0xFF1D744C), const Color(0xFFDDF3E5)),
      'amber' => (const Color(0xFFA46A12), const Color(0xFFFFEBC4)),
      'red' => (
          const Color(0xFFB33932),
          const Color(0xFFFFE0DD),
        ),
      _ => (
          Theme.of(context).colorScheme.onSurfaceVariant,
          Theme.of(context).colorScheme.surfaceContainerHighest
        )
    };
    return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
            color: colors.$2, borderRadius: BorderRadius.circular(99)),
        child: Text(label,
            style: TextStyle(
                color: colors.$1,
                fontFamily: 'JetBrains Mono',
                fontSize: 8,
                fontWeight: FontWeight.w600,
                letterSpacing: .5)));
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});
  final Color color;
  final String label;
  @override
  Widget build(BuildContext context) => Row(children: [
        Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(color: Colors.white70, fontSize: 10))
      ]);
}

class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => Center(
      child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(message, textAlign: TextAlign.center),
            TextButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'))
          ])));
}

TextStyle _mono(BuildContext context, double size,
        {bool bold = false, Color? color}) =>
    TextStyle(
        fontFamily: 'JetBrains Mono',
        fontSize: size,
        fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
        letterSpacing: -.3,
        color: color);
double _amount(Object? v) =>
    v is num ? v.toDouble() : double.tryParse('$v') ?? 0;
String _money(double v) =>
    '\$${v.toStringAsFixed(0).replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (m) => ',')}';
String _initials(String value) {
  final words = value.trim().split(RegExp(r'\s+'));
  return words.take(2).map((w) => w.isEmpty ? '' : w[0].toUpperCase()).join();
}

String _dutyLabel(String status) => switch (status) {
      'on_duty' => 'ON DUTY',
      'on_leave' => 'ON LEAVE',
      _ => 'OFF DUTY'
    };
ImageProvider? _photoProvider(String? data) {
  if (data == null) return null;
  try {
    return MemoryImage(base64Decode(data.split(',').last));
  } on FormatException {
    return null;
  }
}

Color _avatarColor(String name) {
  const colors = [
    Color(0xFFD6F58A),
    Color(0xFFF7D07A),
    Color(0xFFA9C7F7),
    Color(0xFFF3A9A0),
    Color(0xFFC7B6F5)
  ];
  return colors[name.hashCode.abs() % colors.length];
}

String _shortDate(DateTime d) => '${d.day.toString().padLeft(2, '0')} ${const [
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
    ][d.month - 1]}';
String _longDate(DateTime d) => '${d.day} ${const [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December'
    ][d.month - 1]} ${d.year}';
String _monthName(int n) => const [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December'
    ][n - 1];

String _csvCell(String value) => '"${value.replaceAll('"', '""')}"';

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}

Future<void> _recordRent(PaymentObligation item, FleetApi api) async {
  await api.recordPayment(
      obligationId: item.id,
      amountReceived: item.outstandingAmount,
      paymentDate: DateTime.now(),
      method: 'other',
      note: 'Weekly rent received');
}
