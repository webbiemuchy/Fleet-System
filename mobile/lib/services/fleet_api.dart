import 'dart:convert';
import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'offline_store.dart' if (dart.library.html) 'offline_store_web.dart';
import 'offline_store_contract.dart';

const _defaultApiBaseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'https://mxm-fleet-api.onrender.com',
);

class FleetApi extends ChangeNotifier {
  FleetApi({
    String? baseUrl,
    http.Client? client,
    FleetOfflineStoreContract? offlineStore,
  })  : _baseUri = Uri.parse(baseUrl ?? _defaultApiBaseUrl),
        _httpClient = client,
        _offline = offlineStore ?? FleetOfflineStore.instance;

  final Uri _baseUri;
  final http.Client? _httpClient;
  final FleetOfflineStoreContract _offline;
  Timer? _syncTimer;
  bool _online = true;
  bool _forcedOffline = false;
  bool _syncing = false;
  int _pending = 0;
  int _dataRevision = 0;
  String? _accessToken;
  Map<String, dynamic>? _signedInUser;
  bool _sessionExpired = false;
  String? _syncError;
  static const _secureStorage = FlutterSecureStorage();

  bool get isOnline => _online;
  bool get workOffline => _forcedOffline;
  bool get isSyncing => _syncing;
  bool get sessionExpired => _sessionExpired;
  String? get syncError => _syncError;
  int get pendingCount => _pending;
  int get dataRevision => _dataRevision;
  Map<String, dynamic>? get signedInUser => _signedInUser;

  Future<Map<String, dynamic>?> restoreSession() async {
    _accessToken = await _secureStorage.read(key: 'mxm_access_token');
    if (_accessToken == null) return null;
    final savedUser = await _secureStorage.read(key: 'mxm_signed_in_user');
    if (savedUser != null) {
      _signedInUser = Map<String, dynamic>.from(jsonDecode(savedUser) as Map);
      _setOfflineNamespace(_signedInUser!);
      // Render the cached session immediately. Validate it in the background
      // so a sleeping API does not keep the user on a startup spinner.
      _online = false;
      unawaited(_refreshRestoredSession(_accessToken!));
      return _signedInUser;
    }
    try {
      final user =
          await _send('GET', _baseUri.resolve('/api/v1/auth/me').toString());
      _signedInUser = Map<String, dynamic>.from(user as Map);
      _setOfflineNamespace(_signedInUser!);
      await _secureStorage.write(
          key: 'mxm_signed_in_user', value: jsonEncode(_signedInUser));
      _online = true;
      _sessionExpired = false;
      return _signedInUser;
    } on FleetApiException catch (error) {
      _online = true;
      if (error.statusCode == 401 && savedUser != null) {
        _signedInUser = Map<String, dynamic>.from(jsonDecode(savedUser) as Map);
        _sessionExpired = true;
        notifyListeners();
        return _signedInUser;
      }
      if (error.statusCode == 401) {
        await signOut();
        return null;
      }
      rethrow;
    } on http.ClientException {
      if (savedUser == null) return null;
      _signedInUser = Map<String, dynamic>.from(jsonDecode(savedUser) as Map);
      _online = false;
      return _signedInUser;
    } on TimeoutException {
      if (savedUser == null) return null;
      _signedInUser = Map<String, dynamic>.from(jsonDecode(savedUser) as Map);
      _online = false;
      return _signedInUser;
    }
  }

  Future<void> _refreshRestoredSession(String token) async {
    try {
      final user =
          await _send('GET', _baseUri.resolve('/api/v1/auth/me').toString());
      if (_accessToken != token) return;
      _signedInUser = Map<String, dynamic>.from(user as Map);
      _setOfflineNamespace(_signedInUser!);
      await _secureStorage.write(
          key: 'mxm_signed_in_user', value: jsonEncode(_signedInUser));
      _online = true;
      _sessionExpired = false;
      _syncError = null;
    } on FleetApiException catch (error) {
      if (_accessToken != token) return;
      _online = true;
      _sessionExpired = error.statusCode == 401;
      _syncError = error.statusCode == 401 ? null : error.message;
    } on http.ClientException {
      if (_accessToken != token) return;
      _online = false;
    } on TimeoutException {
      if (_accessToken != token) return;
      _online = false;
      _syncError = 'The server timed out. Cached data is available offline.';
    }
    notifyListeners();
  }

  Future<Map<String, dynamic>> signIn(String email, String password) async {
    final response = await _send(
        'POST', _baseUri.resolve('/api/v1/auth/login').toString(),
        body: {
          'email': email.trim().toLowerCase(),
          'password': password,
        });
    if (response is! Map<String, dynamic> ||
        response['access_token'] is! String ||
        response['user'] is! Map) {
      throw const FormatException('The sign-in response was invalid.');
    }
    _accessToken = response['access_token']! as String;
    _signedInUser = Map<String, dynamic>.from(response['user'] as Map);
    _setOfflineNamespace(_signedInUser!);
    _sessionExpired = false;
    _online = true;
    _syncError = null;
    await _secureStorage.write(key: 'mxm_access_token', value: _accessToken);
    await _secureStorage.write(
        key: 'mxm_signed_in_user', value: jsonEncode(_signedInUser));
    notifyListeners();
    return _signedInUser!;
  }

  Future<Map<String, dynamic>> register(
      String name, String email, String password) async {
    await _send('POST', _baseUri.resolve('/api/v1/auth/register').toString(),
        body: {
          'display_name': name.trim(),
          'email': email.trim().toLowerCase(),
          'password': password,
        });
    return signIn(email, password);
  }

  Future<void> resendVerification(String email) async {
    await _send(
        'POST', _baseUri.resolve('/api/v1/auth/resend-verification').toString(),
        body: {'email': email.trim().toLowerCase()});
  }

  Future<Map<String, dynamic>> verifyEmail(String email, String code,
      {String? password}) async {
    final response = await _send(
        'POST', _baseUri.resolve('/api/v1/auth/verify-email').toString(),
        body: {
          'email': email.trim().toLowerCase(),
          'code': code.trim(),
          if (password != null && password.isNotEmpty) 'password': password,
        });
    if (response is! Map<String, dynamic> ||
        response['access_token'] is! String ||
        response['user'] is! Map) {
      throw const FormatException('The verification response was invalid.');
    }
    _accessToken = response['access_token']! as String;
    _signedInUser = Map<String, dynamic>.from(response['user'] as Map);
    _setOfflineNamespace(_signedInUser!);
    _sessionExpired = false;
    _online = true;
    await _secureStorage.write(key: 'mxm_access_token', value: _accessToken);
    await _secureStorage.write(
        key: 'mxm_signed_in_user', value: jsonEncode(_signedInUser));
    notifyListeners();
    return _signedInUser!;
  }

  Future<List<Map<String, dynamic>>> fetchWorkspaceUsers() async {
    final response = await _request('GET', '/api/v1/auth/users');
    if (response is! List) throw const FormatException('Invalid team list.');
    return response.cast<Map<String, dynamic>>();
  }

  Future<void> inviteWorkspaceUser({
    required String name,
    required String email,
    required String role,
  }) async {
    await _request('POST', '/api/v1/auth/users', body: {
      'display_name': name.trim(),
      'email': email.trim().toLowerCase(),
      'role': role,
    });
  }

