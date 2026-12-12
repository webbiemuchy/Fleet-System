import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'offline_store_contract.dart';

class FleetOfflineStore implements FleetOfflineStoreContract {
  FleetOfflineStore._();

  static final FleetOfflineStore instance = FleetOfflineStore._();
  final Map<String, Future<Database>> _databases = {};
  String _namespace = 'signed-out';

  @override
  void setNamespace(String namespace) {
    _namespace = namespace.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
  }

  Future<Database> get database async {
    return _databases.putIfAbsent(_namespace, () async {
      final root = await getDatabasesPath();
      return openDatabase(
        p.join(root, 'mxm_fleet_offline_$_namespace.db'),
        version: 1,
        onCreate: (db, _) async {
          await db.execute(
              'CREATE TABLE response_cache (cache_key TEXT PRIMARY KEY, payload TEXT NOT NULL, saved_at TEXT NOT NULL)');
          await db.execute(
              'CREATE TABLE mutation_queue (id INTEGER PRIMARY KEY AUTOINCREMENT, mutation_key TEXT UNIQUE NOT NULL, method TEXT NOT NULL, path TEXT NOT NULL, body TEXT NOT NULL, local_id INTEGER, state TEXT NOT NULL DEFAULT \'pending\', error TEXT, created_at TEXT NOT NULL)');
          await db.execute(
              'CREATE TABLE id_map (local_id INTEGER PRIMARY KEY, remote_id INTEGER NOT NULL)');
        },
      );
    });
  }

