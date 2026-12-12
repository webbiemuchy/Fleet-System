class QueuedMutation {
  const QueuedMutation({
    required this.id,
    required this.key,
    required this.method,
    required this.path,
    required this.body,
    required this.localId,
    required this.state,
    this.error,
  });

  final int id;
  final String key;
  final String method;
  final String path;
  final Map<String, dynamic> body;
  final int? localId;
  final String state;
  final String? error;
}

abstract interface class FleetOfflineStoreContract {
  void setNamespace(String namespace);
  Future<void> saveResponse(String key, Object? value);
  Future<Object?> cachedResponse(String key);
  Future<Map<String, dynamic>?> cachedEntity(String collectionPath, int id);
  Future<int> enqueue({
    required String key,
    required String method,
    required String path,
    required Map<String, dynamic> body,
    int? localId,
  });
  Future<List<QueuedMutation>> mutations();
  Future<List<QueuedMutation>> conflicts();
  Future<void> discardConflicts();
  Future<int> pendingCount();
  Future<void> markConflict(int id, String message);
  Future<void> removeMutation(int id);
  Future<void> mapLocalId(int localId, int remoteId);
  Future<int?> remoteId(int localId);
  Future<String?> cachedVehicleRegistration(int id);
  Future<void> retryConflicts();
  Future<Object?> overlay(String collectionPath, Object? cached);
}
