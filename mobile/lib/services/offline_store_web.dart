import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'offline_store_contract.dart';

/// Browser implementation of the offline cache and mutation queue.
/// SharedPreferences uses localStorage on web, so queued changes survive reloads.
class FleetOfflineStore implements FleetOfflineStoreContract {
  FleetOfflineStore._();
  static final FleetOfflineStore instance = FleetOfflineStore._();
  static const _cacheKey = 'mxm_web_response_cache';
  static const _queueKey = 'mxm_web_mutation_queue';
  static const _idMapKey = 'mxm_web_id_map';
  String _namespace = 'signed-out';

  @override
  void setNamespace(String namespace) {
    _namespace = namespace.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
  }

  String _key(String key) => '${key}_$_namespace';

  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  Future<Map<String, dynamic>> _jsonMap(String key) async {
    final value = (await _prefs).getString(key);
    if (value == null) return {};
    return Map<String, dynamic>.from(jsonDecode(value) as Map);
  }

  Future<void> _writeMap(String key, Map<String, dynamic> value) async =>
      (await _prefs).setString(key, jsonEncode(value));

  Future<List<Map<String, dynamic>>> _queue() async {
    final value = (await _prefs).getString(_key(_queueKey));
    if (value == null) return [];
    return (jsonDecode(value) as List)
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList();
  }

  Future<void> _saveQueue(List<Map<String, dynamic>> queue) async =>
      (await _prefs).setString(_key(_queueKey), jsonEncode(queue));

  @override
  Future<void> saveResponse(String key, Object? value) async {
    final cache = await _jsonMap(_key(_cacheKey));
    cache[key] = value;
    await _writeMap(_key(_cacheKey), cache);
  }

  @override
  Future<Object?> cachedResponse(String key) async =>
      (await _jsonMap(_key(_cacheKey)))[key];

  @override
  Future<Map<String, dynamic>?> cachedEntity(
      String collectionPath, int id) async {
    final cache = await _jsonMap(_key(_cacheKey));
    for (final entry in cache.entries) {
      if (Uri.tryParse(entry.key)?.path != collectionPath) continue;
      final payload = entry.value;
      if (payload is List) {
        for (final item in payload) {
          if (item is Map && item['id'] == id) {
            return Map<String, dynamic>.from(item);
          }
        }
      } else if (payload is Map && payload['id'] == id) {
        return Map<String, dynamic>.from(payload);
      }
    }
    return null;
  }

  @override
  Future<int> enqueue({
    required String key,
    required String method,
    required String path,
    required Map<String, dynamic> body,
    int? localId,
  }) async {
    final queue = await _queue();
    final found = queue.where((item) => item['key'] == key).firstOrNull;
    if (found != null) return found['id'] as int;
    final prefs = await _prefs;
    final id = (prefs.getInt('mxm_web_queue_sequence') ?? 0) + 1;
    await prefs.setInt('mxm_web_queue_sequence', id);
    queue.add({
      'id': id,
      'key': key,
      'method': method,
      'path': path,
      'body': body,
      'local_id': localId,
      'state': 'pending',
      'error': null,
    });
    await _saveQueue(queue);
    return id;
  }

  @override
  Future<List<QueuedMutation>> mutations() async => (await _queue())
      .map((item) => QueuedMutation(
            id: item['id'] as int,
            key: item['key'] as String,
            method: item['method'] as String,
            path: item['path'] as String,
            body: Map<String, dynamic>.from(item['body'] as Map),
            localId: item['local_id'] as int?,
            state: item['state'] as String,
            error: item['error'] as String?,
          ))
      .toList();

  @override
  Future<List<QueuedMutation>> conflicts() async =>
      (await mutations()).where((item) => item.state == 'conflict').toList();

  @override
  Future<void> discardConflicts() async => _saveQueue(
      (await _queue()).where((item) => item['state'] != 'conflict').toList());

  @override
  Future<int> pendingCount() async =>
      (await _queue()).where((item) => item['state'] != 'synced').length;

  @override
  Future<void> markConflict(int id, String message) async {
    final queue = await _queue();
    for (final item in queue.where((item) => item['id'] == id)) {
      item['state'] = 'conflict';
      item['error'] = message;
    }
    await _saveQueue(queue);
  }