  @override
  Future<void> saveResponse(String key, Object? value) async {
    final db = await database;
    await db.insert(
        'response_cache',
        {
          'cache_key': key,
          'payload': jsonEncode(value),
          'saved_at': DateTime.now().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<Object?> cachedResponse(String key) async {
    final db = await database;
    final rows = await db.query('response_cache',
        where: 'cache_key = ?', whereArgs: [key], limit: 1);
    if (rows.isEmpty) return null;
    return jsonDecode(rows.single['payload']! as String);
  }

  @override
  Future<Map<String, dynamic>?> cachedEntity(
      String collectionPath, int id) async {
    final db = await database;
    final rows = await db.query('response_cache');
    for (final row in rows) {
      final key = Uri.tryParse(row['cache_key']! as String);
      if (key?.path != collectionPath) continue;
      final payload = jsonDecode(row['payload']! as String);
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
  Future<int> enqueue(
      {required String key,
      required String method,
      required String path,
      required Map<String, dynamic> body,
      int? localId}) async {
    final db = await database;
    return db.insert(
        'mutation_queue',
        {
          'mutation_key': key,
          'method': method,
          'path': path,
          'body': jsonEncode(body),
          'local_id': localId,
          'state': 'pending',
          'created_at': DateTime.now().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  @override
  Future<List<QueuedMutation>> mutations() async {
    final db = await database;
    final rows = await db.query('mutation_queue', orderBy: 'id');
    return rows
        .map((row) => QueuedMutation(
              id: row['id']! as int,
              key: row['mutation_key']! as String,
              method: row['method']! as String,
              path: row['path']! as String,
              body: Map<String, dynamic>.from(
                  jsonDecode(row['body']! as String) as Map),
              localId: row['local_id'] as int?,
              state: row['state']! as String,
              error: row['error'] as String?,
            ))
        .toList();
  }

  @override
  Future<List<QueuedMutation>> conflicts() async =>
      (await mutations()).where((item) => item.state == 'conflict').toList();

  @override
  Future<void> discardConflicts() async {
    final db = await database;
    await db.delete('mutation_queue', where: "state = 'conflict'");
  }

  @override
  Future<int> pendingCount() async {
    final db = await database;
    return Sqflite.firstIntValue(await db.rawQuery(
            "SELECT COUNT(*) FROM mutation_queue WHERE state != 'synced'")) ??
        0;
  }

  @override
  Future<void> markConflict(int id, String message) async {
    final db = await database;
    await db.update('mutation_queue', {'state': 'conflict', 'error': message},
        where: 'id = ?', whereArgs: [id]);
  }

  @override
  Future<void> removeMutation(int id) async {
    final db = await database;
    await db.delete('mutation_queue', where: 'id = ?', whereArgs: [id]);
  }

  @override
  Future<void> mapLocalId(int localId, int remoteId) async {
    final db = await database;
    await db.insert('id_map', {'local_id': localId, 'remote_id': remoteId},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<int?> remoteId(int localId) async {
    final db = await database;
    final rows = await db.query('id_map',
        where: 'local_id = ?', whereArgs: [localId], limit: 1);
    return rows.isEmpty ? null : rows.single['remote_id'] as int?;
  }

  @override
  Future<String?> cachedVehicleRegistration(int id) async {
    final db = await database;
    final rows = await db.query('response_cache',
        where: 'cache_key LIKE ?', whereArgs: ['%/api/v1/vehicles%']);
    for (final row in rows) {
      final payload = jsonDecode(row['payload']! as String);
      if (payload is List) {
        for (final vehicle in payload) {
          if (vehicle is Map && vehicle['id'] == id) {
            return vehicle['registration'] as String?;
          }
        }
      }
    }
    return null;
  }

  @override
  Future<void> retryConflicts() async {
    final db = await database;
    await db.update('mutation_queue', {'state': 'pending', 'error': null},
        where: "state = 'conflict'");
  }

  @override
  Future<Object?> overlay(String collectionPath, Object? cached) async {
    if (cached is! List) return cached;
    final result =
        cached.map((item) => Map<String, dynamic>.from(item as Map)).toList();
    final path = collectionPath.split('?').first;
    for (final mutation in await mutations()) {
      final mutationPath = mutation.path.split('?').first;
      final segments =
          mutationPath.split('/').where((s) => s.isNotEmpty).toList();
      if (mutation.method == 'POST' &&
          mutationPath == '/api/v1/reminders/bulk-cleanup' &&
          path == '/api/v1/reminders') {
        final ids = (mutation.body['ids'] as List? ?? const [])
            .whereType<int>()
            .toSet();
        for (final item
            in result.where((item) => ids.contains(item['id'])).toList()) {
          if (item['category'] == 'custom') {
            result.remove(item);
          } else {
            item['status'] = 'dismissed';
            item['is_read'] = true;
          }
        }
      }
      if (mutation.method == 'POST' &&
          mutationPath == '/api/v1/payments' &&
          path == '/api/v1/payments') {
        final obligationId = mutation.body['obligation_id'];
        final index = result.indexWhere((item) => item['id'] == obligationId);
        if (index >= 0) {
          final obligation = result[index];
          final amount =
              double.tryParse('${mutation.body['amount_received']}') ?? 0;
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
                  .map((item) => Map<String, dynamic>.from(item as Map)));
          history.add({
            'id': mutation.localId ?? -mutation.id,
            'amount_received': amount,
            'payment_date': mutation.body['payment_date'],
            'note': mutation.body['note'],
            'method': mutation.body['method'] ?? 'other',
            'confirmed_at': DateTime.now().toIso8601String(),
            'receipt_reference': null,
            'idempotency_key': mutation.body['idempotency_key'] ?? mutation.key,
          });
          obligation['payments'] = history;
        }
        continue;
      }
      if (mutation.method == 'POST' && mutationPath == path) {
        final item = {
          ...mutation.body,
          'id': mutation.localId ?? -mutation.id,
        };
        if (path == '/api/v1/reminders') {
          item['is_read'] = false;
          item['status'] ??= 'upcoming';
        }
        result.add(item);
      } else if (mutation.method == 'POST' &&
          path == '/api/v1/drivers' &&
          segments.length == 5 &&
          segments[4] == 'assignments') {
        final driverId = int.tryParse(segments[3]);
        final vehicleId = mutation.body['vehicle_id'];
        final index = result.indexWhere((item) => item['id'] == driverId);
        if (index >= 0 && vehicleId is int) {
          result[index]['vehicle_id'] = vehicleId;
          result[index]['vehicle_registration'] =
              await cachedVehicleRegistration(vehicleId);
        }
      } else if (mutation.method == 'POST' &&
          path == '/api/v1/drivers' &&
          segments.length == 5 &&
          segments[4] == 'agreements') {
        final driverId = int.tryParse(segments[3]);
        final index = result.indexWhere((item) => item['id'] == driverId);
        if (index >= 0) {
          result[index]['payment_amount'] = mutation.body['payment_amount'];
          result[index]['payment_frequency'] =
              mutation.body['payment_frequency'];
          result[index]['first_due_date'] = mutation.body['effective_date'];
          result[index]['agreement_end_date'] =
              mutation.body['agreement_end_date'];
        }
      } else if ((mutation.method == 'PATCH' || mutation.method == 'PUT') &&
          segments.length > 1 &&
          mutationPath.startsWith('$path/')) {
        final id = _recordId(mutationPath);
        if (id != null) {
          final index = result.indexWhere((item) => item['id'] == id);
          if (index >= 0) {
            final changes = Map<String, dynamic>.from(mutation.body);
            if (changes.containsKey('effective_date')) {
              changes['first_due_date'] = changes.remove('effective_date');
            }
            result[index] = {...result[index], ...changes};
          }
        }
      } else if (mutation.method == 'DELETE' &&
          segments.length > 1 &&
          mutationPath.startsWith('$path/')) {
        final id = _recordId(mutationPath);
        if (id != null) result.removeWhere((item) => item['id'] == id);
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
