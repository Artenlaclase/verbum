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
  final int deadLetterCount;
  final String? lastError;
  final DateTime? lastSyncedAt;

  const SyncState({
    required this.status,
    this.pendingCount = 0,
    this.deadLetterCount = 0,
    this.lastError,
    this.lastSyncedAt,
  });

  factory SyncState.initial() => const SyncState(status: SyncStatusKind.idle);
}

/// Operación encolada para sincronización eventual con Cloud Firestore.
class SyncOperation {
  final String id;
  final String uid;
  final String entityType; // profile, bookmark, passage, history, highlight, note
  final String entityId;
  final String operation; // upsert, delete
  final Map<String, dynamic> payload;
  final int retryCount;
  final bool isDeadLetter;
  final String? lastError;
  final DateTime createdAt;
  final DateTime updatedAt;

  const SyncOperation({
    required this.id,
    this.uid = 'default',
    required this.entityType,
    required this.entityId,
    required this.operation,
    required this.payload,
    this.retryCount = 0,
    this.isDeadLetter = false,
    this.lastError,
    required this.createdAt,
    required this.updatedAt,
  });

  SyncOperation copyWith({
    String? operation,
    Map<String, dynamic>? payload,
    int? retryCount,
    bool? isDeadLetter,
    String? lastError,
    DateTime? updatedAt,
  }) {
    return SyncOperation(
      id: id,
      uid: uid,
      entityType: entityType,
      entityId: entityId,
      operation: operation ?? this.operation,
      payload: payload ?? this.payload,
      retryCount: retryCount ?? this.retryCount,
      isDeadLetter: isDeadLetter ?? this.isDeadLetter,
      lastError: lastError,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'uid': uid,
        'entity_type': entityType,
        'entity_id': entityId,
        'operation': operation,
        'payload': payload,
        'retry_count': retryCount,
        'is_dead_letter': isDeadLetter,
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
      uid: map['uid'] as String? ?? 'default',
      entityType: map['entity_type'] as String? ?? 'unknown',
      entityId: map['entity_id'] as String? ?? '',
      operation: map['operation'] as String? ?? 'upsert',
      payload: payload,
      retryCount: map['retry_count'] as int? ?? 0,
      isDeadLetter: map['is_dead_letter'] as bool? ?? false,
      lastError: map['last_error'] as String?,
      createdAt: DateTime.tryParse(map['created_at'] as String? ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse(map['updated_at'] as String? ?? '') ??
          DateTime.now(),
    );
  }
}

/// Cola persistente de operaciones pendientes aislada estrictamente por usuario (`uid`).
/// - Deduplica por (entityType, entityId).
/// - Nunca descarta silenciosamente operaciones que superen [maxRetries]:
///   las preserva como `isDeadLetter = true` para recuperación posterior con [retryDeadLetters].
class SyncQueueService {
  static final SyncQueueService instance = SyncQueueService._();
  SyncQueueService._();

  static const String _prefsKeyPrefix = 'verbum_sync_queue_v2_';
  static const int maxRetries = 5;

  final ValueNotifier<SyncState> state = ValueNotifier(SyncState.initial());
  bool _isFlushing = false;

  String _keyFor(String? uid) =>
      '$_prefsKeyPrefix${(uid != null && uid.isNotEmpty) ? uid : 'anonymous'}';

  Future<List<SyncOperation>> loadQueue({String? uid}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawList = prefs.getStringList(_keyFor(uid)) ?? [];
      return rawList
          .map((item) =>
              SyncOperation.fromMap(jsonDecode(item) as Map<String, dynamic>))
          .toList();
    } catch (e) {
      debugPrint('SyncQueueService loadQueue error: $e');
      return [];
    }
  }

