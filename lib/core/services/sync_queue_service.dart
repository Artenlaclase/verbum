import 'dart:async';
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
enum SyncFailureCategory {
  transient,
  permanent,
  ambiguous,
}

class SyncOperation {
  final String id;
  final String uid;
  final String entityType; // profile, bookmark, passage, history, highlight, note
  final String entityId;
  final String? canonicalKey;
  final String operation; // upsert, delete
  final Map<String, dynamic> payload;
  final int retryCount;
  final int revision;
  final bool isDeadLetter;
  final bool isAmbiguousLegacy;
  final String? failureCategory; // transient, permanent, ambiguous
  final int deadLetterRecoveryCount;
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
    this.revision = 1,
    this.isDeadLetter = false,
    this.isAmbiguousLegacy = false,
    this.failureCategory,
    this.deadLetterRecoveryCount = 0,
    this.lastError,
    required this.createdAt,
    required this.updatedAt,
  });

  /// Indica si esta operación corresponde a un registro histórico ambiguo que
  /// debe conservarse en cola sin ejecutarse automáticamente.
  bool get requiresManualReview =>
      isAmbiguousLegacy ||
      _isAmbiguousAnnotationPayload(entityType, canonicalKey, payload);

  /// Indica si la operación falló por un error permanente no recuperable automáticamente.
  bool get isPermanentFailure => failureCategory == 'permanent';

  SyncOperation copyWith({
    String? canonicalKey,
    String? operation,
    Map<String, dynamic>? payload,
    int? retryCount,
    int? revision,
    bool? isDeadLetter,
    bool? isAmbiguousLegacy,
    String? failureCategory,
    bool clearFailureCategory = false,
    int? deadLetterRecoveryCount,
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
      revision: revision ?? this.revision,
      isDeadLetter: isDeadLetter ?? this.isDeadLetter,
      isAmbiguousLegacy: isAmbiguousLegacy ?? this.isAmbiguousLegacy,
      failureCategory: clearFailureCategory
          ? null
          : (failureCategory ?? this.failureCategory),
      deadLetterRecoveryCount:
          deadLetterRecoveryCount ?? this.deadLetterRecoveryCount,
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
        'revision': revision,
        'is_dead_letter': isDeadLetter,
        'is_ambiguous_legacy': isAmbiguousLegacy,
        if (failureCategory != null) 'failure_category': failureCategory,
        if (deadLetterRecoveryCount > 0)
          'dead_letter_recovery_count': deadLetterRecoveryCount,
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
      revision: map['revision'] as int? ?? 1,
      isDeadLetter: map['is_dead_letter'] as bool? ?? false,
      isAmbiguousLegacy: ambiguous,
      failureCategory: ambiguous
          ? 'ambiguous'
          : (map['failure_category'] as String?),
      deadLetterRecoveryCount: map['dead_letter_recovery_count'] as int? ?? 0,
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
  static const int maxDeadLetterRecoveries = 2;

  /// Determina si el error corresponde a una interrupción de transporte
  /// (`TimeoutException` o `SocketException`) que debe cortar el ciclo de `flush`
  /// actual para conservar el resto de operaciones sin consumir sus reintentos.
  static bool isTransportInterruption(Object error) {
    if (error is TimeoutException) return true;
    final typeName = error.runtimeType.toString().toLowerCase();
    if (typeName.contains('socketexception') ||
        typeName.contains('timeoutexception')) {
      return true;
    }
    final msg = error.toString().toLowerCase();
    return msg.contains('socketexception') || msg.contains('timeoutexception');
  }

  /// Clasifica un error de sincronización en transitorio o permanente.
  ///
  /// - Permanentes: validación/argumentos inválidos, denegación de reglas/permisos
  ///   (`permission-denied`, `invalid-argument`, `failed-precondition`, HTTP 400/401/403).
  /// - Transitorios: fallos de red, timeouts, emulador/servidor no disponible (5xx/429).
  static SyncFailureCategory classifyError(Object error) {
    if (error is ArgumentError || error is FormatException) {
      return SyncFailureCategory.permanent;
    }
    final msg = error.toString().toLowerCase();
    const permanentMarkers = <String>[
      'permission-denied',
      'permission_denied',
      'missing or insufficient permissions',
      'invalid-argument',
      'invalid_argument',
      'failed-precondition',
      'failed_precondition',
      'unauthenticated',
      'http 400',
      'http 401',
      'http 403',
      'status 400',
      'status 401',
      'status 403',
      'write 400',
      'write 401',
      'write 403',
    ];
    for (final marker in permanentMarkers) {
      if (msg.contains(marker)) {
        return SyncFailureCategory.permanent;
      }
    }
    return SyncFailureCategory.transient;
  }

  final ValueNotifier<SyncState> state = ValueNotifier(SyncState.initial());
  final Map<String, Future<void>> _uidMutationLocks = <String, Future<void>>{};
  final Set<String> _flushingUids = <String>{};

  String _normalizeUid(String? uid) =>
      (uid != null && uid.isNotEmpty) ? uid : 'anonymous';

  String _keyFor(String? uid) => '$_prefsKeyPrefix${_normalizeUid(uid)}';

  /// Serializa exclusivamente las mutaciones locales en SharedPreferences para [uid],
  /// sin mantener el bloqueo durante llamadas de red ni interferir con otros usuarios.
  Future<T> _runSerializedForUid<T>(
    String uid,
    Future<T> Function() action,
  ) {
    final previous = _uidMutationLocks[uid] ?? Future<void>.value();
    final completer = Completer<T>();
    final next = previous.catchError((_) {}).then((_) async {
      try {
        final result = await action();
        completer.complete(result);
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    _uidMutationLocks[uid] = next;
    next.whenComplete(() {
      if (identical(_uidMutationLocks[uid], next)) {
        _uidMutationLocks.remove(uid);
      }
    });
    return completer.future;
  }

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

  /// Extrae el timestamp efectivo del payload (normalizado a UTC) para ordenar
  /// operaciones de `passage`, `note` y `highlight` y rechazar escrituras obsoletas.
  static DateTime? _extractPayloadTimestamp(Map<String, dynamic> payload) {
    const keys = <String>[
      'deleted_at',
      'updated_at',
      'fecha_modificacion',
      'fecha_creacion',
      'fecha_guardado',
    ];
    for (final key in keys) {
      final raw = payload[key];
      if (raw == null) continue;
      final parsed = DateTime.tryParse(raw.toString());
      if (parsed != null) return parsed.toUtc();
    }
    return null;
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

    final effectiveError = isAmbiguous
        ? (errorMessage ??
            'Operación histórica ambigua conservada sin ejecución automática.')
        : errorMessage;

    await _runSerializedForUid(effectiveUid, () async {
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

      if (existingIdx >= 0) {
        final existing = queue[existingIdx];
        final isProtectedEntity = entityType == 'passage' ||
            entityType == 'note' ||
            entityType == 'highlight';

        if (isProtectedEntity) {
          final existingTs = _extractPayloadTimestamp(existing.payload);
          final incomingTs = _extractPayloadTimestamp(normalizedPayload);

          if (operation == 'upsert') {
            if (existing.operation == 'delete') {
              // En pasajes y notas (ID único por registro), un delete pendiente
              // prevalece siempre sobre cualquier upsert tardío.
              if (entityType == 'passage' || entityType == 'note') {
                return;
              }
              // En subrayados (ID determinista por versículo): permitir recreación
              // legítima solo si el upsert trae evidencia temporal estrictamente
              // posterior al delete; de lo contrario el delete prevalece y no
              // resucita operaciones obsoletas.
              final deleteRefTs = existingTs ?? existing.updatedAt.toUtc();
              if (incomingTs == null || !incomingTs.isAfter(deleteRefTs)) {
                return;
              }
            } else if (existingTs != null &&
                incomingTs != null &&
                incomingTs.isBefore(existingTs)) {
              // Un upsert antiguo nunca sobrescribe uno más reciente
              return;
            }
          } else if (operation == 'delete' &&
              existing.operation == 'delete' &&
              existingTs != null &&
              incomingTs != null &&
              incomingTs.isBefore(existingTs)) {
            // Un delete antiguo no degrada un delete más reciente
            return;
          }
        }

        final mergedCanonicalKey = effectiveCanonicalKey ?? existing.canonicalKey;
        if (mergedCanonicalKey != null &&
            !normalizedPayload.containsKey('canonical_key')) {
          normalizedPayload['canonical_key'] = mergedCanonicalKey;
        }

        queue[existingIdx] = existing.copyWith(
          canonicalKey: mergedCanonicalKey,
          operation: operation,
          payload: normalizedPayload,
          revision: existing.revision + 1,
          isDeadLetter: false,
          isAmbiguousLegacy: isAmbiguous,
          failureCategory: isAmbiguous ? 'ambiguous' : null,
          clearFailureCategory: !isAmbiguous,
          deadLetterRecoveryCount: 0,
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
            revision: 1,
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
    });
  }

  /// Reactiva de forma controlada operaciones en estado `isDeadLetter` por errores
  /// transitorios para reintentarlas al recuperar conectividad.
  ///
  /// - Nunca reactiva operaciones históricas ambiguas (`requiresManualReview`).
  /// - Por defecto omite errores permanentes (`isPermanentFailure`).
  /// - Impone el tope [maxDeadLetterRecoveries] por operación para impedir reintentos infinitos,
  ///   conservando siempre la operación en `isDeadLetter` sin pérdida de datos.
  Future<int> retryDeadLetters({
    String? uid,
    bool includePermanent = false,
  }) async {
    final effectiveUid = _normalizeUid(uid);
    return _runSerializedForUid(effectiveUid, () async {
      final queue = await loadQueue(uid: effectiveUid);
      int reactivated = 0;
      final updated = queue.map((op) {
        final eligible = op.isDeadLetter &&
            !op.requiresManualReview &&
            (includePermanent || !op.isPermanentFailure) &&
            op.deadLetterRecoveryCount < maxDeadLetterRecoveries;
        if (eligible) {
          reactivated++;
          return op.copyWith(
            isDeadLetter: false,
            retryCount: 0,
            revision: op.revision + 1,
            deadLetterRecoveryCount: op.deadLetterRecoveryCount + 1,
            clearFailureCategory: true,
            updatedAt: DateTime.now(),
          );
        }
        return op;
      }).toList();
      if (reactivated > 0) {
        await _saveQueue(updated, uid: effectiveUid);
      }
      return reactivated;
    });
  }

  /// Procesa la cola pendiente del usuario [uid] usando un ejecutor inyectado.
  /// - Impide `flush` simultáneos para el mismo [uid] sin bloquear otros usuarios.
  /// - Ejecuta [executor] fuera del bloqueo local para permitir `enqueue` concurrentes.
  /// - Elimina o actualiza únicamente la revisión exacta (`id` + `revision`) sincronizada,
  ///   preservando operaciones nuevas o ediciones realizadas durante la llamada de red.
  /// - Conserva intactas tanto las operaciones `isDeadLetter` como las históricas ambiguas.
  Future<int> flush(
    Future<void> Function(SyncOperation op) executor, {
    String? uid,
  }) async {
    final effectiveUid = _normalizeUid(uid);
    if (!_flushingUids.add(effectiveUid)) return 0;

    int processed = 0;
    try {
      final snapshot = await _runSerializedForUid(
        effectiveUid,
        () => loadQueue(uid: effectiveUid),
      );
      if (snapshot.isEmpty) {
        state.value = SyncState(
          status: SyncStatusKind.idle,
          pendingCount: 0,
          deadLetterCount: 0,
          ambiguousCount: 0,
          lastSyncedAt: DateTime.now(),
        );
        return 0;
      }

      final deadBefore = snapshot.where((o) => o.isDeadLetter).length;
      final ambigBefore =
          snapshot.where((o) => !o.isDeadLetter && o.requiresManualReview).length;
      final activeBefore = snapshot.length - deadBefore - ambigBefore;
      state.value = SyncState(
        status: SyncStatusKind.syncing,
        pendingCount: activeBefore,
        deadLetterCount: deadBefore,
        ambiguousCount: ambigBefore,
        lastSyncedAt: state.value.lastSyncedAt,
      );

      String? lastError;

      for (final op in snapshot) {
        if (op.isDeadLetter) {
          lastError ??= op.lastError;
          continue;
        }
        if (op.requiresManualReview) {
          if (!op.isAmbiguousLegacy) {
            await _runSerializedForUid(effectiveUid, () async {
              final current = await loadQueue(uid: effectiveUid);
              final idx = current.indexWhere(
                (o) => o.id == op.id && o.revision == op.revision,
              );
              if (idx >= 0) {
                current[idx] = current[idx].copyWith(
                  isAmbiguousLegacy: true,
                  lastError: current[idx].lastError ??
                      'Operación histórica ambigua conservada sin ejecución automática.',
                );
                await _saveQueue(current, uid: effectiveUid);
              }
            });
          }
          continue;
        }

        // Llamada de red FUERA del bloqueo local para no bloquear enqueue concurrentes
        try {
          await executor(op);
          processed++;

          // Eliminar únicamente si la operación sigue en la revisión exacta sincronizada
          await _runSerializedForUid(effectiveUid, () async {
            final current = await loadQueue(uid: effectiveUid);
            final beforeLen = current.length;
            current.removeWhere(
              (o) => o.id == op.id && o.revision == op.revision,
            );
            if (current.length != beforeLen) {
              await _saveQueue(current, uid: effectiveUid);
            }
          });
        } catch (e) {
          lastError = e.toString();
          final category = classifyError(e);
          final transportInterrupted = isTransportInterruption(e);
          await _runSerializedForUid(effectiveUid, () async {
            final current = await loadQueue(uid: effectiveUid);
            final idx = current.indexWhere(
              (o) => o.id == op.id && o.revision == op.revision,
            );
            // Solo registrar reintento/dead-letter si no llegó una revisión más nueva
            if (idx >= 0) {
              final nextRetry = current[idx].retryCount + 1;
              final isPermanent = category == SyncFailureCategory.permanent;
              final exhausted = isPermanent || nextRetry >= maxRetries;
              current[idx] = current[idx].copyWith(
                retryCount: nextRetry,
                isDeadLetter: exhausted,
                failureCategory: category.name,
                lastError: isPermanent
                    ? 'Error permanente (dead-letter sin reintento automático): $lastError'
                    : (exhausted
                        ? 'Máximo de reintentos ($maxRetries) alcanzado: $lastError'
                        : lastError),
                updatedAt: DateTime.now(),
              );
              await _saveQueue(current, uid: effectiveUid);
            }
          });
          // R8: ante TimeoutException o SocketException, interrumpir el ciclo actual
          // conservando las operaciones restantes sin consumir sus reintentos ni
          // retener el candado por N * timeout.
          if (transportInterrupted) {
            break;
          }
        }
      }

      final finalQueue = await _runSerializedForUid(
        effectiveUid,
        () => loadQueue(uid: effectiveUid),
      );
      final deadCount = finalQueue.where((o) => o.isDeadLetter).length;
      final ambigCount =
          finalQueue.where((o) => !o.isDeadLetter && o.requiresManualReview).length;
      final pendingCount = finalQueue.length - deadCount - ambigCount;
      state.value = SyncState(
        status: finalQueue.isEmpty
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
      _flushingUids.remove(effectiveUid);
    }

    return processed;
  }

  /// Reinicia únicamente el estado reactivo en memoria (`state`) al cerrar sesión
  /// o cambiar de cuenta, conservando intactas las colas persistidas por UID.
  void resetTransientState() {
    state.value = SyncState.initial();
  }

  /// Limpia la cola de un usuario específico (al cerrar sesión).
  Future<void> clear({String? uid}) async {
    final effectiveUid = _normalizeUid(uid);
    await _runSerializedForUid(effectiveUid, () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_keyFor(effectiveUid));
      state.value = SyncState.initial();
    });
  }
}
