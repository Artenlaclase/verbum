import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/id_generator.dart';
import '../utils/verse_identity.dart';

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
  final int ambiguousCount;
  final String? lastError;
  final DateTime? lastSyncedAt;

  const SyncState({
    required this.status,
    this.pendingCount = 0,
    this.deadLetterCount = 0,
    this.ambiguousCount = 0,
    this.lastError,
    this.lastSyncedAt,
  });

  factory SyncState.initial() => const SyncState(status: SyncStatusKind.idle);
}

bool _isAmbiguousAnnotationPayload(
  String entityType,
  String? canonicalKey,
  Map<String, dynamic> payload,
) {
  if (entityType != 'highlight' && entityType != 'note') return false;
  if (canonicalKey != null && canonicalKey.trim().isNotEmpty) return false;
  final rawKey = payload['canonical_key'] as String?;
  if (rawKey != null && rawKey.trim().isNotEmpty) return false;
  final versiculoId = payload['versiculo_id'];
  return versiculoId is int && VerseIdentity.isLegacyIdAmbiguous(versiculoId);
}

/// Operación encolada para sincronización eventual con Cloud Firestore.
class SyncOperation {
  final String id;
  final String uid;
  final String entityType; // profile, bookmark, passage, history, highlight, note
  final String entityId;
  final String? canonicalKey;
  final String operation; // upsert, delete
  final Map<String, dynamic> payload;
  final int retryCount;
  final bool isDeadLetter;
  final bool isAmbiguousLegacy;
  final String? lastError;
  final DateTime createdAt;
  final DateTime updatedAt;

  const SyncOperation({
    required this.id,
    this.uid = 'default',
    required this.entityType,
    required this.entityId,
    this.canonicalKey,
    required this.operation,
    required this.payload,
    this.retryCount = 0,
    this.isDeadLetter = false,
    this.isAmbiguousLegacy = false,
    this.lastError,
    required this.createdAt,
    required this.updatedAt,
  });

  /// Indica si esta operación corresponde a un registro histórico ambiguo que
  /// debe conservarse en cola sin ejecutarse automáticamente.
  bool get requiresManualReview =>
      isAmbiguousLegacy ||
      _isAmbiguousAnnotationPayload(entityType, canonicalKey, payload);