  Future<void> _saveQueue(List<SyncOperation> ops, {String? uid}) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = ops.map((op) => jsonEncode(op.toMap())).toList();
    await prefs.setStringList(_keyFor(uid), encoded);
  }

  /// Encola una operación asegurando aislamiento por [uid] y deduplicación por (entityType, entityId).
  /// Si ya existía una operación para la misma entidad, la reemplaza con la más reciente
  /// (por ejemplo, `delete` reemplaza a un `upsert` pendiente).
  Future<void> enqueue({
    String? uid,
    required String entityType,
    required String entityId,
    required String operation,
    required Map<String, dynamic> payload,
    String? errorMessage,
  }) async {
    final effectiveUid = (uid != null && uid.isNotEmpty) ? uid : 'anonymous';
    final queue = await loadQueue(uid: effectiveUid);
    final now = DateTime.now();

    final existingIdx = queue.indexWhere(
      (op) => op.entityType == entityType && op.entityId == entityId,
    );

    if (existingIdx >= 0) {
      queue[existingIdx] = queue[existingIdx].copyWith(
        operation: operation,
        payload: payload,
        isDeadLetter: false,
        retryCount: 0,
        lastError: errorMessage,
        updatedAt: now,
      );
    } else {
      queue.add(
        SyncOperation(
          id: IdGenerator.uuidV4(),
          uid: effectiveUid,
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

    await _saveQueue(queue, uid: effectiveUid);
    final deadCount = queue.where((op) => op.isDeadLetter).length;
    state.value = SyncState(
      status: errorMessage != null
          ? SyncStatusKind.error
          : SyncStatusKind.pending,
      pendingCount: queue.length - deadCount,
      deadLetterCount: deadCount,
      lastError: errorMessage,
      lastSyncedAt: state.value.lastSyncedAt,
    );
  }

  /// Reactiva operaciones en estado `isDeadLetter` para reintentarlas al recuperar conectividad.
  Future<int> retryDeadLetters({String? uid}) async {
    final queue = await loadQueue(uid: uid);
    int reactivated = 0;
    final updated = queue.map((op) {
      if (op.isDeadLetter) {
        reactivated++;
        return op.copyWith(
          isDeadLetter: false,
          retryCount: 0,
          updatedAt: DateTime.now(),
        );
      }
      return op;
    }).toList();
    if (reactivated > 0) {
      await _saveQueue(updated, uid: uid);
    }
    return reactivated;
  }

  /// Procesa la cola pendiente del usuario [uid] usando un ejecutor inyectado.
  Future<int> flush(
    Future<void> Function(SyncOperation op) executor, {
    String? uid,
  }) async {
    if (_isFlushing) return 0;
    _isFlushing = true;

    int processed = 0;
    try {
      final queue = await loadQueue(uid: uid);
      if (queue.isEmpty) {
        state.value = SyncState(
          status: SyncStatusKind.idle,
          pendingCount: 0,
          deadLetterCount: 0,
          lastSyncedAt: DateTime.now(),
        );
        return 0;
      }

      final activeBefore = queue.where((o) => !o.isDeadLetter).length;
      final deadBefore = queue.length - activeBefore;
      state.value = SyncState(
        status: SyncStatusKind.syncing,
        pendingCount: activeBefore,
        deadLetterCount: deadBefore,
        lastSyncedAt: state.value.lastSyncedAt,
      );

      final remaining = <SyncOperation>[];
      String? lastError;

      for (final op in queue) {
        if (op.isDeadLetter) {
          // Nunca se elimina silenciosamente: permanece visible para recuperación
          remaining.add(op);
          lastError ??= op.lastError;
          continue;
        }
        try {
          await executor(op);
          processed++;
        } catch (e) {
          lastError = e.toString();
          final nextRetry = op.retryCount + 1;
          final exhausted = nextRetry >= maxRetries;
          remaining.add(
            op.copyWith(
              retryCount: nextRetry,
              isDeadLetter: exhausted,
              lastError: exhausted
                  ? 'Máximo de reintentos ($maxRetries) alcanzado: $lastError'
                  : lastError,
              updatedAt: DateTime.now(),
            ),
          );
        }
      }

      await _saveQueue(remaining, uid: uid);
      final deadCount = remaining.where((o) => o.isDeadLetter).length;
      final pendingCount = remaining.length - deadCount;
      state.value = SyncState(
        status: remaining.isEmpty
            ? SyncStatusKind.idle
            : (lastError != null || deadCount > 0
                ? SyncStatusKind.error
                : SyncStatusKind.pending),
        pendingCount: pendingCount,
        deadLetterCount: deadCount,
        lastError: lastError,
        lastSyncedAt:
            remaining.isEmpty ? DateTime.now() : state.value.lastSyncedAt,
      );
    } finally {
      _isFlushing = false;
    }

    return processed;
  }

  /// Limpia la cola de un usuario específico (al cerrar sesión).
  Future<void> clear({String? uid}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyFor(uid));
    state.value = SyncState.initial();
  }
}
