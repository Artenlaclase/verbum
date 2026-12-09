import 'dart:async';
import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../features/profile/models/bookmark.dart';
import '../../features/profile/models/reading_history.dart';
import '../../features/profile/models/saved_passage.dart';
import '../../features/profile/models/user_annotation.dart';
import '../../features/profile/models/user_profile.dart';
import '../../features/bible/data/bible_initial_data.dart';
import '../utils/id_generator.dart';
import '../utils/legacy_verse_id_resolver.dart';
import '../utils/verse_identity.dart';
import 'auth_service.dart';
import 'entitlement_service.dart';
import 'sync_queue_service.dart';

typedef FirestoreDocWriter = Future<void> Function(
  String uid,
  String collection,
  String docId,
  Map<String, dynamic> payload,
);

typedef FirestoreCollectionReader = Future<List<Map<String, dynamic>>> Function(
  String uid,
  String collection,
);

typedef FirestoreDocDeleter = Future<void> Function(
  String uid,
  String collection,
  String docId,
);

/// Servicio de sincronización offline-first con Cloud Firestore.
/// Cada usuario posee su propio árbol: users/{uid}/...
/// - Usa identificadores únicos (UUID / deterministas) para prevenir duplicados.
/// - Integra [VerseIdentity] para notas y subrayados (aislamiento por UID y edición bíblica).
/// - Encola operaciones fallidas en SyncQueueService para reintentos controlados.
/// - Mantiene tombstones locales para que registros eliminados no reaparezcan.
class FirestoreSyncService {
  static final FirestoreSyncService instance = FirestoreSyncService._();

  FirestoreSyncService._()
      : _uidOverride = null,
        _legacyResolver = null,
        _docWriterOverride = null,
        _collectionReaderOverride = null,
        _docDeleterOverride = null,
        _queueOverride = null,
        _timeoutOverride = null;

  @visibleForTesting
  FirestoreSyncService.forTesting({
    required String? Function() uidProvider,
    LegacyVerseIdResolver? legacyResolver,
    FirestoreDocWriter? docWriter,
    FirestoreCollectionReader? collectionReader,
    FirestoreDocDeleter? docDeleter,
    SyncQueueService? queue,
    Duration? timeoutOverride,
  })  : _uidOverride = uidProvider,
        _legacyResolver = legacyResolver,
        _docWriterOverride = docWriter,
        _collectionReaderOverride = collectionReader,
        _docDeleterOverride = docDeleter,
        _queueOverride = queue,
        _timeoutOverride = timeoutOverride;

  FirebaseFirestore get _db => FirebaseFirestore.instance;
  SyncQueueService get _queue => _queueOverride ?? SyncQueueService.instance;

  final String? Function()? _uidOverride;
  final LegacyVerseIdResolver? _legacyResolver;
  final FirestoreDocWriter? _docWriterOverride;
  final FirestoreCollectionReader? _collectionReaderOverride;
  final FirestoreDocDeleter? _docDeleterOverride;
  final SyncQueueService? _queueOverride;
  final Duration? _timeoutOverride;
  final Set<String> _inFlightFlushUids = <String>{};
  final Set<String> _resyncRequestedUids = <String>{};
  final Map<String, Duration> _afterFlightCooldownByUid = <String, Duration>{};
  final Map<String, DateTime> _lastFlushAttemptByUid = <String, DateTime>{};
  final Map<String, Timer> _cooldownFlushTimers = <String, Timer>{};
  final Map<String, DateTime> _lastDeadLetterRecoveryByUid = <String, DateTime>{};

  /// Cancela temporizadores de cooldown y resincronizaciones diferidas pendientes
  /// para [uid] (o todos si [uid] es null) al cerrar sesión o cambiar de cuenta,
  /// impidiendo que tareas programadas crucen entre usuarios (2.8.4F).
  void cancelPendingSyncForUid(String? uid) {
    final cleanUid = uid?.trim();
    if (cleanUid == null || cleanUid.isEmpty) {
      for (final timer in _cooldownFlushTimers.values) {
        timer.cancel();
      }
      _cooldownFlushTimers.clear();
      _resyncRequestedUids.clear();
      _afterFlightCooldownByUid.clear();
      return;
    }
    _cooldownFlushTimers.remove(cleanUid)?.cancel();
    _resyncRequestedUids.remove(cleanUid);
    _afterFlightCooldownByUid.remove(cleanUid);
  }

  @visibleForTesting
  void cancelCooldownTimers() => cancelPendingSyncForUid(null);

  static const Duration _timeout = Duration(seconds: 10);
  Duration get _effectiveTimeout => _timeoutOverride ?? _timeout;
  static const String _deletedPassagesPrefix = 'verbum_deleted_passages_v2_';
  static const String _legacyDeletedPassagesPrefix = 'verbum_deleted_passages_';

  /// Clave canónica unificada de tombstones locales de pasajes por UID.
  static String deletedPassagesPrefsKeyForUid(String uid) =>
      '$_deletedPassagesPrefix$uid';

  /// Clave histórica previa a la unificación de R2 (migrada por unión).
  static String legacyDeletedPassagesPrefsKeyForUid(String uid) =>
      '$_legacyDeletedPassagesPrefix$uid';

  String? get _uid => _uidOverride != null ? _uidOverride() : AuthService.instance.uid;
  bool get _hasUser => _uid != null && _uid!.trim().isNotEmpty;
  String get _effectiveTombstoneUid =>
      (_uid != null && _uid!.trim().isNotEmpty) ? _uid!.trim() : 'anonymous';

  DocumentReference<Map<String, dynamic>> _userDoc() =>
      _db.collection('users').doc(_uid!);

  Future<void> _writeCollectionDoc(
    String collection,
    String docId,
    Map<String, dynamic> payload,
  ) async {
    final uid = _uid!;
    if (_docWriterOverride != null) {
      await _docWriterOverride(uid, collection, docId, payload)
          .timeout(_effectiveTimeout);
      return;
    }
    await _userDoc()
        .collection(collection)
        .doc(docId)
        .set(payload, SetOptions(merge: true))
        .timeout(_effectiveTimeout);
  }

  Future<void> _deleteCollectionDoc(
    String collection,
    String docId,
  ) async {
    final uid = _uid!;
    if (_docDeleterOverride != null) {
      await _docDeleterOverride(uid, collection, docId);
      return;
    }
    await _userDoc()
        .collection(collection)
        .doc(docId)
        .delete()
        .timeout(_timeout);
  }

  Future<List<Map<String, dynamic>>> _readCollectionDocs(String collection) async {
    final uid = _uid!;
    if (_collectionReaderOverride != null) {
      return await _collectionReaderOverride(uid, collection);
    }
    final snap = await _userDoc().collection(collection).get().timeout(_timeout);
    return snap.docs.map((d) {
      final data = Map<String, dynamic>.from(d.data());
      data['remote_id'] = (data['remote_id'] as String?) ?? d.id;
      data['id'] = (data['id'] as int?) ?? d.id.hashCode;
      return data;
    }).toList();
  }

  /// Limpia claves reservadas de permisos que nunca deben escribirse desde cliente.
  Map<String, dynamic> _sanitizeProfilePreferences(Map<String, dynamic> prefs) =>
      EntitlementService.sanitizePreferences(prefs);

  /// Lee y unifica de forma idempotente los tombstones de pasajes para [uid].
  ///
  /// Si existe la clave histórica (`verbum_deleted_passages_<uid>`), combina sus
  /// identificadores mediante unión con la clave canónica (`verbum_deleted_passages_v2_<uid>`),
  /// persiste el resultado unificado y elimina la clave histórica sin perder datos.
  static Future<Set<String>> getDeletedPassageIdsForUid(String uid) async {
    final normalizedUid = uid.trim();
    if (normalizedUid.isEmpty) return {};
    try {
      final prefs = await SharedPreferences.getInstance();
      final canonicalKey = deletedPassagesPrefsKeyForUid(normalizedUid);
      final legacyKey = legacyDeletedPassagesPrefsKeyForUid(normalizedUid);

      final canonicalRaw = prefs.getStringList(canonicalKey);
      final legacyRaw = prefs.getStringList(legacyKey);

      final merged = <String>{
        if (canonicalRaw != null)
          ...canonicalRaw.map((id) => id.trim()).where((id) => id.isNotEmpty),
        if (legacyRaw != null)
          ...legacyRaw.map((id) => id.trim()).where((id) => id.isNotEmpty),
      };

      if (legacyRaw != null) {
        if (merged.isNotEmpty || canonicalRaw != null) {
          final sorted = merged.toList()..sort();
          await prefs.setStringList(canonicalKey, sorted);
        }
        await prefs.remove(legacyKey);
      }

      return merged;
    } catch (_) {
      return {};
    }
  }

