import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/id_generator.dart';

/// Estado observable del motor de sincronización offline-first.
enum SyncStatusKind {
  idle,
  syncing,
  pending,
  error,
}

class SyncState {
  final SyncStatusKind status;
  final int pendingCount;
  final String? lastError;
  final DateTime? lastSyncedAt;

  const SyncState({
    required this.status,
    this.pendingCount = 0,
    this.lastError,
    this.lastSyncedAt,
  });

  factory SyncState.initial() => const SyncState(status: SyncStatusKind.idle);
}

/// Operación encolada para sincronización eventual con Cloud Firestore.
class SyncOperation {
  final String id;
  final String entityType; // profile, bookmark, passage, history, highlight, note
  final String entityId;
  final String operation; // upsert, delete
  final Map<String, dynamic> payload;
  final int retryCount;
  final String? lastError;
  final DateTime createdAt;
  final DateTime updatedAt;

  const SyncOperation({
    required this.id,
    required this.entityType,
    required this.entityId,
    required this.operation,
    required this.payload,
    this.retryCount = 0,
    this.lastError,
    required this.createdAt,
    required this.updatedAt,
  });

  SyncOperation copyWith({
    String? operation,
    Map<String, dynamic>? payload,
    int? retryCount,
    String? lastError,
    DateTime? updatedAt,
  }) {
    return SyncOperation(
      id: id,
      entityType: entityType,
      entityId: entityId,
      operation: operation ?? this.operation,
      payload: payload ?? this.payload,
      retryCount: retryCount ?? this.retryCount,
      lastError: lastError,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'entity_type': entityType,
        'entity_id': entityId,
        'operation': operation,
        'payload': payload,
        'retry_count': retryCount,
        'last_error': lastError,
        'created_at': createdAt.toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
      };

  factory SyncOperation.fromMap(Map<String, dynamic> map) {
    final rawPayload = map['payload'];
    final payload = rawPayload is String
        ? (jsonDecode(rawPayload) as Map<String, dynamic>)
        : Map<String, dynamic>.from(rawPayload as Map? ?? {});
    return SyncOperation(
      id: map['id'] as String? ?? IdGenerator.uuidV4(),
      entityType: map['entity_type'] as String? ?? 'unknown',
      entityId: map['entity_id'] as String? ?? '',
      operation: map['operation'] as String? ?? 'upsert',
      payload: payload,
      retryCount: map['retry_count'] as int? ?? 0,
      lastError: map['last_error'] as String?,
      createdAt: DateTime.tryParse(map['created_at'] as String? ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse(map['updated_at'] as String? ?? '') ??
          DateTime.now(),
    );
  }
}

/// Cola persistente de operaciones pendientes compatible con Web y Nativo.
/// Deduplica por (entityType, entityId), controla reintentos y registra errores.
class SyncQueueService {
  static final SyncQueueService instance = SyncQueueService._();
  SyncQueueService._();

  static const String _prefsKey = 'verbum_sync_queue_v2';
  static const int maxRetries = 5;

  final ValueNotifier<SyncState> state = ValueNotifier(SyncState.initial());
  bool _isFlushing = false;

  Future<List<SyncOperation>> loadQueue() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawList = prefs.getStringList(_prefsKey) ?? [];
      return rawList
          .map((item) =>
              SyncOperation.fromMap(jsonDecode(item) as Map<String, dynamic>))
          .toList();
    } catch (e) {
      debugPrint('SyncQueueService loadQueue error: $e');
      return [];
    }
  }

  Future<void> _saveQueue(List<SyncOperation> ops) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = ops.map((op) => jsonEncode(op.toMap())).toList();
    await prefs.setStringList(_prefsKey, encoded);
  }

  /// Encola una operación asegurando deduplicación por (entityType, entityId).
  /// Si ya existía una operación para la misma entidad, la reemplaza con la más reciente
  /// (Last-Write-Wins local; por ejemplo, delete reemplaza a upsert pendiente).
  Future<void> enqueue({
    required String entityType,
    required String entityId,
    required String operation,
    required Map<String, dynamic> payload,
    String? errorMessage,
  }) async {
    final queue = await loadQueue();
    final now = DateTime.now();

    final existingIdx = queue.indexWhere(
      (op) => op.entityType == entityType && op.entityId == entityId,
    );

    if (existingIdx >= 0) {
      queue[existingIdx] = queue[existingIdx].copyWith(
        operation: operation,
        payload: payload,
        lastError: errorMessage,
        updatedAt: now,
      );
    } else {
      queue.add(
        SyncOperation(
          id: IdGenerator.uuidV4(),
          entityType: entityType,
          entityId: entityId,
          operation: operation,
          payload: payload,
          lastError: errorMessage,
          createdAt: now,
          updatedAt: now,
        ),
      );
    }

    await _saveQueue(queue);
    state.value = SyncState(
      status: errorMessage != null
          ? SyncStatusKind.error
          : SyncStatusKind.pending,
      pendingCount: queue.length,
      lastError: errorMessage,
      lastSyncedAt: state.value.lastSyncedAt,
    );
  }

  /// Procesa la cola pendiente usando un ejecutor inyectado (facilita pruebas unitarias).
  Future<int> flush(Future<void> Function(SyncOperation op) executor) async {
    if (_isFlushing) return 0;
    _isFlushing = true;

    int processed = 0;
    try {
      final queue = await loadQueue();
      if (queue.isEmpty) {
        state.value = SyncState(
          status: SyncStatusKind.idle,
          pendingCount: 0,
          lastSyncedAt: DateTime.now(),
        );
        return 0;
      }

      state.value = SyncState(
        status: SyncStatusKind.syncing,
        pendingCount: queue.length,
        lastSyncedAt: state.value.lastSyncedAt,
      );

      final remaining = <SyncOperation>[];
      String? lastError;

      for (final op in queue) {
        if (op.retryCount >= maxRetries) {
          remaining.add(op);
          lastError = op.lastError ?? 'Máximo de reintentos alcanzado';
          continue;
        }
        try {
          await executor(op);
          processed++;
        } catch (e) {
          lastError = e.toString();
          remaining.add(
            op.copyWith(
              retryCount: op.retryCount + 1,
              lastError: lastError,
              updatedAt: DateTime.now(),
            ),
          );
        }
      }

      await _saveQueue(remaining);
      state.value = SyncState(
        status: remaining.isEmpty
            ? SyncStatusKind.idle
            : (lastError != null
                ? SyncStatusKind.error
                : SyncStatusKind.pending),
        pendingCount: remaining.length,
        lastError: lastError,
        lastSyncedAt:
            remaining.isEmpty ? DateTime.now() : state.value.lastSyncedAt,
      );
    } finally {
      _isFlushing = false;
    }

    return processed;
  }

  /// Limpia la cola (por ejemplo, al cerrar sesión).
  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefsKey);
    state.value = SyncState.initial();
  }
}