  SyncOperation copyWith({
    String? canonicalKey,
    String? operation,
    Map<String, dynamic>? payload,
    int? retryCount,
    bool? isDeadLetter,
    bool? isAmbiguousLegacy,
    String? lastError,
    DateTime? updatedAt,
  }) {
    return SyncOperation(
      id: id,
      uid: uid,
      entityType: entityType,
      entityId: entityId,
      canonicalKey: canonicalKey ?? this.canonicalKey,
      operation: operation ?? this.operation,
      payload: payload ?? this.payload,
      retryCount: retryCount ?? this.retryCount,
      isDeadLetter: isDeadLetter ?? this.isDeadLetter,
      isAmbiguousLegacy: isAmbiguousLegacy ?? this.isAmbiguousLegacy,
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
        if (canonicalKey != null) 'canonical_key': canonicalKey,
        'operation': operation,
        'payload': payload,
        'retry_count': retryCount,
        'is_dead_letter': isDeadLetter,
        'is_ambiguous_legacy': isAmbiguousLegacy,
        'last_error': lastError,
        'created_at': createdAt.toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
      };

  factory SyncOperation.fromMap(Map<String, dynamic> map) {
    final rawPayload = map['payload'];
    final payload = rawPayload is String
        ? (jsonDecode(rawPayload) as Map<String, dynamic>)
        : Map<String, dynamic>.from(rawPayload as Map? ?? {});
    final entityType = map['entity_type'] as String? ?? 'unknown';
    final rawKey =
        (map['canonical_key'] as String?) ?? (payload['canonical_key'] as String?);
    final canonicalKey =
        (rawKey != null && rawKey.trim().isNotEmpty) ? rawKey.trim() : null;
    final ambiguous = (map['is_ambiguous_legacy'] as bool? ?? false) ||
        _isAmbiguousAnnotationPayload(entityType, canonicalKey, payload);

    return SyncOperation(
      id: map['id'] as String? ?? IdGenerator.uuidV4(),
      uid: map['uid'] as String? ?? 'default',
      entityType: entityType,
      entityId: map['entity_id'] as String? ?? '',
      canonicalKey: canonicalKey,
      operation: map['operation'] as String? ?? 'upsert',
      payload: payload,
      retryCount: map['retry_count'] as int? ?? 0,
      isDeadLetter: map['is_dead_letter'] as bool? ?? false,
      isAmbiguousLegacy: ambiguous,
      lastError: map['last_error'] as String?,
      createdAt: DateTime.tryParse(map['created_at'] as String? ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse(map['updated_at'] as String? ?? '') ??
          DateTime.now(),
    );
  }
}

/// Cola persistente de operaciones pendientes aislada estrictamente por usuario (`uid`).
/// - Deduplica por `(entityType, entityId)` y, en subrayados con `canonicalKey`, por `(highlight, canonicalKey)`.
/// - Preserva operaciones históricas ambiguas sin ejecutarlas automáticamente.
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

  /// Encola una operación asegurando aislamiento por [uid], identidad canónica (`canonicalKey`)
  /// y deduplicación por `(entityType, entityId)` (y por `canonicalKey` en subrayados).
  /// Si ya existía una operación para la misma entidad (por ejemplo al editar una nota),
  /// actualiza su payload conservando el mismo `entityId` estable.
  Future<void> enqueue({
    String? uid,
    required String entityType,
    required String entityId,
    required String operation,
    required Map<String, dynamic> payload,
    String? canonicalKey,
    String? errorMessage,
  }) async {
    final effectiveUid = (uid != null && uid.isNotEmpty) ? uid : 'anonymous';
    final rawKey = canonicalKey ?? (payload['canonical_key'] as String?);
    String? effectiveCanonicalKey =
        (rawKey != null && rawKey.trim().isNotEmpty) ? rawKey.trim() : null;

    String effectiveEntityId = entityId.trim();
    if (effectiveCanonicalKey != null) {
      try {
        final parsed = VerseIdentity.parseCanonicalKey(effectiveCanonicalKey);
        effectiveCanonicalKey = parsed.canonicalKey;
        if (entityType == 'highlight' && effectiveEntityId.isEmpty) {
          effectiveEntityId = parsed.remoteDocId('hl');
        }
      } catch (_) {}
    }

    final normalizedPayload = Map<String, dynamic>.from(payload)
      ..['uid'] = effectiveUid
      ..['remote_id'] = effectiveEntityId;
    if (effectiveCanonicalKey != null) {
      normalizedPayload['canonical_key'] = effectiveCanonicalKey;
    }

    // Normalizar y validar verse_keys en operaciones de pasajes
    if (entityType == 'passage' && normalizedPayload.containsKey('verse_keys')) {
      final rawVerseKeys = normalizedPayload['verse_keys'];
      if (rawVerseKeys is List) {
        final keys = rawVerseKeys.map((e) => e.toString()).toList();
        if (operation == 'upsert' && keys.isEmpty) {
          throw ArgumentError(
            'SyncQueueService enqueue rechazado: pasaje con verse_keys vacío.',
          );
        }
        normalizedPayload['verse_keys'] = keys;
      }
    }

    final isAmbiguous = _isAmbiguousAnnotationPayload(
      entityType,
      effectiveCanonicalKey,
      normalizedPayload,
    );

    final queue = await loadQueue(uid: effectiveUid);
    final now = DateTime.now();

    final existingIdx = queue.indexWhere((op) {
      if (op.entityType != entityType) return false;
      if (op.entityId == effectiveEntityId) return true;
      if (entityType == 'highlight' &&
          effectiveCanonicalKey != null &&
          op.canonicalKey == effectiveCanonicalKey) {
        return true;
      }
      return false;
    });

    final effectiveError = isAmbiguous
        ? (errorMessage ??
            'Operación histórica ambigua conservada sin ejecución automática.')
        : errorMessage;

    if (existingIdx >= 0) {
      final existing = queue[existingIdx];

      // En pasajes: una eliminación pendiente prevalece sobre cualquier upsert tardío,
      // y un upsert antiguo (updated_at anterior) nunca puede sobrescribir uno más reciente
      // ni restaurar versículos ya retirados.
      if (entityType == 'passage' && operation == 'upsert') {
        if (existing.operation == 'delete') {
          return;
        }
        final existingTs = DateTime.tryParse(
          existing.payload['updated_at']?.toString() ?? '',
        );
        final incomingTs = DateTime.tryParse(
          normalizedPayload['updated_at']?.toString() ?? '',
        );
        if (existingTs != null &&
            incomingTs != null &&
            incomingTs.isBefore(existingTs)) {
          return;
        }
      }

      queue[existingIdx] = existing.copyWith(
        canonicalKey: effectiveCanonicalKey,
        operation: operation,
        payload: normalizedPayload,
        isDeadLetter: false,
        isAmbiguousLegacy: isAmbiguous,
        retryCount: 0,
        lastError: effectiveError,
        updatedAt: now,
      );
    } else {
      queue.add(
        SyncOperation(
          id: IdGenerator.uuidV4(),
          uid: effectiveUid,
          entityType: entityType,
          entityId: effectiveEntityId,
          canonicalKey: effectiveCanonicalKey,
          operation: operation,
          payload: normalizedPayload,
          isAmbiguousLegacy: isAmbiguous,
          lastError: effectiveError,
          createdAt: now,
          updatedAt: now,
        ),
      );
    }

    await _saveQueue(queue, uid: effectiveUid);
    final deadCount = queue.where((op) => op.isDeadLetter).length;
    final ambigCount =
        queue.where((op) => !op.isDeadLetter && op.requiresManualReview).length;
    state.value = SyncState(
      status: effectiveError != null
          ? SyncStatusKind.error
          : SyncStatusKind.pending,
      pendingCount: queue.length - deadCount - ambigCount,
      deadLetterCount: deadCount,
      ambiguousCount: ambigCount,
      lastError: effectiveError,
      lastSyncedAt: state.value.lastSyncedAt,
    );
  }

  /// Reactiva operaciones en estado `isDeadLetter` para reintentarlas al recuperar conectividad.
  /// Nunca reactiva operaciones marcadas como históricas ambiguas (`requiresManualReview`).
  Future<int> retryDeadLetters({String? uid}) async {
    final queue = await loadQueue(uid: uid);
    int reactivated = 0;
    final updated = queue.map((op) {
      if (op.isDeadLetter && !op.requiresManualReview) {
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
  /// Conserva intactas tanto las operaciones `isDeadLetter` como las históricas ambiguas
  /// (`requiresManualReview`) sin ejecutarlas automáticamente.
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
          ambiguousCount: 0,
          lastSyncedAt: DateTime.now(),
        );
        return 0;
      }

      final deadBefore = queue.where((o) => o.isDeadLetter).length;
      final ambigBefore =
          queue.where((o) => !o.isDeadLetter && o.requiresManualReview).length;
      final activeBefore = queue.length - deadBefore - ambigBefore;
      state.value = SyncState(
        status: SyncStatusKind.syncing,
        pendingCount: activeBefore,
        deadLetterCount: deadBefore,
        ambiguousCount: ambigBefore,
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
        if (op.requiresManualReview) {
          // Operación histórica ambigua: conservar intacta sin ejecutar automáticamente
          remaining.add(
            op.isAmbiguousLegacy
                ? op
                : op.copyWith(
                    isAmbiguousLegacy: true,
                    lastError: op.lastError ??
                        'Operación histórica ambigua conservada sin ejecución automática.',
                  ),
          );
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
      final ambigCount =
          remaining.where((o) => !o.isDeadLetter && o.requiresManualReview).length;
      final pendingCount = remaining.length - deadCount - ambigCount;
      state.value = SyncState(
        status: remaining.isEmpty
            ? SyncStatusKind.idle
            : (lastError != null || deadCount > 0
                ? SyncStatusKind.error
                : SyncStatusKind.pending),
        pendingCount: pendingCount,
        deadLetterCount: deadCount,
        ambiguousCount: ambigCount,
        lastError: lastError,
        lastSyncedAt: (pendingCount == 0 && deadCount == 0)
            ? DateTime.now()
            : state.value.lastSyncedAt,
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