  /// Registra un tombstone de pasaje en la clave canónica unificada de [uid],
  /// preservando cualquier identificador histórico mediante migración por unión.
  static Future<void> markPassageDeletedLocallyForUid(
    String uid,
    String docId,
  ) async {
    final normalizedUid = uid.trim();
    final normalizedDocId = docId.trim();
    if (normalizedUid.isEmpty || normalizedDocId.isEmpty) return;

    final prefs = await SharedPreferences.getInstance();
    final merged = await getDeletedPassageIdsForUid(normalizedUid);
    merged.add(normalizedDocId);
    final sorted = merged.toList()..sort();
    await prefs.setStringList(
      deletedPassagesPrefsKeyForUid(normalizedUid),
      sorted,
    );
  }

  /// Elimina los tombstones locales (canónicos e históricos) de [uid].
  /// Reservado para limpieza explícita en pruebas; no debe invocarse al cerrar sesión.
  static Future<void> clearTombstonesForUid(String uid) async {
    final normalizedUid = uid.trim();
    if (normalizedUid.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(deletedPassagesPrefsKeyForUid(normalizedUid));
    await prefs.remove(legacyDeletedPassagesPrefsKeyForUid(normalizedUid));
  }

  Future<Set<String>> _getDeletedPassageIds() =>
      getDeletedPassageIdsForUid(_effectiveTombstoneUid);

  Future<void> markPassageDeletedLocally(String docId) =>
      markPassageDeletedLocallyForUid(_effectiveTombstoneUid, docId);

  Future<void> clearTombstones() =>
      clearTombstonesForUid(_effectiveTombstoneUid);

  // ==================== COLA OFFLINE / REINTENTOS ====================

  /// Vacía las operaciones pendientes del UID activo.
  ///
  /// - Impide `flush` duplicados simultáneos sobre el mismo UID.
  /// - Con `respectCooldown: true` (lecturas automáticas y reconexión), aplica
  ///   una ventana mínima entre intentos fallidos para evitar bucles de reintentos.
  /// - Si no hay operaciones elegibles en cola, retorna `0` de inmediato sin bloquear.
  Future<int> flushPendingOperations({
    bool respectCooldown = false,
    Duration cooldown = const Duration(seconds: 5),
  }) async {
    if (!_hasUser) return 0;
    final activeUid = _uid!;
    if (_inFlightFlushUids.contains(activeUid)) {
      if (!respectCooldown) {
        _resyncRequestedUids.add(activeUid);
        _afterFlightCooldownByUid.remove(activeUid);
      } else {
        _afterFlightCooldownByUid[activeUid] = cooldown;
      }
      return 0;
    }

    final pending = await _queue.loadQueue(uid: activeUid);
    final hasEligible = pending.any(
      (op) => !op.isDeadLetter && !op.isAmbiguousLegacy,
    );
    if (!hasEligible) return 0;

    final now = DateTime.now();
    if (respectCooldown) {
      final last = _lastFlushAttemptByUid[activeUid];
      if (last != null && now.difference(last) < cooldown) {
        final remainingDelay = cooldown - now.difference(last);
        if (!_cooldownFlushTimers.containsKey(activeUid)) {
          _cooldownFlushTimers[activeUid] = Timer(remainingDelay, () {
            _cooldownFlushTimers.remove(activeUid);
            if (_uid != activeUid) return;
            unawaited(
              flushPendingOperations(respectCooldown: false).catchError((Object e) {
                debugPrint('FirestoreSyncService post-cooldown flush warning: $e');
                return 0;
              }),
            );
          });
        }
        return 0;
      }
    }

    _cooldownFlushTimers.remove(activeUid)?.cancel();
    _inFlightFlushUids.add(activeUid);
    _lastFlushAttemptByUid[activeUid] = now;
    try {
      final synced = await _queue.flush((op) async {
        // Respetar el UID activo: si cerró sesión o cambió de cuenta, detener nuevas escrituras
        if (_uid != activeUid) {
          throw StateError('UID activo cambió durante flushPendingOperations');
        }
        switch (op.entityType) {
          case 'profile':
            await _writeProfileRemote(op.payload);
            break;
          case 'bookmark':
            await _userDoc()
                .collection('data')
                .doc('bookmark')
                .set(op.payload, SetOptions(merge: true))
                .timeout(_timeout);
            break;
          case 'passage':
            if (op.operation == 'delete') {
              // Ruta unificada con _writeCollectionDoc y UID obligatorio en el tombstone
              final nowIso = DateTime.now().toUtc().toIso8601String();
              final tombstonePayload = <String, dynamic>{
                'uid': activeUid,
                'remote_id': op.entityId,
                'deleted': true,
                'deleted_at': (op.payload['deleted_at'] as String?) ?? nowIso,
                'updated_at': (op.payload['updated_at'] as String?) ?? nowIso,
              };
              await _writeCollectionDoc(
                'passages',
                op.entityId,
                tombstonePayload,
              );
            } else {
              final passagePayload = <String, dynamic>{
                ...op.payload,
                'uid': activeUid,
                'remote_id': op.entityId,
              };
              await _writeCollectionDoc(
                'passages',
                op.entityId,
                passagePayload,
              );
            }
            break;
          case 'history':
            await _userDoc()
                .collection('history')
                .doc(op.entityId)
                .set(op.payload, SetOptions(merge: true))
                .timeout(_timeout);
            break;
          case 'highlight':
            if (op.operation == 'delete') {
              await _deleteCollectionDoc('highlights', op.entityId);
            } else {
              await _writeCollectionDoc('highlights', op.entityId, op.payload);
            }
            break;
          case 'note':
            if (op.operation == 'delete') {
              await _deleteCollectionDoc('notes', op.entityId);
            } else {
              await _writeCollectionDoc('notes', op.entityId, op.payload);
            }
            break;
        }
      }, uid: activeUid);
      // Si la cola elegible quedó vacía (éxito online), liberar cooldown para
      // que escrituras consecutivas online sincronicen sin espera.
      final afterQueue = await _queue.loadQueue(uid: activeUid);
      final hasRemainingEligible = afterQueue.any(
        (op) => !op.isDeadLetter && !op.isAmbiguousLegacy,
      );
      if (!hasRemainingEligible) {
        _lastFlushAttemptByUid.remove(activeUid);
      }
      return synced;
    } finally {
      _inFlightFlushUids.remove(activeUid);
      if (_resyncRequestedUids.remove(activeUid) && _uid == activeUid) {
        _afterFlightCooldownByUid.remove(activeUid);
        unawaited(
          flushPendingOperations(respectCooldown: false).catchError((Object e) {
            debugPrint('FirestoreSyncService deferred resync warning: $e');
            return 0;
          }),
        );
      } else {
        final deferredCooldown = _afterFlightCooldownByUid.remove(activeUid);
        if (deferredCooldown != null && _uid == activeUid) {
          unawaited(
            flushPendingOperations(
              respectCooldown: true,
              cooldown: deferredCooldown,
            ).catchError((Object e) {
              debugPrint(
                'FirestoreSyncService after-flight cooldown flush warning: $e',
              );
              return 0;
            }),
          );
        }
      }
    }
  }

  /// Recuperación controlada de operaciones `isDeadLetter` por errores transitorios.
  ///
  /// - Respeta un cooldown por UID para evitar ráfagas de recuperación.
  /// - Nunca reactiva errores permanentes ni registros históricos ambiguos.
  /// - Limitado a [SyncQueueService.maxDeadLetterRecoveries] ciclos por operación
  ///   para impedir reintentos infinitos y preservar cualquier operación irrecuperable.
  Future<int> recoverDeadLetterOperations({
    bool respectCooldown = true,
    Duration cooldown = const Duration(minutes: 1),
  }) async {
    if (!_hasUser) return 0;
    final activeUid = _uid!;
    if (_inFlightFlushUids.contains(activeUid)) {
      if (!respectCooldown) {
        _resyncRequestedUids.add(activeUid);
        _afterFlightCooldownByUid.remove(activeUid);
      } else {
        _afterFlightCooldownByUid[activeUid] = cooldown;
      }
      return 0;
    }

    final now = DateTime.now();
    if (respectCooldown) {
      final last = _lastDeadLetterRecoveryByUid[activeUid];
      if (last != null && now.difference(last) < cooldown) {
        return 0;
      }
    }

    final reactivated = await _queue.retryDeadLetters(uid: activeUid);
    if (reactivated == 0) return 0;

    _lastDeadLetterRecoveryByUid[activeUid] = now;
    return flushPendingOperations(respectCooldown: false);
  }

  Future<void> _flushBeforeRead() async {
    try {
      await flushPendingOperations(respectCooldown: true);
    } catch (e) {
      debugPrint('FirestoreSyncService _flushBeforeRead warning: $e');
    }
  }

  Future<void> _writeProfileRemote(Map<String, dynamic> profileData) async {
    final user = AuthService.instance.currentUser;
    final email = user?.email;
    final nowIso = DateTime.now().toIso8601String();

    await _userDoc().set(
      {
        'uid': _uid,
        'email': ?email,
        'nombre': profileData['nombre'],
        'avatar': profileData['avatar'],
        'ultima_sincronizacion': nowIso,
      },
      SetOptions(merge: true),
    ).timeout(_timeout);

    await _userDoc()
        .collection('data')
        .doc('profile')
        .set(
          {
            ...profileData,
            'email': ?email,
            'uid': _uid,
            'ultima_sincronizacion': nowIso,
          },
          SetOptions(merge: true),
        )
        .timeout(_timeout);
  }

  // ==================== PERFIL ====================

  Future<UserProfile?> getProfile() async {
    if (!_hasUser) return null;
    try {
      final doc = await _userDoc()
          .collection('data')
          .doc('profile')
          .get()
          .timeout(_timeout);
      if (doc.exists && doc.data() != null) {
        final raw = Map<String, dynamic>.from(doc.data()!);
        if (raw['preferencias'] is Map) {
          raw['preferencias'] = _sanitizeProfilePreferences(
            Map<String, dynamic>.from(raw['preferencias'] as Map),
          );
        }
        return UserProfile.fromMap(raw);
      }
    } catch (e) {
      debugPrint('FirestoreSyncService getProfile: $e');
    }
    return null;
  }

  Future<void> saveProfile(UserProfile profile) async {
    if (!_hasUser) return;
    final cleanProfile = profile.copyWith(
      preferencias: _sanitizeProfilePreferences(profile.preferencias),
    );
    final payload = cleanProfile.toMap();
    try {
      await _writeProfileRemote(payload);
    } catch (e) {
      debugPrint('FirestoreSyncService saveProfile enqueued: $e');
      await _queue.enqueue(
        uid: _uid,
        entityType: 'profile',
        entityId: 'profile',
        operation: 'upsert',
        payload: payload,
        errorMessage: e.toString(),
      );
    }
  }

  // ==================== MARCADOR ====================

  Future<Bookmark?> getBookmark() async {
    if (!_hasUser) return null;
    try {
      final doc = await _userDoc()
          .collection('data')
          .doc('bookmark')
          .get()
          .timeout(_timeout);
      if (doc.exists && doc.data() != null) {
        final map = doc.data()!;
        final libroId = map['libro_id'] as int;
        final book = BibleInitialData.books.firstWhere(
          (b) => b.id == libroId,
          orElse: () => BibleInitialData.books.first,
        );
        return Bookmark.fromMap(
          map,
          libroNombre: book.nombre,
          libroAbreviatura: book.abreviatura,
        );
      }
    } catch (e) {
      debugPrint('FirestoreSyncService getBookmark: $e');
    }
    return null;
  }

  Future<void> saveBookmark(Bookmark bookmark) async {
    if (!_hasUser) return;
    final payload = bookmark.toMap();
    try {
      await _userDoc()
          .collection('data')
          .doc('bookmark')
          .set(payload, SetOptions(merge: true))
          .timeout(_timeout);
    } catch (e) {
      debugPrint('FirestoreSyncService saveBookmark enqueued: $e');
      await _queue.enqueue(
        uid: _uid,
        entityType: 'bookmark',
        entityId: 'bookmark',
        operation: 'upsert',
        payload: payload,
        errorMessage: e.toString(),
      );
    }
  }

  // ==================== PASAJES GUARDADOS ====================

  Future<List<SavedPassage>> getSavedPassages({
    String? etiqueta,
    String? editionCode,
    bool rethrowOnError = false,
  }) async {
    if (!_hasUser) return [];
    final normEdition = editionCode?.trim().toUpperCase();
    try {
      // Intentar vaciar eliminaciones/cambios pendientes antes de leer (con cooldown anti-bucle)
      await _flushBeforeRead();
      final deletedIds = await _getDeletedPassageIds();

      final docs = await _readCollectionDocs('passages');
      final list = <SavedPassage>[];
      for (final data in docs) {
        final docId = (data['remote_id'] as String?) ?? '';
        // Respetar tanto tombstones locales como soft-delete remoto (multidispositivo)
        if (data['deleted'] == true ||
            (docId.isNotEmpty && deletedIds.contains(docId))) {
          if (docId.isNotEmpty) {
            await markPassageDeletedLocally(docId);
          }
          continue;
        }
        try {
          final passage = SavedPassage.fromMap(data);
          if (etiqueta != null &&
              etiqueta != 'Todos' &&
              passage.etiqueta != etiqueta) {
            continue;
          }
          if (normEdition != null && passage.editionCode != normEdition) {
            continue;
          }
          list.add(passage);
        } catch (e) {
          // R10: aislar error por documento sin abortar el resto ni modificar/eliminar el documento remoto
          debugPrint(
            'FirestoreSyncService getSavedPassages documento incompatible omitido '
            '(uid=$_uid, docId=${docId.isEmpty ? '<sin_id>' : docId}): $e',
          );
        }
      }
      list.sort((a, b) => b.fechaGuardado.compareTo(a.fechaGuardado));
      return list;
    } catch (e) {
      debugPrint('FirestoreSyncService getSavedPassages: $e');
      if (rethrowOnError) rethrow;
    }
    return [];
  }

  /// Cuenta todos los pasajes activos (no eliminados ni con tombstone) en Firestore,
  /// incluyendo documentos con esquema incompatible para impedir que se eluda la
  /// cuota gratuita (R10).
  Future<int> getActivePassagesCount({Duration? timeout}) async {
    if (!_hasUser) return 0;
    try {
      final deletedIds = await _getDeletedPassageIds();
      final effectiveTimeout = timeout ?? _timeout;
      final docs = await _readCollectionDocs('passages').timeout(effectiveTimeout);
      int count = 0;
      for (final data in docs) {
        final docId = (data['remote_id'] as String?) ?? '';
        if (data['deleted'] == true ||
            (docId.isNotEmpty && deletedIds.contains(docId))) {
          continue;
        }
        count++;
      }
      return count;
    } catch (e) {
      debugPrint('FirestoreSyncService getActivePassagesCount: $e');
      rethrow;
    }
  }

  /// Localiza pasajes guardados en Firestore cuya referencia canónica o rango incluya [canonicalKey].
  Future<List<SavedPassage>> getPassagesByCanonicalKey(String canonicalKey) async {
    if (!_hasUser) return [];
    final VerseIdentity target;
    try {
      target = VerseIdentity.parseCanonicalKey(canonicalKey);
    } catch (_) {
      return [];
    }
    final all = await getSavedPassages(editionCode: target.editionCode);
    return all.where((p) => p.containsIdentity(target)).toList();
  }

  void _validatePassageSelectionOrThrow(SavedPassage passage) {
    if (passage.hasInvalidEmptySelection) {
      throw ArgumentError(
        'FirestoreSyncService savePassage rechazado: verseKeys no puede estar vacío.',
      );
    }
    if (passage.verseKeys != null) {
      final validated = SavedPassage.validateVerseKeys(
        passage.verseKeys!,
        expectedEditionCode: passage.editionCode,
        expectedLibroId: passage.libroId,
      );
      if (_legacyResolver != null) {
        for (final identity in validated) {
          final res = _legacyResolver.resolve(
            LegacyVerseRecord.fromResolved(identity),
          );
          if (res.status != VerseResolutionStatus.valid) {
            throw ArgumentError(
              'FirestoreSyncService savePassage rechazado: '
              '${identity.canonicalKey} no existe en el corpus (${res.reason}).',
            );
          }
        }
      }
    } else if (!passage.isSelectionValid()) {
      throw ArgumentError(
        'FirestoreSyncService savePassage rechazado: rango inválido (${passage.canonicalRangeKey}).',
      );
    }
  }

  /// Registra durablemente la creación o edición de un pasaje guardado en
  /// `SyncQueueService` (*write-ahead*) antes de confirmar al usuario y dispara
  /// la sincronización en background por la cola serializada con control de
  /// revisiones (R1/R5/R8/R9).
  ///
  /// Garantiza que cerrar o recargar la app antes del timeout remoto nunca pierda
  /// la operación, conservando `remote_id`, `verse_keys`, identidades canónicas
  /// y respetando tombstones locales.
  Future<String> enqueueAndSyncPassageUpsert(SavedPassage passage) async {
    if (!_hasUser) return '';

    // Validar selección antes de encolar para impedir estados inválidos
    _validatePassageSelectionOrThrow(passage);

    final docId = (passage.remoteId != null && passage.remoteId!.trim().isNotEmpty)
        ? passage.remoteId!.trim()
        : IdGenerator.deterministicId(
            'psg',
            '${passage.canonicalRangeKey}|${passage.fechaGuardado.toIso8601String()}',
          );

    // Respetar tombstones locales para no resucitar un pasaje eliminado
    final deletedIds = await _getDeletedPassageIds();
    if (deletedIds.contains(docId)) {
      debugPrint(
        'FirestoreSyncService enqueueAndSyncPassageUpsert omitido: $docId tiene tombstone de eliminación.',
      );
      return '';
    }

    final now = passage.updatedAt ?? DateTime.now();
    final nowIso = now.toIso8601String();
    final payload = {
      ...passage
          .copyWith(remoteId: docId, updatedAt: now)
          .toExtendedMap(),
      'uid': _uid,
      'remote_id': docId,
      'updated_at': nowIso,
      'deleted': false,
    };

    await _queue.enqueue(
      uid: _uid,
      entityType: 'passage',
      entityId: docId,
      canonicalKey: passage.canonicalStartKey,
      operation: 'upsert',
      payload: payload,
    );

    unawaited(
      flushPendingOperations(respectCooldown: true).catchError((Object e) {
        debugPrint('FirestoreSyncService enqueueAndSyncPassageUpsert flush: $e');
        return 0;
      }),
    );
    return docId;
  }

  /// Registra durablemente el tombstone local y la eliminación remota de un pasaje
  /// guardado en `SyncQueueService` (*write-ahead*) por `remote_id` y `UID` antes
  /// de confirmar al usuario, disparando la sincronización en background sin
  /// bloquear la interfaz.
  Future<bool> enqueueAndSyncPassageDelete(String docId) async {
    if (!_hasUser) return false;
    final cleanId = docId.trim();
    if (cleanId.isEmpty) return false;

    await markPassageDeletedLocally(cleanId);
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final tombstonePayload = {
      'uid': _uid,
      'remote_id': cleanId,
      'deleted': true,
      'deleted_at': nowIso,
      'updated_at': nowIso,
    };

    await _queue.enqueue(
      uid: _uid,
      entityType: 'passage',
      entityId: cleanId,
      operation: 'delete',
      payload: tombstonePayload,
    );

    unawaited(
      flushPendingOperations(respectCooldown: true).catchError((Object e) {
        debugPrint('FirestoreSyncService enqueueAndSyncPassageDelete flush: $e');
        return 0;
      }),
    );
    return true;
  }

  Future<String> savePassage(SavedPassage passage) async {
    if (!_hasUser) return '';

    // Validar selección antes de escribir o encolar en Firestore
    _validatePassageSelectionOrThrow(passage);

    final docId = (passage.remoteId != null && passage.remoteId!.isNotEmpty)
        ? passage.remoteId!
        : IdGenerator.deterministicId(
            'psg',
            '${passage.canonicalRangeKey}|${passage.fechaGuardado.toIso8601String()}',
          );

    // Respetar tombstones locales para no resucitar un pasaje eliminado
    final deletedIds = await _getDeletedPassageIds();
    if (deletedIds.contains(docId)) {
      debugPrint(
        'FirestoreSyncService savePassage omitido: $docId tiene tombstone de eliminación.',
      );
      return '';
    }

    final now = DateTime.now();
    final nowIso = now.toIso8601String();
    final payload = {
      ...passage
          .copyWith(remoteId: docId, updatedAt: now)
          .toExtendedMap(),
      'uid': _uid,
      'remote_id': docId,
      'updated_at': nowIso,
      'deleted': false,
    };

    try {
      await _writeCollectionDoc('passages', docId, payload);
      return docId;
    } catch (e) {
      debugPrint('FirestoreSyncService savePassage enqueued: $e');
      await _queue.enqueue(
        uid: _uid,
        entityType: 'passage',
        entityId: docId,
        canonicalKey: passage.canonicalStartKey,
        operation: 'upsert',
        payload: payload,
        errorMessage: e.toString(),
      );
      return docId;
    }
  }

  Future<void> deletePassage(String docId) async {
    if (!_hasUser || docId.isEmpty) return;
    await markPassageDeletedLocally(docId);
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final tombstonePayload = {
      'uid': _uid,
      'remote_id': docId,
      'deleted': true,
      'deleted_at': nowIso,
      'updated_at': nowIso,
    };
    try {
      // Soft-delete persistente en Firestore para garantizar propagación multidispositivo
      await _writeCollectionDoc('passages', docId, tombstonePayload);
    } catch (e) {
      debugPrint('FirestoreSyncService deletePassage enqueued: $e');
      await _queue.enqueue(
        uid: _uid,
        entityType: 'passage',
        entityId: docId,
        operation: 'delete',
        payload: tombstonePayload,
        errorMessage: e.toString(),
      );
    }
  }

  // ==================== HISTORIAL ====================

  Future<void> logReading(Map<String, dynamic> logMap) async {
    if (!_hasUser) return;
    final docId = (logMap['remote_id'] as String?) ??
        IdGenerator.deterministicId(
          'hist',
          '${logMap['libro_id']}|${logMap['capitulo']}|${logMap['fecha']}',
        );
    final payload = {...logMap, 'remote_id': docId};

    try {
      final col = _userDoc().collection('history');
      await col.doc(docId).set(payload, SetOptions(merge: true)).timeout(_timeout);

      // Mantener máximo 50 registros
      final allDocs = await col
          .orderBy('fecha', descending: true)
          .get()
          .timeout(_timeout);
      if (allDocs.docs.length > 50) {
        final toDelete = allDocs.docs.sublist(50);
        for (final doc in toDelete) {
          await doc.reference.delete().timeout(_timeout);
        }
      }
    } catch (e) {
      debugPrint('FirestoreSyncService logReading enqueued: $e');
      await _queue.enqueue(
        uid: _uid,
        entityType: 'history',
        entityId: docId,
        operation: 'upsert',
        payload: payload,
        errorMessage: e.toString(),
      );
    }
  }

  Future<List<ReadingHistory>> getReadingHistory({int limit = 30}) async {
    if (!_hasUser) return [];
    try {
      final snap = await _userDoc()
          .collection('history')
          .orderBy('fecha', descending: true)
          .limit(limit)
          .get()
          .timeout(_timeout);

      return snap.docs.map((d) {
        final m = d.data();
        final libroId = m['libro_id'] as int;
        final book = BibleInitialData.books.firstWhere(
          (b) => b.id == libroId,
          orElse: () => BibleInitialData.books.first,
        );
        return ReadingHistory.fromMap(m, libroNombre: book.nombre);
      }).toList();
    } catch (e) {
      debugPrint('FirestoreSyncService getReadingHistory: $e');
    }
    return [];
  }

  // ==================== SUBRAYADOS ====================

  VerseIdentity? _extractWriteIdentity(
    Map<String, dynamic> map,
    VerseIdentity? explicitIdentity,
  ) {
    if (explicitIdentity != null) return explicitIdentity;
    final rawKey = map['canonical_key'] as String?;
    if (rawKey != null && rawKey.trim().isNotEmpty) {
      try {
        return VerseIdentity.parseCanonicalKey(rawKey);
      } catch (_) {
        return null;
      }
    }
    final edition = map['edition_code'] as String?;
    final libroId = map['libro_id'] as int?;
    final capitulo = map['capitulo'] as int?;
    final versiculo = map['versiculo'] as int?;
    if (edition != null &&
        libroId != null &&
        capitulo != null &&
        versiculo != null) {
      try {
        return VerseIdentity(
          editionCode: edition,
          libroId: libroId,
          capitulo: capitulo,
          versiculo: versiculo,
          schemaVersion:
              (map['schema_version'] as int?) ?? VerseIdentity.currentSchemaVersion,
        );
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  bool _isAmbiguousWithoutIdentity(
    Map<String, dynamic> map,
    VerseIdentity? identity,
  ) {
    if (identity != null) return false;
    final rawId = map['versiculo_id'];
    if (rawId is int && VerseIdentity.isLegacyIdAmbiguous(rawId)) {
      return true;
    }
    return false;
  }

  /// Registra durablemente la creación, cambio de color o recreación de un subrayado
  /// en `SyncQueueService` (*write-ahead*) antes de confirmar al usuario y dispara
  /// la sincronización en background por la cola serializada con control de revisiones
  /// (R1/R4/R8/R9).
  ///
  /// Garantiza que cerrar o recargar la app antes del timeout remoto nunca pierda
  /// la operación y conserva `remote_id` determinista, `canonical_key` y `uid`.
  Future<String> enqueueAndSyncHighlightUpsert(
    Map<String, dynamic> hlMap, {
    VerseIdentity? identity,
    Duration cooldown = const Duration(seconds: 5),
  }) async {
    if (!_hasUser) return '';

    final resolvedIdentity = _extractWriteIdentity(hlMap, identity);
    if (_isAmbiguousWithoutIdentity(hlMap, resolvedIdentity)) {
      debugPrint(
        'FirestoreSyncService enqueueAndSyncHighlightUpsert bloqueado: ID legado ambiguo (${hlMap['versiculo_id']}) sin VerseIdentity.',
      );
      return '';
    }

    final versiculoId = hlMap['versiculo_id'] ?? resolvedIdentity?.legacyNumericId;
    final docId = resolvedIdentity != null
        ? resolvedIdentity.remoteDocId('hl')
        : ((hlMap['remote_id'] as String?) ??
            (versiculoId != null
                ? 'hl_v_$versiculoId'
                : IdGenerator.deterministicId(
                    'hl',
                    '${hlMap['versiculo_id']}|${hlMap['color']}|${hlMap['fecha_creacion']}',
                  )));

    final nowIso = DateTime.now().toUtc().toIso8601String();
    final payload = <String, dynamic>{
      ...hlMap,
      'versiculo_id': ?versiculoId,
      if (resolvedIdentity != null) ...{
        'canonical_key': resolvedIdentity.canonicalKey,
        'edition_code': resolvedIdentity.editionCode,
        'schema_version': resolvedIdentity.schemaVersion,
        'libro_id': resolvedIdentity.libroId,
        'capitulo': resolvedIdentity.capitulo,
        'versiculo': resolvedIdentity.versiculo,
      },
      'uid': _uid,
      'remote_id': docId,
      'updated_at': nowIso,
    };

    await _queue.enqueue(
      uid: _uid,
      entityType: 'highlight',
      entityId: docId,
      canonicalKey: resolvedIdentity?.canonicalKey,
      operation: 'upsert',
      payload: payload,
    );

    unawaited(
      flushPendingOperations(respectCooldown: true, cooldown: cooldown)
          .catchError((Object e) {
        debugPrint('FirestoreSyncService enqueueAndSyncHighlightUpsert flush: $e');
        return 0;
      }),
    );
    return docId;
  }

  /// Registra durablemente la eliminación de un subrayado en `SyncQueueService`
  /// (*write-ahead*) usando exclusivamente el ID remoto determinista derivado de
  /// [VerseIdentity], disparando la sincronización en background sin bloquear la UI.
  Future<bool> enqueueAndSyncHighlightDelete(
    VerseIdentity identity, {
    Duration cooldown = const Duration(seconds: 5),
  }) async {
    if (!_hasUser) return false;
    final docId = identity.remoteDocId('hl');
    final nowIso = DateTime.now().toUtc().toIso8601String();

    await _queue.enqueue(
      uid: _uid,
      entityType: 'highlight',
      entityId: docId,
      canonicalKey: identity.canonicalKey,
      operation: 'delete',
      payload: {
        'uid': _uid,
        'remote_id': docId,
        'canonical_key': identity.canonicalKey,
        'edition_code': identity.editionCode,
        'schema_version': identity.schemaVersion,
        'libro_id': identity.libroId,
        'capitulo': identity.capitulo,
        'versiculo': identity.versiculo,
        'deleted_at': nowIso,
        'updated_at': nowIso,
      },
    );

    unawaited(
      flushPendingOperations(respectCooldown: true, cooldown: cooldown)
          .catchError((Object e) {
        debugPrint('FirestoreSyncService enqueueAndSyncHighlightDelete flush: $e');
        return 0;
      }),
    );
    return true;
  }

  /// Guarda un subrayado en `users/{uid}/highlights` utilizando identidad canónica.
  /// - Usa un ID remoto determinista (`hl_<EDICION>_<libro>_<cap>_<vers>`) cuando hay [VerseIdentity],
  ///   garantizando un único documento por versículo, edición y usuario.
  /// - Bloquea la escritura y encolado de IDs legados ambiguos sin [VerseIdentity].
  Future<String> addHighlight(
    Map<String, dynamic> hlMap, {
    VerseIdentity? identity,
  }) async {
    if (!_hasUser) return '';

    final resolvedIdentity = _extractWriteIdentity(hlMap, identity);
    if (_isAmbiguousWithoutIdentity(hlMap, resolvedIdentity)) {
      debugPrint(
        'FirestoreSyncService addHighlight bloqueado: ID legado ambiguo (${hlMap['versiculo_id']}) sin VerseIdentity.',
      );
      return '';
    }

    final versiculoId = hlMap['versiculo_id'] ?? resolvedIdentity?.legacyNumericId;
    final docId = resolvedIdentity != null
        ? resolvedIdentity.remoteDocId('hl')
        : ((hlMap['remote_id'] as String?) ??
            (versiculoId != null
                ? 'hl_v_$versiculoId'
                : IdGenerator.deterministicId(
                    'hl',
                    '${hlMap['versiculo_id']}|${hlMap['color']}|${hlMap['fecha_creacion']}',
                  )));

    final payload = <String, dynamic>{
      ...hlMap,
      'versiculo_id': ?versiculoId,
      if (resolvedIdentity != null) ...{
        'canonical_key': resolvedIdentity.canonicalKey,
        'edition_code': resolvedIdentity.editionCode,
        'schema_version': resolvedIdentity.schemaVersion,
        'libro_id': resolvedIdentity.libroId,
        'capitulo': resolvedIdentity.capitulo,
        'versiculo': resolvedIdentity.versiculo,
      },
      'uid': _uid,
      'remote_id': docId,
      'updated_at': DateTime.now().toIso8601String(),
    };

    try {
      await _writeCollectionDoc('highlights', docId, payload);
      return docId;
    } catch (e) {
      debugPrint('FirestoreSyncService addHighlight enqueued: $e');
      await _queue.enqueue(
        uid: _uid,
        entityType: 'highlight',
        entityId: docId,
        operation: 'upsert',
        payload: payload,
        errorMessage: e.toString(),
      );
      return docId;
    }
  }

  /// Elimina de forma independiente un subrayado en `users/{uid}/highlights/{docId}`
  /// usando exclusivamente el ID remoto determinista derivado de [VerseIdentity].
  Future<bool> deleteHighlight(VerseIdentity identity) async {
    if (!_hasUser) return false;
    final docId = identity.remoteDocId('hl');
    try {
      await _deleteCollectionDoc('highlights', docId);
      return true;
    } catch (e) {
      debugPrint('FirestoreSyncService deleteHighlight enqueued: $e');
      await _queue.enqueue(
        uid: _uid,
        entityType: 'highlight',
        entityId: docId,
        canonicalKey: identity.canonicalKey,
        operation: 'delete',
        payload: {
          'uid': _uid,
          'remote_id': docId,
          'canonical_key': identity.canonicalKey,
          'edition_code': identity.editionCode,
          'schema_version': identity.schemaVersion,
          'libro_id': identity.libroId,
          'capitulo': identity.capitulo,
          'versiculo': identity.versiculo,
        },
        errorMessage: e.toString(),
      );
      return false;
    }
  }

  /// Recupera el subrayado de un versículo por `canonicalKey` dentro de `users/{uid}/highlights`.
  /// - Aislado por UID y edición bíblica.
  /// - Conserva registros históricos inequívocos (vía [LegacyVerseIdResolver]) y nunca asigna ambiguos.
  Future<UserHighlight?> getHighlightByCanonicalKey(String canonicalKey) async {
    if (!_hasUser) return null;
    final VerseIdentity target;
    try {
      target = VerseIdentity.parseCanonicalKey(canonicalKey);
    } catch (_) {
      return null;
    }

    try {
      await _flushBeforeRead();
      final docs = await _readCollectionDocs('highlights');
      final legacyCandidates = <UserHighlight>[];

      for (final data in docs) {
        final docUid = data['uid'] as String?;
        if (docUid != null && docUid != _uid) continue;

        final hl = UserHighlight.fromMap(data);
        if (hl.canonicalKey == target.canonicalKey) {
          return hl;
        }
        if (hl.canonicalKey == null) {
          legacyCandidates.add(hl);
        }
      }

      final resolver = _legacyResolver;
      if (resolver != null) {
        for (final candidate in legacyCandidates) {
          final resolution = candidate.resolveIdentity(
            resolver,
            assumedSchemaVersion: 1,
            assumedEditionCode: target.editionCode,
          );
          if ((resolution.status == VerseResolutionStatus.unambiguous ||
                  resolution.status == VerseResolutionStatus.valid) &&
              resolution.resolved?.canonicalKey == target.canonicalKey) {
            return candidate.applyResolution(resolution);
          }
        }
      }
      return null;
    } catch (e) {
      debugPrint('FirestoreSyncService getHighlightByCanonicalKey: $e');
      return null;
    }
  }

  Future<List<UserHighlight>> getHighlights({
    int? libroId,
    int? capitulo,
    String editionCode = VerseIdentity.defaultEditionCode,
    bool rethrowOnError = false,
  }) async {
    if (!_hasUser) return [];
    final normEdition = editionCode.trim().toUpperCase();

    try {
      await _flushBeforeRead();
      final docs = await _readCollectionDocs('highlights');
      final allHighlights = <UserHighlight>[];
      for (final data in docs) {
        final docUid = data['uid'] as String?;
        if (docUid != null && docUid != _uid) continue;
        try {
          allHighlights.add(UserHighlight.fromMap(data));
        } catch (e) {
          final docId = (data['remote_id'] as String?) ?? '<sin_id>';
          debugPrint(
            'FirestoreSyncService getHighlights documento incompatible omitido '
            '(uid=$_uid, docId=$docId): $e',
          );
        }
      }

      if (libroId != null && capitulo != null) {
        final prefix = '$normEdition:$libroId:$capitulo:';
        final byCanonicalKey = <String, UserHighlight>{};
        final legacyCandidates = <UserHighlight>[];

        for (final h in allHighlights) {
          final key = h.canonicalKey;
          if (key != null) {
            if (key.startsWith(prefix)) {
              byCanonicalKey[key] = h;
            }
          } else {
            legacyCandidates.add(h);
          }
        }

        final resolver = _legacyResolver;
        if (resolver != null) {
          for (final candidate in legacyCandidates) {
            final resolution = candidate.resolveIdentity(
              resolver,
              assumedSchemaVersion: 1,
              assumedEditionCode: normEdition,
            );
            final resolved = resolution.resolved;
            if (resolved != null &&
                (resolution.status == VerseResolutionStatus.unambiguous ||
                    resolution.status == VerseResolutionStatus.valid) &&
                resolved.libroId == libroId &&
                resolved.capitulo == capitulo &&
                resolved.editionCode == normEdition &&
                !byCanonicalKey.containsKey(resolved.canonicalKey)) {
              byCanonicalKey[resolved.canonicalKey] =
                  candidate.applyResolution(resolution);
            }
          }
        } else {
          final primaryPrefix = libroId * 100000 + capitulo * 1000;
          for (final candidate in legacyCandidates) {
            // Bloquear asignación de IDs legados ambiguos cuando no hay canonical_key
            if (VerseIdentity.isLegacyIdAmbiguous(candidate.versiculoId)) {
              continue;
            }
            if (candidate.versiculoId >= primaryPrefix &&
                candidate.versiculoId < primaryPrefix + 1000) {
              final vNum = candidate.versiculoId % 1000;
              final key = '$normEdition:$libroId:$capitulo:$vNum';
              byCanonicalKey.putIfAbsent(key, () => candidate);
            }
          }
        }

        final filtered = byCanonicalKey.values.toList()
          ..sort((a, b) => a.fechaCreacion.compareTo(b.fechaCreacion));
        return filtered;
      }

      // Sin filtro de capítulo: devolver todos los de la edición o históricos intactos
      final filteredAll = allHighlights.where((h) {
        if (h.editionCode != null) return h.editionCode == normEdition;
        return true;
      }).toList()
        ..sort((a, b) => a.fechaCreacion.compareTo(b.fechaCreacion));
      return filteredAll;
    } catch (e) {
      debugPrint('FirestoreSyncService getHighlights: $e');
      if (rethrowOnError) rethrow;
      return [];
    }
  }

  // ==================== NOTAS ====================

  /// Registra durablemente una nota en `SyncQueueService` (write-ahead) **antes**
  /// de confirmar el guardado al usuario y dispara el envío en background por la
  /// cola serializada con control de revisiones (R1/R4/R5).
  ///
  /// Garantiza que cerrar la app antes del timeout remoto nunca pierda la
  /// sincronización, evitando escrituras paralelas tardías fuera de orden.
  Future<String> enqueueAndSyncNoteUpsert(
    Map<String, dynamic> noteMap, {
    VerseIdentity? identity,
  }) async {
    if (!_hasUser) return '';

    final resolvedIdentity = _extractWriteIdentity(noteMap, identity);
    if (_isAmbiguousWithoutIdentity(noteMap, resolvedIdentity)) {
      debugPrint(
        'FirestoreSyncService enqueueAndSyncNoteUpsert bloqueado: ID legado ambiguo (${noteMap['versiculo_id']}) sin VerseIdentity.',
      );
      return '';
    }

    final versiculoId =
        noteMap['versiculo_id'] ?? resolvedIdentity?.legacyNumericId;
    final createdAt = (noteMap['fecha_creacion'] as String?) ??
        DateTime.now().toIso8601String();
    final rawRemoteId = noteMap['remote_id'] as String?;
    final docId = (rawRemoteId != null && rawRemoteId.trim().isNotEmpty)
        ? rawRemoteId.trim()
        : IdGenerator.deterministicId(
            'note',
            '${resolvedIdentity?.canonicalKey ?? versiculoId}|${noteMap['contenido'] ?? ''}|$createdAt',
          );

    final payload = <String, dynamic>{
      ...noteMap,
      'versiculo_id': ?versiculoId,
      if (resolvedIdentity != null) ...{
        'canonical_key': resolvedIdentity.canonicalKey,
        'edition_code': resolvedIdentity.editionCode,
        'schema_version': resolvedIdentity.schemaVersion,
        'libro_id': resolvedIdentity.libroId,
        'capitulo': resolvedIdentity.capitulo,
        'versiculo': resolvedIdentity.versiculo,
      },
      'uid': _uid,
      'remote_id': docId,
      'fecha_creacion': createdAt,
      'fecha_modificacion': (noteMap['fecha_modificacion'] as String?) ??
          DateTime.now().toIso8601String(),
    };

    await _queue.enqueue(
      uid: _uid,
      entityType: 'note',
      entityId: docId,
      canonicalKey: resolvedIdentity?.canonicalKey,
      operation: 'upsert',
      payload: payload,
    );

    unawaited(
      flushPendingOperations(respectCooldown: false).catchError((Object e) {
        debugPrint('FirestoreSyncService enqueueAndSyncNoteUpsert flush: $e');
        return 0;
      }),
    );
    return docId;
  }

  /// Registra durablemente la edición de una nota en `SyncQueueService` (write-ahead)
  /// antes de confirmar al usuario y sincroniza por la cola serializada con control
  /// de revisiones para impedir pérdida de ediciones recientes o escrituras tardías.
  Future<bool> enqueueAndSyncNoteUpdate({
    required String remoteId,
    required VerseIdentity identity,
    required String contenido,
    DateTime? fechaCreacion,
  }) async {
    if (!_hasUser) return false;
    final cleanId = remoteId.trim();
    if (cleanId.isEmpty) return false;

    final nowIso = DateTime.now().toIso8601String();
    final payload = <String, dynamic>{
      'uid': _uid,
      'remote_id': cleanId,
      'versiculo_id': identity.legacyNumericId,
      'canonical_key': identity.canonicalKey,
      'edition_code': identity.editionCode,
      'schema_version': identity.schemaVersion,
      'libro_id': identity.libroId,
      'capitulo': identity.capitulo,
      'versiculo': identity.versiculo,
      'contenido': contenido,
      if (fechaCreacion != null)
        'fecha_creacion': fechaCreacion.toIso8601String(),
      'fecha_modificacion': nowIso,
    };

    await _queue.enqueue(
      uid: _uid,
      entityType: 'note',
      entityId: cleanId,
      canonicalKey: identity.canonicalKey,
      operation: 'upsert',
      payload: payload,
    );

    unawaited(
      flushPendingOperations(respectCooldown: false).catchError((Object e) {
        debugPrint('FirestoreSyncService enqueueAndSyncNoteUpdate flush: $e');
        return 0;
      }),
    );
    return true;
  }

  /// Registra durablemente la eliminación de una nota en `SyncQueueService`
  /// (write-ahead) por `remote_id` y `UID` antes de confirmar al usuario y
  /// dispara la sincronización en background sin bloquear la interfaz.
  Future<bool> enqueueAndSyncNoteDelete({
    required String remoteId,
    VerseIdentity? identity,
  }) async {
    if (!_hasUser) return false;
    final cleanId = remoteId.trim();
    if (cleanId.isEmpty) return false;

    final nowIso = DateTime.now().toUtc().toIso8601String();
    await _queue.enqueue(
      uid: _uid,
      entityType: 'note',
      entityId: cleanId,
      canonicalKey: identity?.canonicalKey,
      operation: 'delete',
      payload: {
        'uid': _uid,
        'remote_id': cleanId,
        if (identity != null) 'canonical_key': identity.canonicalKey,
        'deleted_at': nowIso,
      },
    );

    unawaited(
      flushPendingOperations(respectCooldown: false).catchError((Object e) {
        debugPrint('FirestoreSyncService enqueueAndSyncNoteDelete flush: $e');
        return 0;
      }),
    );
    return true;
  }

  /// Guarda una nota en `users/{uid}/notes` utilizando identidad canónica.
  /// - Genera un ID remoto único y estable ante reintentos (conserva `remote_id` si existe
  ///   o deriva un ID determinista a partir de identidad + contenido + fecha de creación).
  /// - Bloquea la escritura y encolado de IDs legados ambiguos sin [VerseIdentity].
  Future<String> addNote(
    Map<String, dynamic> noteMap, {
    VerseIdentity? identity,
  }) async {
    if (!_hasUser) return '';

    final resolvedIdentity = _extractWriteIdentity(noteMap, identity);
    if (_isAmbiguousWithoutIdentity(noteMap, resolvedIdentity)) {
      debugPrint(
        'FirestoreSyncService addNote bloqueado: ID legado ambiguo (${noteMap['versiculo_id']}) sin VerseIdentity.',
      );
      return '';
    }

    final versiculoId = noteMap['versiculo_id'] ?? resolvedIdentity?.legacyNumericId;
    final createdAt = (noteMap['fecha_creacion'] as String?) ??
        DateTime.now().toIso8601String();
    final rawRemoteId = noteMap['remote_id'] as String?;
    final docId = (rawRemoteId != null && rawRemoteId.trim().isNotEmpty)
        ? rawRemoteId.trim()
        : IdGenerator.deterministicId(
            'note',
            '${resolvedIdentity?.canonicalKey ?? versiculoId}|${noteMap['contenido'] ?? ''}|$createdAt',
          );

    final payload = <String, dynamic>{
      ...noteMap,
      'versiculo_id': ?versiculoId,
      if (resolvedIdentity != null) ...{
        'canonical_key': resolvedIdentity.canonicalKey,
        'edition_code': resolvedIdentity.editionCode,
        'schema_version': resolvedIdentity.schemaVersion,
        'libro_id': resolvedIdentity.libroId,
        'capitulo': resolvedIdentity.capitulo,
        'versiculo': resolvedIdentity.versiculo,
      },
      'uid': _uid,
      'remote_id': docId,
      'fecha_creacion': createdAt,
      'fecha_modificacion':
          (noteMap['fecha_modificacion'] as String?) ?? DateTime.now().toIso8601String(),
    };

    try {
      await _writeCollectionDoc('notes', docId, payload);
      return docId;
    } catch (e) {
      debugPrint('FirestoreSyncService addNote enqueued: $e');
      await _queue.enqueue(
        uid: _uid,
        entityType: 'note',
        entityId: docId,
        operation: 'upsert',
        payload: payload,
        errorMessage: e.toString(),
      );
      return docId;
    }
  }

  /// Edita el contenido de una nota existente en `users/{uid}/notes/{remoteId}`
  /// preservando exactamente el mismo `remote_id` y la misma identidad canónica.
  Future<bool> updateNote({
    required String remoteId,
    required VerseIdentity identity,
    required String contenido,
    DateTime? fechaCreacion,
  }) async {
    if (!_hasUser) return false;
    final cleanId = remoteId.trim();
    if (cleanId.isEmpty) return false;

    final nowIso = DateTime.now().toIso8601String();
    final payload = <String, dynamic>{
      'uid': _uid,
      'remote_id': cleanId,
      'versiculo_id': identity.legacyNumericId,
      'canonical_key': identity.canonicalKey,
      'edition_code': identity.editionCode,
      'schema_version': identity.schemaVersion,
      'libro_id': identity.libroId,
      'capitulo': identity.capitulo,
      'versiculo': identity.versiculo,
      'contenido': contenido,
      if (fechaCreacion != null)
        'fecha_creacion': fechaCreacion.toIso8601String(),
      'fecha_modificacion': nowIso,
    };

    try {
      await _writeCollectionDoc('notes', cleanId, payload);
      return true;
    } catch (e) {
      debugPrint('FirestoreSyncService updateNote enqueued: $e');
      await _queue.enqueue(
        uid: _uid,
        entityType: 'note',
        entityId: cleanId,
        canonicalKey: identity.canonicalKey,
        operation: 'upsert',
        payload: payload,
        errorMessage: e.toString(),
      );
      return false;
    }
  }

  /// Elimina una nota específica en `users/{uid}/notes/{remoteId}` usando su `remote_id` estable.
  Future<bool> deleteNote({
    required String remoteId,
    VerseIdentity? identity,
  }) async {
    if (!_hasUser) return false;
    final cleanId = remoteId.trim();
    if (cleanId.isEmpty) return false;

    try {
      await _deleteCollectionDoc('notes', cleanId);
      return true;
    } catch (e) {
      debugPrint('FirestoreSyncService deleteNote enqueued: $e');
      await _queue.enqueue(
        uid: _uid,
        entityType: 'note',
        entityId: cleanId,
        canonicalKey: identity?.canonicalKey,
        operation: 'delete',
        payload: {
          'uid': _uid,
          'remote_id': cleanId,
          if (identity != null) 'canonical_key': identity.canonicalKey,
        },
        errorMessage: e.toString(),
      );
      return false;
    }
  }

  /// Recupera todas las notas de un versículo por `canonicalKey` dentro de `users/{uid}/notes`.
  /// - Aislado por UID y edición bíblica.
  /// - Recupera históricos inequívocos vía [LegacyVerseIdResolver] y jamás asigna ambiguos.
  Future<List<UserNote>> getNotesByCanonicalKey(String canonicalKey) async {
    if (!_hasUser) return [];
    final VerseIdentity target;
    try {
      target = VerseIdentity.parseCanonicalKey(canonicalKey);
    } catch (_) {
      return [];
    }

    try {
      await _flushBeforeRead();
      final docs = await _readCollectionDocs('notes');
      final results = <UserNote>[];
      final legacyCandidates = <UserNote>[];

      for (final data in docs) {
        final docUid = data['uid'] as String?;
        if (docUid != null && docUid != _uid) continue;

        try {
          final note = UserNote.fromMap(data);
          if (note.canonicalKey == target.canonicalKey) {
            results.add(note);
          } else if (note.canonicalKey == null) {
            legacyCandidates.add(note);
          }
        } catch (e) {
          final docId = (data['remote_id'] as String?) ?? '<sin_id>';
          debugPrint(
            'FirestoreSyncService getNotesByCanonicalKey documento incompatible omitido '
            '(uid=$_uid, docId=$docId): $e',
          );
        }
      }

      final resolver = _legacyResolver;
      if (resolver != null) {
        for (final candidate in legacyCandidates) {
          final resolution = candidate.resolveIdentity(
            resolver,
            assumedSchemaVersion: 1,
            assumedEditionCode: target.editionCode,
          );
          if ((resolution.status == VerseResolutionStatus.unambiguous ||
                  resolution.status == VerseResolutionStatus.valid) &&
              resolution.resolved?.canonicalKey == target.canonicalKey) {
            results.add(candidate.applyResolution(resolution));
          }
        }
      }

      results.sort((a, b) => b.fechaModificacion.compareTo(a.fechaModificacion));
      return results;
    } catch (e) {
      debugPrint('FirestoreSyncService getNotesByCanonicalKey: $e');
      return [];
    }
  }

  Future<List<UserNote>> getNotes({
    String? editionCode,
    bool rethrowOnError = false,
  }) async {
    if (!_hasUser) return [];
    final normEdition = editionCode?.trim().toUpperCase();

    try {
      await _flushBeforeRead();
      final docs = await _readCollectionDocs('notes');
      final resolver = _legacyResolver;
      final list = <UserNote>[];

      for (final data in docs) {
        final docUid = data['uid'] as String?;
        if (docUid != null && docUid != _uid) continue;

        try {
          var note = UserNote.fromMap(data);
          if (note.canonicalKey == null && resolver != null) {
            final resolution = note.resolveIdentity(
              resolver,
              assumedSchemaVersion: 1,
              assumedEditionCode: normEdition ?? VerseIdentity.defaultEditionCode,
            );
            note = note.applyResolution(resolution);
          }

          if (normEdition != null) {
            if (note.editionCode == normEdition) {
              list.add(note);
            }
          } else {
            list.add(note);
          }
        } catch (e) {
          final docId = (data['remote_id'] as String?) ?? '<sin_id>';
          debugPrint(
            'FirestoreSyncService getNotes documento incompatible omitido '
            '(uid=$_uid, docId=$docId): $e',
          );
        }
      }

      list.sort((a, b) => b.fechaModificacion.compareTo(a.fechaModificacion));
      return list;
    } catch (e) {
      debugPrint('FirestoreSyncService getNotes: $e');
      if (rethrowOnError) rethrow;
      return [];
    }
  }

  Future<int> getAnnotationsCount({Duration? timeout}) async {
    if (!_hasUser) return 0;
    final effectiveTimeout = timeout ?? _effectiveTimeout;
    try {
      final results = await Future.wait<List<Map<String, dynamic>>>([
        _readCollectionDocs('notes').timeout(effectiveTimeout),
        _readCollectionDocs('highlights').timeout(effectiveTimeout),
      ]);
      final noteIds = <String>{};
      for (final d in results[0]) {
        final docUid = d['uid'] as String?;
        if (docUid != null && docUid != _uid) continue;
        final rid = (d['remote_id'] as String?)?.trim();
        noteIds.add((rid != null && rid.isNotEmpty) ? rid : d.hashCode.toString());
      }
      final hlIds = <String>{};
      for (final d in results[1]) {
        final docUid = d['uid'] as String?;
        if (docUid != null && docUid != _uid) continue;
        final rid = (d['remote_id'] as String?)?.trim();
        hlIds.add((rid != null && rid.isNotEmpty) ? rid : d.hashCode.toString());
      }

      // Aplicar operaciones pendientes locales para reflejar borrados/altas inmediatas
      final pending = await _queue.loadQueue(uid: _uid);
      for (final op in pending) {
        if (op.requiresManualReview) continue;
        if (op.entityType == 'note') {
          if (op.operation == 'delete') {
            noteIds.remove(op.entityId);
          } else if (op.operation == 'upsert') {
            noteIds.add(op.entityId);
          }
        } else if (op.entityType == 'highlight') {
          if (op.operation == 'delete') {
            hlIds.remove(op.entityId);
          } else if (op.operation == 'upsert') {
            hlIds.add(op.entityId);
          }
        }
      }
      return noteIds.length + hlIds.length;
    } catch (e) {
      debugPrint('FirestoreSyncService getAnnotationsCount: $e');
      return 0;
    }
  }

  // ==================== INTERESADOS EN «CUSTODIO DE LA PALABRA» ====================

  Future<void> registerCustodioInterest({
    String? emailOverride,
    String? nombreOverride,
  }) async {
    final user = AuthService.instance.currentUser;
    final email = emailOverride ?? user?.email ?? 'sin_correo';
    final nombre = nombreOverride ?? user?.displayName ?? 'Usuario Verbum';
    final nowIso = DateTime.now().toIso8601String();

    final payload = {
      'uid': _uid ?? 'invitado',
      'email': email,
      'nombre': nombre,
      'interesado_custodio': true,
      'fecha_clic_custodio': nowIso,
    };

    if (_hasUser) {
      try {
        await _userDoc()
            .set(payload, SetOptions(merge: true))
            .timeout(_timeout);

        await _userDoc()
            .collection('data')
            .doc('custodio_waitlist')
            .set(payload, SetOptions(merge: true))
            .timeout(_timeout);
      } catch (e) {
        debugPrint('FirestoreSyncService registerCustodioInterest userDoc: $e');
      }
    }

    try {
      final docId = _uid ?? email.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      await _db
          .collection('custodio_interesados')
          .doc(docId)
          .set(payload, SetOptions(merge: true))
          .timeout(_timeout);
    } catch (e) {
      debugPrint('FirestoreSyncService registerCustodioInterest waitlist: $e');
    }
  }

  // ==================== MIGRACIÓN LOCAL → FIRESTORE (IDEMPOTENTE) ====================

  /// Migra datos locales (SharedPreferences) a Firestore de forma estrictamente idempotente.
  /// Usa IDs deterministas con `.doc(id).set(..., merge: true)` y bandera por usuario
  /// para garantizar que ejecuciones repetidas jamás dupliquen información.
  Future<void> migrateLocalToFirestore() async {
    if (!_hasUser) return;

    final uid = _uid!;
    final migrationFlagKey = 'verbum_migrated_v2_$uid';

    try {
      // Primero procesar cualquier operación pendiente en cola offline
      await flushPendingOperations();

      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(migrationFlagKey) == true) {
        return;
      }

      // 1. Perfil y metadatos de cuenta
      final profileJson = prefs.getString('verbum_profile');
      if (profileJson != null) {
        try {
          final map = jsonDecode(profileJson) as Map<String, dynamic>;
          final profile = UserProfile.fromMap(map);
          final existing = await getProfile();
          await saveProfile(existing ?? profile);
        } catch (e) {
          debugPrint('migrateLocalToFirestore profile error: $e');
        }
      } else {
        final existing = await getProfile();
        if (existing != null) {
          await saveProfile(existing);
        }
      }

      // 2. Marcador
      final bmJson = prefs.getString('verbum_bookmark');
      if (bmJson != null) {
        try {
          final map = jsonDecode(bmJson) as Map<String, dynamic>;
          final bookmark = Bookmark.fromMap(map);
          final existing = await getBookmark();
          if (existing == null) {
            await saveBookmark(bookmark);
          }
        } catch (e) {
          debugPrint('migrateLocalToFirestore bookmark error: $e');
        }
      }

      // 3. Pasajes guardados (ID determinista + respeto de tombstones)
      final deletedIds = await _getDeletedPassageIds();
      final passagesList = prefs.getStringList('verbum_saved_passages') ?? [];
      for (final pStr in passagesList) {
        try {
          final map = jsonDecode(pStr) as Map<String, dynamic>;
          final passage = SavedPassage.fromMap(map);
          final remoteId = passage.remoteId ??
              IdGenerator.deterministicId(
                'psg',
                '${passage.libroId}|${passage.capituloInicio}|${passage.versiculoInicio}|${passage.fechaGuardado.toIso8601String()}',
              );
          if (deletedIds.contains(remoteId)) continue;
          await savePassage(passage.copyWith(remoteId: remoteId));
        } catch (e) {
          debugPrint('migrateLocalToFirestore passage error: $e');
        }
      }

      // 4. Historial (ID determinista)
      final historyList = prefs.getStringList('verbum_history') ?? [];
      for (final hStr in historyList) {
        try {
          final map = jsonDecode(hStr) as Map<String, dynamic>;
          await logReading(map);
        } catch (e) {
          debugPrint('migrateLocalToFirestore history error: $e');
        }
      }

      // 5. Subrayados (ID determinista — sin duplicados)
      final hlList = prefs.getStringList('verbum_highlights') ?? [];
      for (final hlStr in hlList) {
        try {
          final map = jsonDecode(hlStr) as Map<String, dynamic>;
          await addHighlight(map);
        } catch (e) {
          debugPrint('migrateLocalToFirestore highlight error: $e');
        }
      }

      // 6. Notas (ID determinista — sin duplicados)
      final notesList = prefs.getStringList('verbum_notes') ?? [];
      for (final nStr in notesList) {
        try {
          final map = jsonDecode(nStr) as Map<String, dynamic>;
          await addNote(map);
        } catch (e) {
          debugPrint('migrateLocalToFirestore note error: $e');
        }
      }

      // Solo marcar migración completada si no quedaron operaciones pendientes en cola
      final remainingQueue = await _queue.loadQueue(uid: uid);
      if (remainingQueue.isEmpty) {
        await prefs.setBool(migrationFlagKey, true);
        debugPrint('FirestoreSyncService: migración idempotente v2 completada');
      } else {
        debugPrint(
          'FirestoreSyncService: migración parcial (${remainingQueue.length} pendientes en cola); se reanudará automáticamente',
        );
      }
    } catch (e) {
      debugPrint('FirestoreSyncService migrateLocalToFirestore error: $e');
    }
  }
}