  @override
  Future<void> removeMutation(int id) async =>
      _saveQueue((await _queue()).where((item) => item['id'] != id).toList());

  @override
  Future<void> mapLocalId(int localId, int remoteId) async {
    final ids = await _jsonMap(_key(_idMapKey));
    ids['$localId'] = remoteId;
    await _writeMap(_key(_idMapKey), ids);
  }

  @override
  Future<int?> remoteId(int localId) async =>
      (await _jsonMap(_key(_idMapKey)))['$localId'] as int?;

  @override
  Future<String?> cachedVehicleRegistration(int id) async {
    final cache = await _jsonMap(_key(_cacheKey));
    for (final payload in cache.values) {
      if (payload is List) {
        for (final row in payload) {
          if (row is Map && row['id'] == id) {
            return row['registration'] as String?;
          }
        }
      }
    }
    return null;
  }

  @override
  Future<void> retryConflicts() async {
    final queue = await _queue();
    for (final item in queue.where((item) => item['state'] == 'conflict')) {
      item['state'] = 'pending';
      item['error'] = null;
    }
    await _saveQueue(queue);
  }

  @override
  Future<Object?> overlay(String collectionPath, Object? cached) async {
    if (cached is! List) return cached;
    final result =
        cached.map((item) => Map<String, dynamic>.from(item as Map)).toList();
    final path = collectionPath.split('?').first;
    for (final item in await mutations()) {
      final segments =
          item.path.split('/').where((part) => part.isNotEmpty).toList();
      if (item.method == 'POST' &&
          item.path == '/api/v1/payments' &&
          path == '/api/v1/payments') {
        final obligationId = item.body['obligation_id'];
        final index = result.indexWhere((row) => row['id'] == obligationId);
        if (index >= 0) {
          final obligation = result[index];
          final amount =
              double.tryParse('${item.body['amount_received']}') ?? 0;
          final received =
              double.tryParse('${obligation['amount_received']}') ?? 0;
          final expected =
              double.tryParse('${obligation['expected_amount']}') ?? 0;
          final total = received + amount;
          final outstanding = (expected - total).clamp(0, expected).toDouble();
          final dueDate = DateTime.tryParse('${obligation['due_date']}');
          final now = DateTime.now();
          final today = DateTime(now.year, now.month, now.day);
          obligation['amount_received'] = total;
          obligation['outstanding_amount'] = outstanding;
          obligation['status'] = outstanding <= 0
              ? 'paid'
              : total > 0
                  ? 'partially_paid'
                  : dueDate == null || dueDate.isAfter(today)
                      ? 'upcoming'
                      : dueDate.isAtSameMomentAs(today)
                          ? 'due'
                          : 'overdue';
          final history = List<Map<String, dynamic>>.from(
              (obligation['payments'] as List? ?? const [])
                  .map((payment) => Map<String, dynamic>.from(payment as Map)));
          history.add({
            'id': item.localId ?? -item.id,
            'amount_received': amount,
            'payment_date': item.body['payment_date'],
            'note': item.body['note'],
            'method': item.body['method'] ?? 'other',
            'confirmed_at': DateTime.now().toIso8601String(),
            'receipt_reference': null,
            'idempotency_key': item.body['idempotency_key'] ?? item.key,
          });
          obligation['payments'] = history;
        }
        continue;
      }
      if (item.method == 'POST' && item.path == path) {
        result.add({...item.body, 'id': item.localId ?? -item.id});
      } else if ((item.method == 'PATCH' || item.method == 'PUT') &&
          segments.length > 1 &&
          item.path.startsWith('$path/')) {
        final id = _recordId(item.path);
        final index = result.indexWhere((row) => row['id'] == id);
        if (index >= 0) result[index] = {...result[index], ...item.body};
      } else if (item.method == 'DELETE' &&
          segments.length > 1 &&
          item.path.startsWith('$path/')) {
        final id = _recordId(item.path);
        if (id != null) result.removeWhere((row) => row['id'] == id);
      }
    }
    return result;
  }
}

int? _recordId(String path) {
  final segments = path.split('/').where((part) => part.isNotEmpty).toList();
  for (final segment in segments.skip(3)) {
    final id = int.tryParse(segment);
    if (id != null) return id;
  }
  return null;
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
