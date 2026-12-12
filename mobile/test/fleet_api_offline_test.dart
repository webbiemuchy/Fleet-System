import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:fleetwise_mobile/services/fleet_api.dart';
import 'package:fleetwise_mobile/services/offline_store_contract.dart';

void main() {
  test('serves previously fetched vehicles when the API becomes unreachable',
      () async {
    var reachable = true;
    final api = FleetApi(
      baseUrl: 'http://fleet.test',
      client: MockClient((request) async {
        if (!reachable) throw http.ClientException('Network unavailable');
        return http.Response(jsonEncode([_vehicleJson(1)]), 200);
      }),
      offlineStore: _MemoryOfflineStore(),
    );
    addTearDown(api.dispose);

    expect((await api.fetchVehicles()).single.registration, 'TEST-1');
    reachable = false;
    await api.syncPending();

    expect(api.isOnline, isFalse);
    expect((await api.fetchVehicles()).single.registration, 'TEST-1');
  });

  test('creates a vehicle offline and syncs it without changing its status',
      () async {
    final store = _MemoryOfflineStore();
    final requests = <http.Request>[];
    final api = FleetApi(
      baseUrl: 'http://fleet.test',
      offlineStore: store,
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/v1/') {
          return http.Response('{"name":"MxM Fleet","version":"1.0"}', 200);
        }
        if (request.method == 'POST' &&
            request.url.path == '/api/v1/vehicles') {
          return http.Response(jsonEncode(_vehicleJson(42)), 201);
        }
        return http.Response('Not found', 404);
      }),
    );
    addTearDown(api.dispose);

    await api.setWorkOffline(true);
    final created = await api.createVehicle(_vehicleDraft());
    expect(created.id, isNegative);
    expect(created.status, VehicleStatus.active);
    expect(api.pendingCount, 1);

    await api.setWorkOffline(false);

    expect(api.isOnline, isTrue);
    expect(api.pendingCount, 0);
    expect(requests.map((request) => request.url.path),
        contains('/api/v1/vehicles'));
    expect(store.idMap[created.id], 42);
  });

  test('returns a complete cached vehicle after an offline update', () async {
    final api = FleetApi(
      baseUrl: 'http://fleet.test',
      offlineStore: _MemoryOfflineStore(),
      client: MockClient(
          (request) async => http.Response(jsonEncode([_vehicleJson(1)]), 200)),
    );
    addTearDown(api.dispose);
    await api.fetchVehicles();
    await api.setWorkOffline(true);

    final updated = await api.updateVehicle(
      1,
      VehicleDraft(
        registration: 'TEST-1',
        make: 'Toyota',
        model: 'Hilux',
        year: 2022,
        status: VehicleStatus.maintenance,
      ),
    );

    expect(updated.id, 1);
    expect(updated.status, VehicleStatus.maintenance);
    expect(api.pendingCount, 1);
  });

  test('syncs queued vehicle updates and deletes in order', () async {
    final requests = <http.Request>[];
    final store = _MemoryOfflineStore();
    final api = FleetApi(
      baseUrl: 'http://fleet.test',
      offlineStore: store,
      client: MockClient((request) async {
        requests.add(request);
        if (request.method == 'GET' && request.url.path == '/api/v1/vehicles') {
          return http.Response(jsonEncode([_vehicleJson(1)]), 200);
        }
        if (request.url.path == '/api/v1/') {
          return http.Response('{"name":"MxM Fleet","version":"1.0"}', 200);
        }
        if (request.method == 'PATCH' &&
            request.url.path == '/api/v1/vehicles/1') {
          return http.Response(
              jsonEncode({..._vehicleJson(1), 'status': 'maintenance'}), 200);
        }
        if (request.method == 'DELETE' &&
            request.url.path == '/api/v1/vehicles/1') {
          return http.Response('', 204);
        }
        return http.Response('Not found', 404);
      }),
    );
    addTearDown(api.dispose);
    await api.fetchVehicles();
    await api.setWorkOffline(true);

    await api.updateVehicle(
      1,
      VehicleDraft(
        registration: 'TEST-1',
        make: 'Toyota',
        model: 'Hilux',
        year: 2022,
        status: VehicleStatus.maintenance,
      ),
    );
    await api.deleteVehicle(1);
    expect(api.pendingCount, 2);

    await api.setWorkOffline(false);

    expect(api.isOnline, isTrue);
    expect(api.pendingCount, 0);
    expect(
      requests
          .where((request) => request.method != 'GET')
          .map((request) => request.method)
          .toList(),
      ['PATCH', 'DELETE'],
    );
  });

  test('reports expired authentication as reachable and keeps queued work',
      () async {
    final store = _MemoryOfflineStore();
    await store.enqueue(
      key: 'queued-vehicle',
      method: 'POST',
      path: '/api/v1/vehicles',
      body: _vehicleDraft().toJson(),
      localId: -7,
    );
    final api = FleetApi(
      baseUrl: 'http://fleet.test',
      offlineStore: store,
      client: MockClient((_) async => http.Response(
          '{"detail":"Your session has expired. Sign in again."}', 401)),
    );
    addTearDown(api.dispose);

    await api.syncPending();

    expect(api.isOnline, isTrue);
    expect(api.sessionExpired, isTrue);
    expect(api.pendingCount, 1);
    expect(api.syncError, contains('session has expired'));
    expect((await store.mutations()).single.state, 'pending');
  });

  test('keeps server errors online and leaves queued changes for retry',
      () async {
    final store = _MemoryOfflineStore();
    await store.enqueue(
      key: 'queued-vehicle',
      method: 'POST',
      path: '/api/v1/vehicles',
      body: _vehicleDraft().toJson(),
      localId: -7,
    );
    final api = FleetApi(
      baseUrl: 'http://fleet.test',
      offlineStore: store,
      client: MockClient((request) async {
        if (request.url.path == '/api/v1/') {
          return http.Response('{"name":"MxM Fleet","version":"1.0"}', 200);
        }
        return http.Response('{"detail":"Database unavailable"}', 503);
      }),
    );
    addTearDown(api.dispose);

    await api.syncPending();

    expect(api.isOnline, isTrue);
    expect(api.pendingCount, 1);
    expect(api.syncError, 'Database unavailable');
    expect((await store.mutations()).single.state, 'pending');
  });
}