  Future<void> signOut() async {
    _accessToken = null;
    _signedInUser = null;
    _offline.setNamespace('signed-out');
    _sessionExpired = false;
    await _secureStorage.delete(key: 'mxm_access_token');
    await _secureStorage.delete(key: 'mxm_signed_in_user');
    notifyListeners();
  }

  void _setOfflineNamespace(Map<String, dynamic> user) {
    final workspaceId = user['organization_id'] ?? user['id'];
    _offline.setNamespace('workspace_$workspaceId');
  }

  void startAutoSync() {
    _syncTimer ??=
        Timer.periodic(const Duration(seconds: 20), (_) => syncPending());
    syncPending();
  }

  Future<void> syncPending({bool retryConflicts = false}) async {
    if (_forcedOffline) return;
    if (_syncing) return;
    _syncing = true;
    notifyListeners();
    var reachable = false;
    var dataChanged = false;
    try {
      if (retryConflicts) {
        await _offline.retryConflicts();
        _syncError = null;
      } else if ((await _offline.conflicts()).isEmpty) {
        _syncError = null;
      }
      var canSync = false;
      try {
        // Probe the public health route so reachability checks do not depend on
        // an authenticated API endpoint.
        await _send('GET', _baseUri.resolve('/health').toString());
        reachable = true;
        canSync = true;
        _sessionExpired = false;
      } on FleetApiException catch (error) {
        reachable = true;
        _syncError = error.message;
        if (error.statusCode == 401) _sessionExpired = true;
      }
      if (canSync) {
        final mutations = await _offline.mutations();
        for (final mutation
            in mutations.where((item) => item.state == 'pending')) {
          try {
            final body = await _rewriteIds(mutation.body);
            final path = await _rewritePath(mutation.path);
            final result = await _send(
                mutation.method, _baseUri.resolve(path).toString(),
                body: body, idempotencyKey: mutation.key);
            reachable = true;
            if (mutation.localId != null &&
                result is Map<String, dynamic> &&
                result['id'] is int) {
              await _offline.mapLocalId(
                  mutation.localId!, result['id']! as int);
            }
            await _offline.removeMutation(mutation.id);
            dataChanged = true;
          } on FleetApiException catch (error) {
            reachable = true;
            _syncError = error.message;
            if (error.statusCode == 401) {
              _sessionExpired = true;
              break;
            }
            if (error.statusCode == 404 && mutation.method == 'DELETE') {
              await _offline.removeMutation(mutation.id);
              continue;
            }
            if (error.statusCode == 403 ||
                (error.statusCode != null && error.statusCode! >= 500)) {
              break;
            }
            await _offline.markConflict(mutation.id, error.message);
            break;
          } on http.ClientException {
            reachable = false;
            _syncError =
                'The server could not be reached. Changes remain queued.';
            break;
          } on TimeoutException {
            reachable = false;
            _syncError = 'The server timed out. Changes remain queued.';
            break;
          }
        }
      }
    } on http.ClientException {
      reachable = false;
      _syncError = 'The server could not be reached. Changes remain queued.';
    } on TimeoutException {
      reachable = false;
      _syncError = 'The server timed out. Changes remain queued.';
    } on FormatException catch (error) {
      reachable = true;
      _syncError = error.message;
    } finally {
      _online = reachable;
      _pending = await _offline.pendingCount();
      if (_pending == 0) _syncError = null;
      if (dataChanged) _dataRevision++;
      _syncing = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    super.dispose();
  }

  Future<String> _rewritePath(String path) async {
    final parts = path.split('/');
    for (var i = 0; i < parts.length; i++) {
      final id = int.tryParse(parts[i]);
      if (id != null && id < 0) {
        parts[i] = '${await _offline.remoteId(id) ?? id}';
      }
    }
    return parts.join('/');
  }

  Future<Map<String, dynamic>> _rewriteIds(Map<String, dynamic> input) async {
    final result = <String, dynamic>{};
    for (final entry in input.entries) {
      final value = entry.value;
      if (entry.key.endsWith('_id') && value is int && value < 0) {
        result[entry.key] = await _offline.remoteId(value) ?? value;
      } else if (entry.key.endsWith('_ids') && value is List) {
        result[entry.key] = [
          for (final id in value)
            id is int && id < 0 ? await _offline.remoteId(id) ?? id : id,
        ];
      } else if (value is Map<String, dynamic>) {
        result[entry.key] = await _rewriteIds(value);
      } else {
        result[entry.key] = value;
      }
    }
    return result;
  }

  String _mutationKey() =>
      // Keep the upper bound below 2^31: bit shifts by 32 wrap to zero on
      // Flutter web's JavaScript runtime, and Random.nextInt(0) throws.
      '${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(0x7fffffff)}';

  Future<List<QueuedMutation>> queuedConflicts() => _offline.conflicts();

  Future<Object?> serverValueFor(QueuedMutation mutation) async {
    var path = await _rewritePath(mutation.path);
    if (path == '/api/v1/reminders/bulk-cleanup') path = '/api/v1/reminders';
    try {
      return await _send('GET', _baseUri.resolve(path).toString());
    } on FleetApiException catch (error) {
      return {'error': error.message};
    }
  }

  Future<void> discardConflicts() async {
    await _offline.discardConflicts();
    _pending = await _offline.pendingCount();
    notifyListeners();
  }

  Future<ApiStatus> fetchStatus() async {
    final response = await _request('GET', '/api/v1/');
    if (response is! Map<String, dynamic> ||
        response['name'] is! String ||
        response['version'] is! String) {
      throw const FormatException(
          'Fleet API returned an invalid status response.');
    }
    return ApiStatus(name: response['name']! as String);
  }

  Future<List<Vehicle>> fetchVehicles({
    String? search,
    String? status,
    bool availableOnly = false,
    bool includeInactive = false,
  }) async {
    final query = <String, String>{'limit': '500'};
    if (search != null && search.trim().isNotEmpty) {
      query['search'] = search.trim();
    }
    if (status != null && status != 'all') {
      query['status'] = status;
    }
    if (availableOnly) query['available_only'] = 'true';
    if (includeInactive) query['include_inactive'] = 'true';
    final response = await _request(
      'GET',
      '/api/v1/vehicles',
      query: query,
    );
    if (response is! List) {
      throw const FormatException(
          'Fleet API returned an invalid vehicle list.');
    }
    return response.map((item) {
      if (item is! Map<String, dynamic>) {
        throw const FormatException(
            'Fleet API returned an invalid vehicle record.');
      }
      return Vehicle.fromJson(item);
    }).toList();
  }

  Future<Vehicle> createVehicle(VehicleDraft draft) async {
    return Vehicle.fromJson(
      await _request('POST', '/api/v1/vehicles', body: draft.toJson())
          as Map<String, dynamic>,
    );
  }

  Future<Vehicle> updateVehicle(int id, VehicleDraft draft) async {
    return Vehicle.fromJson(
      await _request('PATCH', '/api/v1/vehicles/$id', body: draft.toJson())
          as Map<String, dynamic>,
    );
  }

  Future<Driver> editDriver(int id, DriverEditDraft draft) async =>
      Driver.fromJson(await _request('PUT', '/api/v1/drivers/$id',
          body: draft.toJson()) as Map<String, dynamic>);

  Future<void> deleteVehicle(int id) async {
    await _request('DELETE', '/api/v1/vehicles/$id');
  }

  Future<List<Driver>> fetchDrivers({String? search}) async {
    final response = await _request(
      'GET',
      '/api/v1/drivers',
      query: search == null || search.trim().isEmpty
          ? null
          : {'search': search.trim()},
    );
    if (response is! List) {
      throw const FormatException('Fleet API returned an invalid driver list.');
    }
    return response.map((item) {
      if (item is! Map<String, dynamic>) {
        throw const FormatException(
            'Fleet API returned an invalid driver record.');
      }
      return Driver.fromJson(item);
    }).toList();
  }

  Future<Driver> createDriver(DriverDraft draft) async {
    return Driver.fromJson(
      await _request('POST', '/api/v1/drivers', body: draft.toJson())
          as Map<String, dynamic>,
    );
  }

  Future<void> archiveDriver(int id) async {
    await _request('DELETE', '/api/v1/drivers/$id');
  }

  Future<Map<String, dynamic>> assignDriver(
          int driverId, int vehicleId, DateTime startDate) async =>
      await _request('POST', '/api/v1/drivers/$driverId/assignments', body: {
        'vehicle_id': vehicleId,
        'start_date': _dateOnly(startDate),
      }) as Map<String, dynamic>;

  Future<List<PaymentObligation>> fetchPayments({int? driverId}) async {
    final response = await _request(
      'GET',
      '/api/v1/payments',
      query: driverId == null ? null : {'driver_id': '$driverId'},
    );
    if (response is! List) {
      throw const FormatException(
          'Fleet API returned an invalid payment list.');
    }
    return response.map((item) {
      if (item is! Map<String, dynamic>) {
        throw const FormatException(
            'Fleet API returned an invalid obligation.');
      }
      return PaymentObligation.fromJson(item);
    }).toList();
  }

  Future<PaymentRecord> recordPayment({
    required int obligationId,
    required double amountReceived,
    required DateTime paymentDate,
    String? note,
    String method = 'other',
    String? idempotencyKey,
  }) async {
    return PaymentRecord.fromJson(
      await _request(
        'POST',
        '/api/v1/payments',
        body: {
          'obligation_id': obligationId,
          'amount_received': amountReceived.toStringAsFixed(2),
          'payment_date': _dateOnly(paymentDate),
          'note': note,
          'method': method,
          'idempotency_key': idempotencyKey,
        },
      ) as Map<String, dynamic>,
    );
  }

  Future<List<FleetExpense>> fetchExpenses({
    int? vehicleId,
    int? driverId,
    String? category,
    String? responsibility,
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    final query = <String, String>{};
    if (vehicleId != null) query['vehicle_id'] = '$vehicleId';
    if (driverId != null) query['driver_id'] = '$driverId';
    if (category != null && category != 'all') query['category'] = category;
    if (responsibility != null && responsibility != 'all') {
      query['responsible_party'] = responsibility;
    }
    if (startDate != null) query['start_date'] = _dateOnly(startDate);
    if (endDate != null) query['end_date'] = _dateOnly(endDate);
    final response = await _request('GET', '/api/v1/expenses', query: query);
    if (response is! List) throw const FormatException('Invalid expense list.');
    return response
        .map((item) => FleetExpense.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  Future<FleetExpense> createExpense(ExpenseDraft draft) async =>
      FleetExpense.fromJson(
        await _request('POST', '/api/v1/expenses', body: draft.toJson())
            as Map<String, dynamic>,
      );

  Future<void> deleteExpense(int id) async {
    await _request('DELETE', '/api/v1/expenses/$id');
  }

  Future<List<MaintenanceRecord>> fetchMaintenance({int? vehicleId}) async {
    final response = await _request('GET', '/api/v1/maintenance',
        query: vehicleId == null ? null : {'vehicle_id': '$vehicleId'});
    if (response is! List) {
      throw const FormatException('Invalid maintenance list.');
    }
    return response
        .map((item) => MaintenanceRecord.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  Future<MaintenanceRecord> createMaintenance(MaintenanceDraft draft) async =>
      MaintenanceRecord.fromJson(
        await _request('POST', '/api/v1/maintenance', body: draft.toJson())
            as Map<String, dynamic>,
      );

  Future<MaintenanceRecord> updateMaintenance(
          int id, Map<String, Object?> changes) async =>
      MaintenanceRecord.fromJson(
        await _request('PATCH', '/api/v1/maintenance/$id', body: changes)
            as Map<String, dynamic>,
      );

  Future<List<VehicleDocument>> fetchDocuments({int? vehicleId}) async {
    final response = await _request('GET', '/api/v1/documents',
        query: vehicleId == null ? null : {'vehicle_id': '$vehicleId'});
    if (response is! List) {
      throw const FormatException('Invalid document list.');
    }
    return response
        .map((item) => VehicleDocument.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  Future<VehicleDocument> createDocument(DocumentDraft draft) async =>
      VehicleDocument.fromJson(
        await _request('POST', '/api/v1/documents', body: draft.toJson())
            as Map<String, dynamic>,
      );

  Future<void> deleteDocument(int id) async {
    await _request('DELETE', '/api/v1/documents/$id');
  }

  Future<List<FleetReminder>> fetchReminders({String status = 'all'}) async {
    final response = await _request('GET', '/api/v1/reminders',
        query: status == 'all' ? null : {'status': status});
    if (response is! List) {
      throw const FormatException('Invalid reminder list.');
    }
    return response
        .map((item) => FleetReminder.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  Future<FleetReminder> createReminder(ReminderDraft draft) async =>
      FleetReminder.fromJson(
        await _request('POST', '/api/v1/reminders', body: draft.toJson())
            as Map<String, dynamic>,
      );

  Future<FleetReminder> updateReminder(
          int id, Map<String, Object?> changes) async =>
      FleetReminder.fromJson(
        await _request('PATCH', '/api/v1/reminders/$id', body: changes)
            as Map<String, dynamic>,
      );

  Future<Map<String, dynamic>> bulkCleanupReminders(List<int> ids) async =>
      await _request('POST', '/api/v1/reminders/bulk-cleanup',
          body: {'ids': ids}) as Map<String, dynamic>;

  Future<Map<String, dynamic>> fetchDashboard(
      {DateTime? startDate, DateTime? endDate}) async {
    final query = <String, String>{};
    if (startDate != null) query['start_date'] = _dateOnly(startDate);
    if (endDate != null) query['end_date'] = _dateOnly(endDate);
    final response =
        await _request('GET', '/api/v1/analytics/dashboard', query: query);
    if (response is! Map<String, dynamic>) {
      throw const FormatException('Invalid dashboard summary.');
    }
    return response;
  }

  Future<List<Map<String, dynamic>>> fetchVehiclePerformance(
      {DateTime? startDate, DateTime? endDate}) async {
    final query = <String, String>{};
    if (startDate != null) query['start_date'] = _dateOnly(startDate);
    if (endDate != null) query['end_date'] = _dateOnly(endDate);
    final response =
        await _request('GET', '/api/v1/analytics/vehicles', query: query);
    if (response is! List) {
      throw const FormatException('Invalid vehicle performance report.');
    }
    return response.cast<Map<String, dynamic>>();
  }

  Future<Object?> _request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    final uri = _baseUri.resolve(path).replace(queryParameters: query);
    final idempotencyKey = _mutationKey();
    if (_forcedOffline) {
      return _handleOfflineRequest(method, uri, body, idempotencyKey);
    }
    try {
      final result = await _send(method, uri.toString(),
          body: body == null ? null : Map<String, dynamic>.from(body as Map),
          idempotencyKey: idempotencyKey);
      _online = true;
      _sessionExpired = false;
      if (method == 'GET') {
        await _offline.saveResponse(uri.toString(), result);
      }
      _pending = await _offline.pendingCount();
      if (_pending == 0) _syncError = null;
      if (method != 'GET') _dataRevision++;
      notifyListeners();
      // Keep locally queued creates visible when a network transition makes
      // this request succeed before the background queue has replayed them.
      if (method == 'GET') return _offline.overlay(uri.path, result);
      return result;
    } on FleetApiException catch (error) {
      _online = true;
      if (error.statusCode == 401) {
        _sessionExpired = true;
        if (method == 'GET') {
          final cached = await _offline.cachedResponse(uri.toString());
          if (cached != null) {
            notifyListeners();
            return _offline.overlay(uri.path, cached);
          }
        } else {
          return _queueMutation(method, uri, body, idempotencyKey);
        }
      }
      notifyListeners();
      rethrow;
    } on http.ClientException {
      _online = false;
      if (method == 'GET') {
        final cached = await _offline.cachedResponse(uri.toString());
        if (cached != null) {
          notifyListeners();
          return _offline.overlay(uri.path, cached);
        }
        throw const FleetApiException(
            'You are offline and no saved copy is available yet.');
      }
      if (method != 'GET') {
        return _queueMutation(method, uri, body, idempotencyKey);
      }
      throw const FleetApiException(
          'You are offline and no saved copy is available yet.');
    } on TimeoutException {
      _online = false;
      if (method == 'GET') {
        final cached = await _offline.cachedResponse(uri.toString());
        if (cached != null) {
          notifyListeners();
          return _offline.overlay(uri.path, cached);
        }
        throw const FleetApiException(
            'The server is taking too long to respond. Try again shortly.');
      }
      if (method != 'GET') {
        return _queueMutation(method, uri, body, idempotencyKey);
      }
      rethrow;
    }
  }

  Future<Object?> _queueMutation(
    String method,
    Uri uri,
    Object? body,
    String idempotencyKey,
  ) async {
    final payload = body == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(body as Map);
    final localId =
        method == 'POST' ? -DateTime.now().microsecondsSinceEpoch : null;
    Map<String, dynamic>? existing;
    if (method == 'PATCH' || method == 'PUT') {
      final id = _recordId(uri.path);
      if (id != null) {
        final collectionPath = '/${uri.pathSegments.take(3).join('/')}';
        existing = await _offline.cachedEntity(collectionPath, id);
        if (existing == null && id < 0) {
          for (final mutation in await _offline.mutations()) {
            if (mutation.localId == id && mutation.method == 'POST') {
              existing = mutation.body;
              break;
            }
          }
        }
        if (existing == null) {
          throw const FleetApiException(
              'Load this record once while online before editing it offline.');
        }
      }
    }
    final queueId = await _offline.enqueue(
      key: idempotencyKey,
      method: method,
      path: uri.path,
      body: payload,
      localId: localId,
    );
    _pending = await _offline.pendingCount();
    _dataRevision++;
    notifyListeners();
    return _queuedResponse(
        method, uri.path, payload, localId ?? -queueId, existing);
  }

  Future<Object?> _handleOfflineRequest(
    String method,
    Uri uri,
    Object? body,
    String idempotencyKey,
  ) async {
    _online = false;
    if (method == 'GET') {
      final cached = await _offline.cachedResponse(uri.toString());
      if (cached == null) {
        throw const FleetApiException(
            'This information has not been saved for offline use yet.');
      }
      notifyListeners();
      return _offline.overlay(uri.path, cached);
    }
    return _queueMutation(method, uri, body, idempotencyKey);
  }

  Future<void> setWorkOffline(bool value) async {
    _forcedOffline = value;
    _online = !value;
    notifyListeners();
    if (!value) await syncPending(retryConflicts: true);
  }

  Future<Object?> _send(String method, String url,
      {Object? body, String? idempotencyKey}) async {
    final client = _httpClient ?? http.Client();
    try {
      final request = http.Request(method, Uri.parse(url));
      if (idempotencyKey != null) {
        request.headers['X-Idempotency-Key'] = idempotencyKey;
      }
      if (_accessToken != null) {
        request.headers['Authorization'] = 'Bearer $_accessToken';
      }
      if (body != null) {
        request.headers['Content-Type'] = 'application/json';
        request.body = jsonEncode(body);
      }
      final streamed =
          await client.send(request).timeout(const Duration(seconds: 75));
      final responseBody = await streamed.stream
          .bytesToString()
          .timeout(const Duration(seconds: 75));
      if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
        var message = switch (streamed.statusCode) {
          401 || 403 => 'You do not have permission to do that.',
          404 => 'That record could not be found. Refresh and try again.',
          409 =>
            'The data changed or is already assigned. Review it and try again.',
          422 => 'Some details are invalid. Check the fields and try again.',
          >= 500 =>
            'The server could not complete the request. It will be retried when online.',
          _ =>
            'The request could not be completed (HTTP ${streamed.statusCode}).',
        };
        if (responseBody.isNotEmpty) {
          try {
            final decoded = jsonDecode(responseBody);
            if (decoded is Map<String, dynamic> &&
                decoded['detail'] is String) {
              message = decoded['detail']! as String;
            }
          } on FormatException {
            // Keep the status-specific message for non-JSON error responses.
          }
        }
        throw FleetApiException(message, statusCode: streamed.statusCode);
      }
      if (streamed.statusCode == 204 || responseBody.isEmpty) {
        return null;
      }
      return jsonDecode(responseBody);
    } finally {
      if (_httpClient == null) client.close();
    }
  }

  Object? _queuedResponse(
    String method,
    String path,
    Map<String, dynamic> body,
    int localId, [
    Map<String, dynamic>? existing,
  ]) {
    if (method == 'DELETE') {
      return null;
    }
    final merged = {...?existing, ...body};
    final resourceId = _recordId(path);
    if (path == '/api/v1/payments') {
      return {
        'id': localId,
        'amount_received': body['amount_received'],
        'payment_date': body['payment_date'],
        'note': body['note'],
        'method': body['method'] ?? 'other',
        'confirmed_at': DateTime.now().toIso8601String(),
        'idempotency_key': body['idempotency_key'] ?? _mutationKey(),
      };
    }
    if (path == '/api/v1/reminders/bulk-cleanup') {
      return {'deleted_ids': body['ids'], 'dismissed_ids': []};
    }
    if (path.startsWith('/api/v1/drivers/') &&
        (body.containsKey('effective_date') ||
            body.containsKey('first_due_date'))) {
      return {
        ...merged,
        'id': resourceId ?? localId,
        'first_due_date': body['effective_date'] ??
            body['first_due_date'] ??
            existing?['first_due_date'],
        'vehicle_registration': existing?['vehicle_registration'],
        'is_active': existing?['is_active'] ?? true,
      };
    }
    if (path == '/api/v1/expenses') {
      return {
        ...merged,
        'id': localId,
        'vehicle_registration':
            existing?['vehicle_registration'] ?? 'Pending sync',
        'driver_name': existing?['driver_name'],
        'maintenance_id': existing?['maintenance_id'],
      };
    }
    if (path.startsWith('/api/v1/maintenance')) {
      return {
        ...merged,
        'id': resourceId ?? localId,
        'vehicle_registration':
            existing?['vehicle_registration'] ?? 'Pending sync',
        'status': body['status'] ?? existing?['status'] ?? 'scheduled',
      };
    }
    if (path == '/api/v1/documents') {
      return {
        ...merged,
        'id': localId,
        'vehicle_registration':
            existing?['vehicle_registration'] ?? 'Pending sync',
      };
    }
    if (path == '/api/v1/vehicles') {
      return {...merged, 'id': localId};
    }
    if (path.startsWith('/api/v1/vehicles/')) {
      return {...merged, 'id': resourceId ?? localId};
    }
    if (path == '/api/v1/reminders') {
      return {
        ...merged,
        'id': localId,
        'is_read': false,
        'status': body['status'] ?? 'upcoming',
      };
    }
    return {
      ...merged,
      'id': resourceId ?? localId,
      'is_active': existing?['is_active'] ?? true,
      'is_read': existing?['is_read'] ?? false,
    };
  }

  int? _recordId(String path) {
    final segments = path.split('/').where((part) => part.isNotEmpty).toList();
    for (final segment in segments.skip(3)) {
      final id = int.tryParse(segment);
      if (id != null) return id;
    }
    return null;
  }
}

class FleetApiException implements Exception {
  const FleetApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

class ApiStatus {
  const ApiStatus({required this.name});

  final String name;
}

enum VehicleStatus {
  active,
  maintenance,
  inactive;

  String get label => switch (this) {
        VehicleStatus.active => 'Active',
        VehicleStatus.maintenance => 'Maintenance',
        VehicleStatus.inactive => 'Inactive',
      };

  static VehicleStatus fromApi(String value) => switch (value) {
        'active' => VehicleStatus.active,
        'maintenance' => VehicleStatus.maintenance,
        'inactive' => VehicleStatus.inactive,
        _ => throw FormatException('Unknown vehicle status: $value'),
      };
}

class Vehicle {
  const Vehicle({
    required this.id,
    required this.registration,
    required this.make,
    required this.model,
    required this.year,
    required this.status,
    required this.odometerKm,
    this.vehicleType,
    this.purchaseDate,
    this.licenseExpiry,
    this.insuranceExpiry,
    this.notes,
    this.vin,
    this.chassisNumber,
    this.colour,
    this.checklist = const {},
    this.fuelType,
    this.weeklyRentAmount,
    this.photoData,
  });

  final int id;
  final String registration;
  final String make;
  final String model;
  final int year;
  final VehicleStatus status;
  final int? odometerKm;
  final String? vehicleType;
  final DateTime? purchaseDate;
  final DateTime? licenseExpiry;
  final DateTime? insuranceExpiry;
  final String? notes;
  final String? vin;
  final String? chassisNumber;
  final String? colour;
  final Map<String, bool> checklist;
  final String? fuelType;
  final double? weeklyRentAmount;
  final String? photoData;

  factory Vehicle.fromJson(Map<String, dynamic> json) {
    if (json['id'] is! int ||
        json['registration'] is! String ||
        json['make'] is! String ||
        json['model'] is! String ||
        json['year'] is! int ||
        json['status'] is! String ||
        (json['odometer_km'] != null && json['odometer_km'] is! int)) {
      throw const FormatException(
          'Fleet API returned an invalid vehicle record.');
    }
    return Vehicle(
      id: json['id']! as int,
      registration: json['registration']! as String,
      make: json['make']! as String,
      model: json['model']! as String,
      year: json['year']! as int,
      status: VehicleStatus.fromApi(json['status']! as String),
      odometerKm: json['odometer_km'] as int?,
      vehicleType: json['vehicle_type'] as String?,
      purchaseDate: json['purchase_date'] == null
          ? null
          : DateTime.parse(json['purchase_date'] as String),
      licenseExpiry: json['license_expiry'] == null
          ? null
          : DateTime.parse(json['license_expiry'] as String),
      insuranceExpiry: json['insurance_expiry'] == null
          ? null
          : DateTime.parse(json['insurance_expiry'] as String),
      notes: json['notes'] as String?,
      vin: json['vin'] as String?,
      chassisNumber: json['chassis_number'] as String?,
      colour: json['colour'] as String?,
      checklist: (json['checklist'] as Map<String, dynamic>?)
              ?.map((key, value) => MapEntry(key, value == true)) ??
          const {},
      fuelType: json['fuel_type'] as String?,
      weeklyRentAmount: json['weekly_rent_amount'] == null
          ? null
          : _parseAmount(json['weekly_rent_amount']),
      photoData: json['photo_data'] as String?,
    );
  }
}

class VehicleDraft {
  const VehicleDraft({
    required this.registration,
    required this.make,
    required this.model,
    required this.year,
    required this.status,
    this.odometerKm,
    this.vehicleType,
    this.purchaseDate,
    this.licenseExpiry,
    this.insuranceExpiry,
    this.notes,
    this.vin,
    this.chassisNumber,
    this.colour,
    this.checklist = const {},
    this.fuelType,
    this.weeklyRentAmount,
    this.photoData,
  });

  final String registration;
  final String make;
  final String model;
  final int year;
  final VehicleStatus status;
  final int? odometerKm;
  final String? vehicleType;
  final DateTime? purchaseDate;
  final DateTime? licenseExpiry;
  final DateTime? insuranceExpiry;
  final String? notes;
  final String? vin;
  final String? chassisNumber;
  final String? colour;
  final Map<String, bool> checklist;
  final String? fuelType;
  final double? weeklyRentAmount;
  final String? photoData;

  Map<String, Object?> toJson() => {
        'registration': registration,
        'make': make,
        'model': model,
        'year': year,
        'status': status.name,
        'odometer_km': odometerKm,
        'vehicle_type': vehicleType,
        'purchase_date': purchaseDate == null ? null : _dateOnly(purchaseDate!),
        'license_expiry':
            licenseExpiry == null ? null : _dateOnly(licenseExpiry!),
        'insurance_expiry':
            insuranceExpiry == null ? null : _dateOnly(insuranceExpiry!),
        'notes': notes,
        'vin': vin,
        'chassis_number': chassisNumber,
        'colour': colour,
        'checklist': checklist,
        'fuel_type': fuelType,
        'weekly_rent_amount': weeklyRentAmount?.toStringAsFixed(2),
        'photo_data': photoData,
      };
}

enum PaymentFrequency {
  weekly,
  monthly;

  String get label => this == PaymentFrequency.weekly ? 'Weekly' : 'Monthly';
}

class Driver {
  const Driver({
    required this.id,
    required this.name,
    required this.phone,
    required this.vehicleId,
    required this.vehicleRegistration,
    required this.paymentAmount,
    required this.paymentFrequency,
    required this.firstDueDate,
    this.identificationNumber,
    this.photoData,
    this.qualifications,
    this.nextOfKinName,
    this.nextOfKinPhone,
    this.nextOfKinIdNumber,
    this.idDocumentData,
    this.licenseDocumentData,
    this.agreementEndDate,
    this.isActive = true,
    this.licenseExpiry,
    this.dutyStatus = 'on_duty',
    this.joinedDate,
  });

  final int id;
  final String name;
  final String? phone;
  final int? vehicleId;
  final String? vehicleRegistration;
  final double paymentAmount;
  final PaymentFrequency paymentFrequency;
  final DateTime firstDueDate;
  final String? identificationNumber;
  final String? photoData;
  final String? qualifications;
  final String? nextOfKinName;
  final String? nextOfKinPhone;
  final String? nextOfKinIdNumber;
  final String? idDocumentData;
  final String? licenseDocumentData;
  final DateTime? agreementEndDate;
  final bool isActive;
  final DateTime? licenseExpiry;
  final String dutyStatus;
  final DateTime? joinedDate;

  factory Driver.fromJson(Map<String, dynamic> json) {
    final frequency = switch (json['payment_frequency']) {
      'weekly' => PaymentFrequency.weekly,
      'monthly' => PaymentFrequency.monthly,
      _ => throw const FormatException(
          'Fleet API returned an invalid payment frequency.'),
    };
    if (json['id'] is! int ||
        json['name'] is! String ||
        (json['phone'] != null && json['phone'] is! String) ||
        (json['vehicle_id'] != null && json['vehicle_id'] is! int) ||
        (json['vehicle_registration'] != null &&
            json['vehicle_registration'] is! String) ||
        json['first_due_date'] is! String) {
      throw const FormatException(
          'Fleet API returned an invalid driver record.');
    }
    return Driver(
      id: json['id']! as int,
      name: json['name']! as String,
      phone: json['phone'] as String?,
      vehicleId: json['vehicle_id'] as int?,
      vehicleRegistration: json['vehicle_registration'] as String?,
      paymentAmount: _parseAmount(json['payment_amount']),
      paymentFrequency: frequency,
      firstDueDate: DateTime.parse(json['first_due_date']! as String),
      identificationNumber: json['identification_number'] as String?,
      photoData: json['photo_data'] as String?,
      qualifications: json['qualifications'] as String?,
      nextOfKinName: json['next_of_kin_name'] as String?,
      nextOfKinPhone: json['next_of_kin_phone'] as String?,
      nextOfKinIdNumber: json['next_of_kin_id_number'] as String?,
      idDocumentData: json['id_document_data'] as String?,
      licenseDocumentData: json['license_document_data'] as String?,
      agreementEndDate: json['agreement_end_date'] == null
          ? null
          : DateTime.parse(json['agreement_end_date'] as String),
      isActive: json['is_active'] as bool? ?? true,
      licenseExpiry: json['license_expiry'] == null
          ? null
          : DateTime.parse(json['license_expiry'] as String),
      dutyStatus: json['duty_status'] as String? ?? 'on_duty',
      joinedDate: json['joined_date'] == null
          ? null
          : DateTime.parse(json['joined_date'] as String),
    );
  }
}

class DriverDraft {
  const DriverDraft({
    required this.name,
    required this.phone,
    required this.vehicleId,
    required this.paymentAmount,
    required this.paymentFrequency,
    required this.firstDueDate,
    this.identificationNumber,
    this.photoData,
    this.qualifications,
    this.nextOfKinName,
    this.nextOfKinPhone,
    this.nextOfKinIdNumber,
    this.idDocumentData,
    this.licenseDocumentData,
    this.agreementEndDate,
    this.licenseExpiry,
    this.dutyStatus = 'on_duty',
    this.joinedDate,
  });

  final String name;
  final String? phone;
  final int? vehicleId;
  final double paymentAmount;
  final PaymentFrequency paymentFrequency;
  final DateTime firstDueDate;
  final String? identificationNumber;
  final String? photoData;
  final String? qualifications;
  final String? nextOfKinName;
  final String? nextOfKinPhone;
  final String? nextOfKinIdNumber;
  final String? idDocumentData;
  final String? licenseDocumentData;
  final DateTime? agreementEndDate;
  final DateTime? licenseExpiry;
  final String dutyStatus;
  final DateTime? joinedDate;

  Map<String, Object?> toJson() => {
        'name': name,
        'phone': phone,
        'vehicle_id': vehicleId,
        'payment_amount': paymentAmount.toStringAsFixed(2),
        'payment_frequency': paymentFrequency.name,
        'first_due_date': _dateOnly(firstDueDate),
        'identification_number': identificationNumber,
        'photo_data': photoData,
        'qualifications': qualifications,
        'next_of_kin_name': nextOfKinName,
        'next_of_kin_phone': nextOfKinPhone,
        'next_of_kin_id_number': nextOfKinIdNumber,
        'id_document_data': idDocumentData,
        'license_document_data': licenseDocumentData,
        'agreement_end_date':
            agreementEndDate == null ? null : _dateOnly(agreementEndDate!),
        'license_expiry':
            licenseExpiry == null ? null : _dateOnly(licenseExpiry!),
        'duty_status': dutyStatus,
        'joined_date': joinedDate == null ? null : _dateOnly(joinedDate!),
      };
}

class DriverEditDraft {
  const DriverEditDraft({
    required this.name,
    required this.phone,
    required this.identificationNumber,
    required this.vehicleId,
    required this.paymentAmount,
    required this.paymentFrequency,
    required this.effectiveDate,
    this.agreementEndDate,
    this.photoData,
    this.qualifications,
    this.nextOfKinName,
    this.nextOfKinPhone,
    this.nextOfKinIdNumber,
    this.idDocumentData,
    this.licenseDocumentData,
    this.licenseExpiry,
    this.dutyStatus = 'on_duty',
    this.joinedDate,
  });

  final String name;
  final String? phone;
  final String? identificationNumber;
  final int vehicleId;
  final double paymentAmount;
  final PaymentFrequency paymentFrequency;
  final DateTime effectiveDate;
  final DateTime? agreementEndDate;
  final String? photoData;
  final String? qualifications;
  final String? nextOfKinName;
  final String? nextOfKinPhone;
  final String? nextOfKinIdNumber;
  final String? idDocumentData;
  final String? licenseDocumentData;
  final DateTime? licenseExpiry;
  final String dutyStatus;
  final DateTime? joinedDate;

  Map<String, Object?> toJson() => {
        'name': name,
        'phone': phone,
        'identification_number': identificationNumber,
        'vehicle_id': vehicleId,
        'payment_amount': paymentAmount.toStringAsFixed(2),
        'payment_frequency': paymentFrequency.name,
        'effective_date': _dateOnly(effectiveDate),
        'agreement_end_date':
            agreementEndDate == null ? null : _dateOnly(agreementEndDate!),
        'photo_data': photoData,
        'qualifications': qualifications,
        'next_of_kin_name': nextOfKinName,
        'next_of_kin_phone': nextOfKinPhone,
        'next_of_kin_id_number': nextOfKinIdNumber,
        'id_document_data': idDocumentData,
        'license_document_data': licenseDocumentData,
        'license_expiry':
            licenseExpiry == null ? null : _dateOnly(licenseExpiry!),
        'duty_status': dutyStatus,
        'joined_date': joinedDate == null ? null : _dateOnly(joinedDate!),
      };
}

enum PaymentStatus {
  upcoming,
  due,
  partiallyPaid,
  overdue,
  paid;

  String get label => switch (this) {
        PaymentStatus.upcoming => 'Upcoming',
        PaymentStatus.due => 'Due',
        PaymentStatus.partiallyPaid => 'Partially paid',
        PaymentStatus.overdue => 'Overdue',
        PaymentStatus.paid => 'Paid',
      };

  factory PaymentStatus.fromApi(String value) => switch (value) {
        'upcoming' => PaymentStatus.upcoming,
        'due' => PaymentStatus.due,
        'partially_paid' => PaymentStatus.partiallyPaid,
        'overdue' => PaymentStatus.overdue,
        'paid' => PaymentStatus.paid,
        _ => throw FormatException('Unknown payment status: $value'),
      };
}

class PaymentObligation {
  const PaymentObligation({
    required this.id,
    required this.driverId,
    required this.driverName,
    required this.vehicleRegistration,
    required this.dueDate,
    required this.expectedAmount,
    required this.amountReceived,
    required this.outstandingAmount,
    required this.status,
    required this.payments,
    this.vehicleId,
    this.isExcludedFromProjection = false,
  });

  final int id;
  final int? driverId;
  final String driverName;
  final String? vehicleRegistration;
  final DateTime dueDate;
  final double expectedAmount;
  final double amountReceived;
  final double outstandingAmount;
  final PaymentStatus status;
  final List<PaymentRecord> payments;
  final int? vehicleId;
  final bool isExcludedFromProjection;

  factory PaymentObligation.fromJson(Map<String, dynamic> json) {
    if (json['id'] is! int ||
        (json['driver_id'] != null && json['driver_id'] is! int) ||
        json['driver_name'] is! String ||
        (json['vehicle_registration'] != null &&
            json['vehicle_registration'] is! String) ||
        json['due_date'] is! String ||
        json['status'] is! String ||
        json['payments'] is! List) {
      throw const FormatException('Fleet API returned an invalid obligation.');
    }
    return PaymentObligation(
      id: json['id']! as int,
      driverId: json['driver_id'] as int?,
      driverName: json['driver_name']! as String,
      vehicleRegistration: json['vehicle_registration'] as String?,
      dueDate: DateTime.parse(json['due_date']! as String),
      expectedAmount: _parseAmount(json['expected_amount']),
      amountReceived: _parseAmount(json['amount_received']),
      outstandingAmount: _parseAmount(json['outstanding_amount']),
      status: PaymentStatus.fromApi(json['status']! as String),
      payments: (json['payments']! as List).map((item) {
        if (item is! Map<String, dynamic>) {
          throw const FormatException(
              'Fleet API returned an invalid payment record.');
        }
        return PaymentRecord.fromJson(item);
      }).toList(),
      vehicleId: json['vehicle_id'] as int?,
      isExcludedFromProjection:
          json['is_excluded_from_projection'] as bool? ?? false,
    );
  }
}

class PaymentRecord {
  const PaymentRecord({
    required this.id,
    required this.amountReceived,
    required this.paymentDate,
    required this.note,
    required this.confirmedAt,
    this.method = 'other',
    this.receiptReference,
    this.idempotencyKey,
  });

  final int id;
  final double amountReceived;
  final DateTime paymentDate;
  final String? note;
  final DateTime confirmedAt;
  final String method;
  final String? receiptReference;
  final String? idempotencyKey;

  factory PaymentRecord.fromJson(Map<String, dynamic> json) {
    if (json['id'] is! int ||
        json['payment_date'] is! String ||
        json['confirmed_at'] is! String ||
        (json['note'] != null && json['note'] is! String)) {
      throw const FormatException(
          'Fleet API returned an invalid payment record.');
    }
    return PaymentRecord(
      id: json['id']! as int,
      amountReceived: _parseAmount(json['amount_received']),
      paymentDate: DateTime.parse(json['payment_date']! as String),
      note: json['note'] as String?,
      confirmedAt: DateTime.parse(json['confirmed_at']! as String),
      method: json['method'] as String? ?? 'other',
      receiptReference: json['receipt_reference'] as String?,
      idempotencyKey: json['idempotency_key'] as String?,
    );
  }
}

class FleetExpense {
  const FleetExpense(
      {required this.id,
      required this.description,
      required this.category,
      required this.amount,
      required this.expenseDate,
      required this.vehicleId,
      required this.vehicleRegistration,
      this.driverId,
      this.driverName,
      required this.responsibleParty,
      required this.paymentStatus,
      this.note,
      this.receiptReference});
  final int id;
  final String description;
  final String category;
  final double amount;
  final DateTime expenseDate;
  final int? vehicleId;
  final String vehicleRegistration;
  final int? driverId;
  final String? driverName;
  final String responsibleParty;
  final String paymentStatus;
  final String? note;
  final String? receiptReference;
  factory FleetExpense.fromJson(Map<String, dynamic> json) => FleetExpense(
        id: json['id'] as int,
        description: json['description'] as String,
        category: json['category'] as String,
        amount: _parseAmount(json['amount']),
        expenseDate: DateTime.parse(json['expense_date'] as String),
        vehicleId: json['vehicle_id'] as int?,
        vehicleRegistration: json['vehicle_registration'] as String,
        driverId: json['driver_id'] as int?,
        driverName: json['driver_name'] as String?,
        responsibleParty: json['responsible_party'] as String,
        paymentStatus: json['payment_status'] as String,
        note: json['note'] as String?,
        receiptReference: json['receipt_reference'] as String?,
      );
}

class ExpenseDraft {
  const ExpenseDraft(
      {required this.description,
      required this.category,
      required this.amount,
      required this.expenseDate,
      required this.vehicleId,
      this.driverId,
      required this.responsibleParty,
      required this.paymentStatus,
      this.note,
      this.receiptReference});
  final String description;
  final String category;
  final double amount;
  final DateTime expenseDate;
  final int vehicleId;
  final int? driverId;
  final String responsibleParty;
  final String paymentStatus;
  final String? note;
  final String? receiptReference;
  Map<String, Object?> toJson() => {
        'description': description,
        'category': category,
        'amount': amount.toStringAsFixed(2),
        'expense_date': _dateOnly(expenseDate),
        'vehicle_id': vehicleId,
        'driver_id': driverId,
        'responsible_party': responsibleParty,
        'payment_status': paymentStatus,
        'note': note,
        'receipt_reference': receiptReference,
      };
}

class MaintenanceRecord {
  const MaintenanceRecord(
      {required this.id,
      required this.vehicleId,
      required this.vehicleRegistration,
      required this.category,
      required this.description,
      this.serviceDate,
      this.currentMileageKm,
      this.nextServiceMileageKm,
      this.nextServiceDate,
      this.estimatedCost,
      this.actualCost,
      required this.status,
      this.notes});
  final int id;
  final int? vehicleId;
  final String vehicleRegistration;
  final String category;
  final String description;
  final DateTime? serviceDate;
  final int? currentMileageKm;
  final int? nextServiceMileageKm;
  final DateTime? nextServiceDate;
  final double? estimatedCost;
  final double? actualCost;
  final String status;
  final String? notes;
  factory MaintenanceRecord.fromJson(Map<String, dynamic> json) =>
      MaintenanceRecord(
        id: json['id'] as int,
        vehicleId: json['vehicle_id'] as int?,
        vehicleRegistration: json['vehicle_registration'] as String,
        category: json['category'] as String,
        description: json['description'] as String,
        serviceDate: json['service_date'] == null
            ? null
            : DateTime.parse(json['service_date'] as String),
        currentMileageKm: json['current_mileage_km'] as int?,
        nextServiceMileageKm: json['next_service_mileage_km'] as int?,
        nextServiceDate: json['next_service_date'] == null
            ? null
            : DateTime.parse(json['next_service_date'] as String),
        estimatedCost: json['estimated_cost'] == null
            ? null
            : _parseAmount(json['estimated_cost']),
        actualCost: json['actual_cost'] == null
            ? null
            : _parseAmount(json['actual_cost']),
        status: json['status'] as String,
        notes: json['notes'] as String?,
      );
}

class MaintenanceDraft {
  const MaintenanceDraft(
      {required this.vehicleId,
      required this.category,
      required this.description,
      this.serviceDate,
      this.currentMileageKm,
      this.nextServiceMileageKm,
      this.nextServiceDate,
      this.estimatedCost,
      this.notes});
  final int vehicleId;
  final String category;
  final String description;
  final DateTime? serviceDate;
  final int? currentMileageKm;
  final int? nextServiceMileageKm;
  final DateTime? nextServiceDate;
  final double? estimatedCost;
  final String? notes;
  Map<String, Object?> toJson() => {
        'vehicle_id': vehicleId,
        'category': category,
        'description': description,
        'service_date': serviceDate == null ? null : _dateOnly(serviceDate!),
        'current_mileage_km': currentMileageKm,
        'next_service_mileage_km': nextServiceMileageKm,
        'next_service_date':
            nextServiceDate == null ? null : _dateOnly(nextServiceDate!),
        'estimated_cost': estimatedCost?.toStringAsFixed(2),
        'notes': notes,
      };
}

class VehicleDocument {
  const VehicleDocument(
      {required this.id,
      required this.vehicleId,
      required this.vehicleRegistration,
      required this.name,
      this.documentNumber,
      this.issueDate,
      this.expiryDate,
      this.fileReference});
  final int id;
  final int? vehicleId;
  final String vehicleRegistration;
  final String name;
  final String? documentNumber;
  final DateTime? issueDate;
  final DateTime? expiryDate;
  final String? fileReference;
  factory VehicleDocument.fromJson(Map<String, dynamic> json) =>
      VehicleDocument(
        id: json['id'] as int,
        vehicleId: json['vehicle_id'] as int?,
        vehicleRegistration: json['vehicle_registration'] as String,
        name: json['name'] as String,
        documentNumber: json['document_number'] as String?,
        issueDate: json['issue_date'] == null
            ? null
            : DateTime.parse(json['issue_date'] as String),
        expiryDate: json['expiry_date'] == null
            ? null
            : DateTime.parse(json['expiry_date'] as String),
        fileReference: json['file_reference'] as String?,
      );
}

class DocumentDraft {
  const DocumentDraft(
      {required this.vehicleId,
      required this.name,
      this.documentNumber,
      this.issueDate,
      this.expiryDate,
      this.fileReference});
  final int vehicleId;
  final String name;
  final String? documentNumber;
  final DateTime? issueDate;
  final DateTime? expiryDate;
  final String? fileReference;
  Map<String, Object?> toJson() => {
        'vehicle_id': vehicleId,
        'name': name,
        'document_number': documentNumber,
        'issue_date': issueDate == null ? null : _dateOnly(issueDate!),
        'expiry_date': expiryDate == null ? null : _dateOnly(expiryDate!),
        'file_reference': fileReference,
      };
}

class FleetReminder {
  const FleetReminder(
      {required this.id,
      required this.category,
      required this.title,
      required this.description,
      this.dueDate,
      this.dueMileageKm,
      required this.priority,
      required this.status,
      required this.isRead,
      this.vehicleId,
      this.vehicleRegistration,
      this.driverId,
      this.driverName,
      this.maintenanceId,
      this.documentId,
      this.obligationId});
  final int id;
  final String category;
  final String title;
  final String description;
  final DateTime? dueDate;
  final int? dueMileageKm;
  final String priority;
  final String status;
  final bool isRead;
  final int? vehicleId;
  final String? vehicleRegistration;
  final int? driverId;
  final String? driverName;
  final int? maintenanceId;
  final int? documentId;
  final int? obligationId;
  factory FleetReminder.fromJson(Map<String, dynamic> json) => FleetReminder(
        id: json['id'] as int,
        category: json['category'] as String,
        title: json['title'] as String,
        description: json['description'] as String,
        dueDate: json['due_date'] == null
            ? null
            : DateTime.parse(json['due_date'] as String),
        dueMileageKm: json['due_mileage_km'] as int?,
        priority: json['priority'] as String,
        status: json['status'] as String,
        isRead: json['is_read'] as bool,
        vehicleId: json['vehicle_id'] as int?,
        vehicleRegistration: json['vehicle_registration'] as String?,
        driverId: json['driver_id'] as int?,
        driverName: json['driver_name'] as String?,
        maintenanceId: json['maintenance_id'] as int?,
        documentId: json['document_id'] as int?,
        obligationId: json['obligation_id'] as int?,
      );
}

class ReminderDraft {
  const ReminderDraft(
      {required this.title,
      required this.description,
      this.dueDate,
      this.dueMileageKm,
      required this.priority,
      this.vehicleId,
      this.driverId});
  final String title;
  final String description;
  final DateTime? dueDate;
  final int? dueMileageKm;
  final String priority;
  final int? vehicleId;
  final int? driverId;
  Map<String, Object?> toJson() => {
        'category': 'custom',
        'title': title,
        'description': description,
        'due_date': dueDate == null ? null : _dateOnly(dueDate!),
        'due_mileage_km': dueMileageKm,
        'priority': priority,
        'vehicle_id': vehicleId,
        'driver_id': driverId,
      };
}

double _parseAmount(Object? value) {
  if (value is String) {
    final parsed = double.tryParse(value);
    if (parsed != null) return parsed;
  } else if (value is num) {
    return value.toDouble();
  }
  throw const FormatException('Fleet API returned an invalid amount.');
}

String _dateOnly(DateTime value) => '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';