VehicleDraft _vehicleDraft() => VehicleDraft(
      registration: 'TEST-1',
      make: 'Toyota',
      model: 'Hilux',
      year: 2022,
      status: VehicleStatus.active,
    );

Map<String, dynamic> _vehicleJson(int id) => {
      'id': id,
      'registration': 'TEST-1',
      'make': 'Toyota',
      'model': 'Hilux',
      'year': 2022,
      'status': 'active',
      'odometer_km': null,
      'checklist': <String, bool>{},
    };

class _MemoryOfflineStore implements FleetOfflineStoreContract {
  final Map<String, Object?> cache = {};
  final List<QueuedMutation> queue = [];
  final Map<int, int> idMap = {};
  var _nextId = 1;

  @override
  void setNamespace(String namespace) {}

  @override
  Future<void> saveResponse(String key, Object? value) async {
    cache[key] = value;
  }

  @override
  Future<Object?> cachedResponse(String key) async => cache[key];

  @override
  Future<Map<String, dynamic>?> cachedEntity(
      String collectionPath, int id) async {
    for (final entry in cache.entries) {
      if (Uri.parse(entry.key).path != collectionPath) continue;
      final payload = entry.value;
      if (payload is List) {
        for (final item in payload) {
          if (item is Map && item['id'] == id) {
            return Map<String, dynamic>.from(item);
          }
        }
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
    final existing = queue.where((item) => item.key == key);
    if (existing.isNotEmpty) return existing.first.id;
    final id = _nextId++;
    queue.add(QueuedMutation(
      id: id,
      key: key,
      method: method,
      path: path,
      body: body,
      localId: localId,
      state: 'pending',
    ));
    return id;
  }

  @override
  Future<List<QueuedMutation>> mutations() async => List.of(queue);

  @override
  Future<List<QueuedMutation>> conflicts() async =>
      queue.where((item) => item.state == 'conflict').toList();

  @override
  Future<void> discardConflicts() async =>
      queue.removeWhere((item) => item.state == 'conflict');

  @override
  Future<int> pendingCount() async =>
      queue.where((item) => item.state != 'synced').length;

  @override
  Future<void> markConflict(int id, String message) async {
    final index = queue.indexWhere((item) => item.id == id);
    if (index >= 0) {
      final item = queue[index];
      queue[index] = QueuedMutation(
        id: item.id,
        key: item.key,
        method: item.method,
        path: item.path,
        body: item.body,
        localId: item.localId,
        state: 'conflict',
        error: message,
      );
    }
  }

  @override
  Future<void> removeMutation(int id) async =>
      queue.removeWhere((item) => item.id == id);

  @override
  Future<void> mapLocalId(int localId, int remoteId) async {
    idMap[localId] = remoteId;
  }

  @override
  Future<int?> remoteId(int localId) async => idMap[localId];

  @override
  Future<String?> cachedVehicleRegistration(int id) async => null;

  @override
  Future<void> retryConflicts() async {
    for (var index = 0; index < queue.length; index++) {
      final item = queue[index];
      if (item.state == 'conflict') {
        queue[index] = QueuedMutation(
          id: item.id,
          key: item.key,
          method: item.method,
          path: item.path,
          body: item.body,
          localId: item.localId,
          state: 'pending',
        );
      }
    }
  }

  @override
  Future<Object?> overlay(String collectionPath, Object? cached) async =>
      cached;
}
