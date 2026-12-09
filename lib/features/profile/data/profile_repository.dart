import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import '../../../core/database/database_helper.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/entitlement_service.dart';
import '../../../core/services/firestore_sync_service.dart';
import '../../../core/services/sync_queue_service.dart';
import '../../../core/utils/id_generator.dart';
import '../../../core/utils/legacy_verse_id_resolver.dart';
import '../../../core/utils/verse_identity.dart';
import '../../bible/data/bible_initial_data.dart';
import '../models/bookmark.dart';
import '../models/reading_history.dart';
import '../models/saved_passage.dart';
import '../models/user_annotation.dart';
import '../models/user_profile.dart';

/// Excepción lanzada cuando un usuario en Camino Abierto alcanza el límite gratuito.
class PlanLimitExceededException implements Exception {
  final String feature;
  final int limit;
  const PlanLimitExceededException({required this.feature, required this.limit});

  @override
  String toString() {
    if (limit > VerbumPlanLimits.maxFreeAnnotations) {
      return 'Has alcanzado la cuota vigente de Custodio de la Palabra ($limit $feature).';
    }
    return 'Has alcanzado el límite de Camino Abierto ($limit $feature).';
  }
}

class ProfileRepository {
  final DatabaseHelper _dbHelper;
  final Database? _databaseOverride;
  final LegacyVerseIdResolver? _legacyResolver;
  final bool? _isAuthenticatedOverride;
  final String? _uidOverride;
  final FirestoreSyncService? _firestoreOverride;
  final Future<UserEntitlement> Function()? _entitlementProviderOverride;
  final Duration _entitlementTimeout;

  ProfileRepository({
    DatabaseHelper? dbHelper,
    Database? databaseOverride,
    LegacyVerseIdResolver? legacyResolver,
    bool? isAuthenticatedOverride,
    String? uidOverride,
    FirestoreSyncService? firestoreSyncService,
    Future<UserEntitlement> Function()? entitlementProvider,
    Duration entitlementTimeout = const Duration(seconds: 2),
  })  : _dbHelper = dbHelper ?? DatabaseHelper.instance,
        _databaseOverride = databaseOverride,
        _legacyResolver = legacyResolver,
        _isAuthenticatedOverride = isAuthenticatedOverride,
        _uidOverride = uidOverride,
        _firestoreOverride = firestoreSyncService,
        _entitlementProviderOverride = entitlementProvider,
        _entitlementTimeout = entitlementTimeout;

  bool get _isAuthenticated =>
      _isAuthenticatedOverride ?? AuthService.instance.isSignedIn;
  String? get _currentUid => _uidOverride ?? AuthService.instance.uid;
  FirestoreSyncService get _firestore =>
      _firestoreOverride ?? FirestoreSyncService.instance;

  final Set<String> _hydratedRemotePassagesUids = <String>{};
  final Set<String> _hydratedRemoteNotesUids = <String>{};
  final Set<String> _hydratedRemoteHighlightChapters = <String>{};

  static String highlightsPrefsKeyForUid(String uid) => 'verbum_highlights_$uid';
  static String notesPrefsKeyForUid(String uid) => 'verbum_notes_$uid';
  static String passagesPrefsKeyForUid(String uid) => 'verbum_saved_passages_$uid';
  static String deletedPassagesPrefsKeyForUid(String uid) =>
      FirestoreSyncService.deletedPassagesPrefsKeyForUid(uid);

  Future<Database?> _getDatabase() async =>
      _databaseOverride ?? await _dbHelper.database;

  // ==================== LIMPIEZA AL CERRAR SESIÓN (VOLVER A CERO) ====================

  /// Limpia la caché local visible de sesión para que la interfaz vuelva a cero
  /// al cerrar sesión, conservando intactos los tombstones locales y la cola de
  /// operaciones pendientes (ambos estrictamente aislados por UID).
  Future<void> clearLocalUserData() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('verbum_profile');
      await prefs.remove('verbum_bookmark');
      await prefs.remove('verbum_saved_passages');
      await prefs.remove('verbum_history');
      await prefs.remove('verbum_highlights');
      await prefs.remove('verbum_notes');
      final uid = _currentUid;
      if (uid != null && uid.isNotEmpty) {
        await prefs.remove(highlightsPrefsKeyForUid(uid));
        await prefs.remove(notesPrefsKeyForUid(uid));
        await prefs.remove(passagesPrefsKeyForUid(uid));
        // Consolidar tombstones históricos en la clave unificada sin eliminarlos
        await FirestoreSyncService.getDeletedPassageIdsForUid(uid);
        _firestore.cancelPendingSyncForUid(uid);
        _hydratedRemotePassagesUids.remove(uid);
        _hydratedRemoteNotesUids.remove(uid);
        _hydratedRemoteHighlightChapters.removeWhere((k) => k.startsWith('$uid:'));
      }
      SyncQueueService.instance.resetTransientState();

      final db = await _getDatabase();
      if (db != null) {
        await db.delete('perfil');
        await db.delete('marcador_lectura');
        await db.delete('pasajes_guardados');
        await db.delete('historial_lectura');
        await db.delete('subrayados');
        await db.delete('notas');
      }
    } catch (e) {
      debugPrint('ProfileRepository clearLocalUserData warning: $e');
    }
  }

  // ==================== PERFIL DE USUARIO ====================

  Future<UserProfile> getProfile() async {
    final defaultProfile = UserProfile(
      id: 1,
      nombre: _isAuthenticated
          ? (AuthService.instance.currentUser?.displayName ??
              AuthService.instance.currentUser?.email?.split('@').first ??
              'Lector Verbum')
          : 'Lector Verbum',
      avatar: '✝️',
      fechaCreacion: DateTime.now(),
      preferencias: {
        'fontSize': 18.0,
        'themeMode': 'system',
        'readerFont': 'Merriweather',
      },
    );

    // Si NO hay sesión iniciada, la app permanece en estado cero (Invitado)
    if (!_isAuthenticated) {
      return defaultProfile;
    }

    // 1. Si hay usuario autenticado, consultar Firestore primero
    try {
      final cloudProfile = await _firestore.getProfile();
      if (cloudProfile != null) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('verbum_profile', jsonEncode(cloudProfile.toMap()));
        return cloudProfile;
      }
    } catch (e) {
      debugPrint('ProfileRepository getProfile Firestore fallback: $e');
    }

    // 2. Si es un usuario autenticado nuevo en Firestore, inicializar su perfil limpio y marcador en Génesis 1:1
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('verbum_profile', jsonEncode(defaultProfile.toMap()));
    unawaited(_firestore.saveProfile(defaultProfile));
    unawaited(_firestore.saveBookmark(_defaultZeroBookmark()));

    return defaultProfile;
  }

  Future<void> updateProfile(UserProfile profile) async {
    final db = await _dbHelper.database;
    if (db != null) {
      try {
        await db.update(
          'perfil',
          profile.toMap(),
          where: 'id = ?',
          whereArgs: [profile.id],
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      } catch (_) {}
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('verbum_profile', jsonEncode(profile.toMap()));

    if (_isAuthenticated) {
      unawaited(_firestore.saveProfile(profile));
    }
  }

  // ==================== MARCADOR DE LECTURA CONTINUA ====================

  Bookmark _defaultZeroBookmark() {
    return Bookmark(
      perfilId: 1,
      libroId: 1,
      capitulo: 1,
      versiculo: 1,
      modo: 'continuo',
      fechaActualizacion: DateTime.now(),
      libroNombre: 'Génesis',
      libroAbreviatura: 'Gn',
    );
  }

  bool _isLegacySeedBookmark(Bookmark bm) {
    return bm.libroId == 43 && bm.capitulo == 5 && bm.versiculo == 21;
  }

  Future<Bookmark?> getBookmark() async {
    // Si no ha iniciado sesión, el Modo Corrido empieza siempre en cero (Génesis 1:1)
    if (!_isAuthenticated) {
      return _defaultZeroBookmark();
    }

    // 1. Firestore si autenticado
    try {
      final cloudBookmark = await _firestore.getBookmark();
      if (cloudBookmark != null) {
        if (_isLegacySeedBookmark(cloudBookmark)) {
          final zero = _defaultZeroBookmark();
          unawaited(saveBookmark(zero));
          return zero;
        }
        return cloudBookmark;
      }
    } catch (e) {
      debugPrint('ProfileRepository getBookmark Firestore fallback: $e');
    }

    // 2. Respaldo local (solo para la sesión activa)
    final prefs = await SharedPreferences.getInstance();
    final bmJson = prefs.getString('verbum_bookmark');
    if (bmJson != null) {
      try {
        final map = jsonDecode(bmJson) as Map<String, dynamic>;
        final libroId = map['libro_id'] as int;
        final book = BibleInitialData.books.firstWhere(
          (b) => b.id == libroId,
          orElse: () => BibleInitialData.books.first,
        );
        final bm = Bookmark.fromMap(
          map,
          libroNombre: book.nombre,
          libroAbreviatura: book.abreviatura,
        );
        if (_isLegacySeedBookmark(bm)) {
          final zero = _defaultZeroBookmark();
          unawaited(saveBookmark(zero));
          return zero;
        }
        return bm;
      } catch (_) {}
    }

    return _defaultZeroBookmark();
  }

  Future<void> saveBookmark(Bookmark bookmark) async {
    if (!_isAuthenticated) return;

    final db = await _dbHelper.database;
    if (db != null) {
      try {
        await db.insert(
          'marcador_lectura',
          bookmark.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      } catch (_) {}
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('verbum_bookmark', jsonEncode(bookmark.toMap()));

    unawaited(_firestore.saveBookmark(bookmark));
  }

  // ==================== PASAJES GUARDADOS (REQUIERE SESIÓN) ====================

  Future<bool> _hasPendingPassageOps(String? uid) async {
    final cleanUid = uid?.trim();
    if (cleanUid == null || cleanUid.isEmpty) return false;
    final pending = await SyncQueueService.instance.loadQueue(uid: cleanUid);
    return pending.any(
      (op) => op.entityType == 'passage' && !op.requiresManualReview,
    );
  }

  /// Reconcilia una lista de pasajes guardados con las operaciones pendientes en
  /// `SyncQueueService` y los tombstones locales para garantizar consistencia
  /// inmediata (*read-your-own-writes*) sin esperar a Firestore ni F5 (R9).
  Future<List<SavedPassage>> _applyPendingPassageQueueOverlay(
    List<SavedPassage> basePassages, {
    required String? uid,
    String? etiqueta,
    String? editionCode,
    Set<String>? deletedIds,
  }) async {
    final cleanUid = uid?.trim();
    final normEdition = editionCode?.trim().toUpperCase();
    final tombstoneIds = <String>{
      if (deletedIds != null) ...deletedIds,
      if (deletedIds == null && cleanUid != null && cleanUid.isNotEmpty)
        ...await FirestoreSyncService.getDeletedPassageIdsForUid(cleanUid),
    };

    final effectiveDeletedIds = <String>{...tombstoneIds};
    final upsertsByRemoteId = <String, SavedPassage>{};

    if (cleanUid != null && cleanUid.isNotEmpty) {
      final pending = await SyncQueueService.instance.loadQueue(uid: cleanUid);
      final passageOps = pending
          .where((op) => op.entityType == 'passage' && !op.requiresManualReview)
          .toList();
      for (final op in passageOps) {
        if (op.operation == 'delete') {
          effectiveDeletedIds.add(op.entityId);
          upsertsByRemoteId.remove(op.entityId);
        } else if (op.operation == 'upsert') {
          if (tombstoneIds.contains(op.entityId)) continue;
          effectiveDeletedIds.remove(op.entityId);
          try {
            final mergedMap = Map<String, dynamic>.from(op.payload)
              ..['remote_id'] = op.entityId;
            upsertsByRemoteId[op.entityId] = SavedPassage.fromMap(mergedMap);
          } catch (_) {}
        }
      }
    }

    bool matchesFilters(SavedPassage p) {
      if (etiqueta != null && etiqueta != 'Todos' && p.etiqueta != etiqueta) {
        return false;
      }
      if (normEdition != null && p.editionCode != normEdition) {
        return false;
      }
      return true;
    }

    final result = <SavedPassage>[];
    final seenRemoteIds = <String>{};
    for (final passage in basePassages) {
      final rid = passage.remoteId?.trim();
      if (rid != null && rid.isNotEmpty) {
        if (effectiveDeletedIds.contains(rid)) continue;
        if (upsertsByRemoteId.containsKey(rid)) {
          final updated = upsertsByRemoteId.remove(rid)!;
          seenRemoteIds.add(rid);
          if (matchesFilters(updated)) {
            result.add(updated);
          }
          continue;
        }
        seenRemoteIds.add(rid);
      }
      if (matchesFilters(passage)) {
        result.add(passage);
      }
    }

    for (final entry in upsertsByRemoteId.entries) {
      if (!seenRemoteIds.contains(entry.key) && matchesFilters(entry.value)) {
        result.add(entry.value);
      }
    }

    result.sort((a, b) => b.fechaGuardado.compareTo(a.fechaGuardado));
    return result;
  }

  /// Hidrata la caché local Web (`passagesPrefsKeyForUid`) con el snapshot
  /// reconciliado para que lecturas y validaciones offline dispongan del estado completo.
  /// Con `allowEmpty: true` refleja una colección remota legítimamente vacía tras
  /// eliminación multidispositivo del último pasaje; por defecto no sobrescribe con vacío (R10).
  Future<void> _hydratePassagesWebCache(
    List<SavedPassage> passages, {
    required String? uid,
    bool allowEmpty = false,
  }) async {
    final cleanUid = uid?.trim();
    if (cleanUid == null || cleanUid.isEmpty) return;
    if (passages.isEmpty && !allowEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded =
          passages.map((p) => jsonEncode(p.toExtendedMap())).toList();
      await prefs.setStringList(passagesPrefsKeyForUid(cleanUid), encoded);
    } catch (e) {
      debugPrint('ProfileRepository _hydratePassagesWebCache warning: $e');
    }
  }

  Future<void> _reconcilePassagesSqliteFromCloud(
    List<SavedPassage> reconciled,
  ) async {
    final db = await _getDatabase();
    if (db == null) return;
    try {
      final keepRemoteIds = reconciled
          .map((p) => p.remoteId?.trim())
          .whereType<String>()
          .where((id) => id.isNotEmpty)
          .toSet();
      final rows = await db.query(
        'pasajes_guardados',
        columns: ['id', 'remote_id'],
        where: 'deleted_at IS NULL',
      );
      for (final row in rows) {
        final rid = (row['remote_id'] as String?)?.trim();
        if (rid != null && rid.isNotEmpty && !keepRemoteIds.contains(rid)) {
          await db.delete(
            'pasajes_guardados',
            where: 'remote_id = ?',
            whereArgs: [rid],
          );
        }
      }
    } catch (e) {
      debugPrint('ProfileRepository _reconcilePassagesSqliteFromCloud warning: $e');
    }
  }

  Future<int> _countIncompatibleLocalPassages(
    String? uid,
    Set<String> deletedIds,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final scopedKey = (uid != null && uid.isNotEmpty)
        ? passagesPrefsKeyForUid(uid)
        : 'verbum_saved_passages';
    final rawList = prefs.getStringList(scopedKey) ?? const <String>[];
    int invalidCount = 0;
    for (final str in rawList) {
      try {
        final decoded = jsonDecode(str);
        if (decoded is! Map<String, dynamic>) {
          invalidCount++;
          continue;
        }
        final rid = (decoded['remote_id'] as String?)?.trim() ?? '';
        if (decoded['deleted'] == true ||
            (rid.isNotEmpty && deletedIds.contains(rid))) {
          continue;
        }
        SavedPassage.fromMap(decoded);
      } catch (_) {
        invalidCount++;
      }
    }
    return invalidCount;
  }

  Future<List<SavedPassage>> _getLocalSavedPassages({
    String? etiqueta,
    String? editionCode,
  }) async {
    final normEdition = editionCode?.trim().toUpperCase();
    final prefs = await SharedPreferences.getInstance();
    final uid = _currentUid;
    final deletedIds = (uid != null && uid.isNotEmpty)
        ? await FirestoreSyncService.getDeletedPassageIdsForUid(uid)
        : const <String>{};

    // 1. SQLite (cuando hay base local disponible, aislando errores por fila)
    final db = await _getDatabase();
    if (db != null) {
      try {
        final rows = await db.query(
          'pasajes_guardados',
          where: 'deleted_at IS NULL',
          orderBy: 'fecha_guardado DESC, id DESC',
        );
        if (rows.isNotEmpty) {
          final passages = <SavedPassage>[];
          for (final m in rows) {
            try {
              final p = SavedPassage.fromMap(m);
              if (p.remoteId == null || !deletedIds.contains(p.remoteId)) {
                passages.add(p);
              }
            } catch (e) {
              debugPrint(
                'ProfileRepository getSavedPassages fila SQLite incompatible omitida '
                '(id=${m['id']}, remote_id=${m['remote_id']}): $e',
              );
            }
          }
          return _applyPendingPassageQueueOverlay(
            passages,
            uid: uid,
            etiqueta: etiqueta,
            editionCode: normEdition,
            deletedIds: deletedIds,
          );
        }
      } catch (e) {
        debugPrint('ProfileRepository getSavedPassages SQLite warning: $e');
      }
    }

    // 2. Respaldo local Web (SharedPreferences aislado por UID y por entrada)
    final scopedKey = (uid != null && uid.isNotEmpty)
        ? passagesPrefsKeyForUid(uid)
        : 'verbum_saved_passages';
    final scopedList = prefs.getStringList(scopedKey);
    final listJson = scopedList ??
        ((uid != null && uid.isNotEmpty)
            ? (prefs.getStringList('verbum_saved_passages') ?? const <String>[])
            : const <String>[]);
    final passages = <SavedPassage>[];
    for (final str in listJson) {
      try {
        final map = jsonDecode(str) as Map<String, dynamic>;
        final p = SavedPassage.fromMap(map);
        if (p.remoteId == null || !deletedIds.contains(p.remoteId)) {
          passages.add(p);
        }
      } catch (e) {
        debugPrint(
          'ProfileRepository getSavedPassages entrada Web incompatible omitida '
          '(uid=$uid): $e',
        );
      }
    }

    return _applyPendingPassageQueueOverlay(
      passages,
      uid: uid,
      etiqueta: etiqueta,
      editionCode: normEdition,
      deletedIds: deletedIds,
    );
  }

  Future<List<SavedPassage>> getSavedPassages({
    String? etiqueta,
    String? editionCode,
  }) async {
    // Sin sesión activa no se muestran ni guardan pasajes
    if (!_isAuthenticated) return [];
    final normEdition = editionCode?.trim().toUpperCase();
    final uid = _currentUid;

    // Si hay operaciones de pasajes pendientes en cola, devolver estado local + overlay
    // de inmediato para garantizar UI reactiva sin bloquearse esperando a Firestore (R9),
    // disparando en paralelo un intento no bloqueante de vaciado de cola.
    if (await _hasPendingPassageOps(uid)) {
      unawaited(
        _firestore
            .flushPendingOperations(respectCooldown: true)
            .catchError((Object e) {
          debugPrint('ProfileRepository getSavedPassages background flush: $e');
          return 0;
        }),
      );
      return _getLocalSavedPassages(
        etiqueta: etiqueta,
        editionCode: normEdition,
      );
    }

    // 1. Firestore (distinguiendo colección vacía legítima de fallo de lectura)
    try {
      final cloudPassages = await _firestore.getSavedPassages(
        etiqueta: etiqueta,
        editionCode: normEdition,
        rethrowOnError: true,
      );
      final isUnfiltered =
          (etiqueta == null || etiqueta == 'Todos') && normEdition == null;
      if (cloudPassages.isNotEmpty) {
        final reconciled = await _applyPendingPassageQueueOverlay(
          cloudPassages,
          uid: uid,
          etiqueta: etiqueta,
          editionCode: normEdition,
        );
        if (isUnfiltered) {
          if (uid != null && uid.isNotEmpty) {
            _hydratedRemotePassagesUids.add(uid);
          }
          await _hydratePassagesWebCache(reconciled, uid: uid, allowEmpty: true);
          await _reconcilePassagesSqliteFromCloud(reconciled);
        }
        return reconciled;
      }
      if (isUnfiltered &&
          uid != null &&
          uid.isNotEmpty &&
          _hydratedRemotePassagesUids.contains(uid)) {
        final reconciled = await _applyPendingPassageQueueOverlay(
          const <SavedPassage>[],
          uid: uid,
          etiqueta: etiqueta,
          editionCode: normEdition,
        );
        await _hydratePassagesWebCache(reconciled, uid: uid, allowEmpty: true);
        await _reconcilePassagesSqliteFromCloud(reconciled);
        return reconciled;
      }
    } catch (e) {
      debugPrint('ProfileRepository getSavedPassages Firestore fallback: $e');
    }

    // 2. Fallback local (SQLite / Web SharedPreferences + overlay de cola pendiente)
    return _getLocalSavedPassages(
      etiqueta: etiqueta,
      editionCode: normEdition,
    );
  }

  /// Localiza pasajes guardados en el Relicario cuya referencia canónica o rango incluya [canonicalKey].
  Future<List<SavedPassage>> getPassagesByCanonicalKey(String canonicalKey) async {
    if (!_isAuthenticated) return [];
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
        'No se puede guardar un pasaje con una selección de versículos vacía.',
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
              'El versículo ${identity.canonicalKey} no existe en el corpus (${res.reason}).',
            );
          }
        }
      }
    } else if (!passage.isSelectionValid()) {
      throw ArgumentError(
        'Selección de pasaje inválida (${passage.canonicalRangeKey}).',
      );
    }
  }

  Map<String, dynamic> _toSqlitePassageMap(SavedPassage passage) {
    return {
      ...passage.toMap(),
      'verse_keys_json':
          passage.verseKeys != null ? jsonEncode(passage.verseKeys) : null,
    };
  }

  Future<int> savePassage(SavedPassage passage) async {
    if (!_isAuthenticated) return -1;

    // Validar antes de tocar cualquier almacenamiento para no corromper registros previos
    _validatePassageSelectionOrThrow(passage);

    final existing = await _getLocalSavedPassages();
    SavedPassage? existingMatch;
    if (passage.remoteId != null && passage.remoteId!.isNotEmpty) {
      for (final p in existing) {
        if (p.remoteId == passage.remoteId) {
          existingMatch = p;
          break;
        }
      }
    }
    final isEdit = existingMatch != null;

    // Validación de límite en repositorio (solo para pasajes nuevos, nunca al editar uno existente)
    if (!isEdit) {
      UserEntitlement entitlement = UserEntitlement.caminoAbierto();
      try {
        final loader = _entitlementProviderOverride ??
            EntitlementService.instance.getCurrentEntitlement;
        entitlement = await loader().timeout(_entitlementTimeout);
      } catch (e) {
        // Fail-closed: si Firestore/entitlement no responde a tiempo, aplicar límite gratuito
        // sin bloquear indefinidamente la persistencia local offline.
        debugPrint('ProfileRepository savePassage entitlement fail-closed: $e');
        entitlement = UserEntitlement.caminoAbierto();
      }
      final maxPassages = VerbumPlanLimits.passagesLimitFor(entitlement.isCustodio);
      final uid = _currentUid;
      final deletedIds = (uid != null && uid.isNotEmpty)
          ? await FirestoreSyncService.getDeletedPassageIdsForUid(uid)
          : const <String>{};
      var currentCount = existing.length +
          await _countIncompatibleLocalPassages(uid, deletedIds);
      if (currentCount < maxPassages && !(await _hasPendingPassageOps(uid))) {
        try {
          final cloudActiveCount = await _firestore.getActivePassagesCount(
            timeout: _entitlementTimeout,
          );
          if (cloudActiveCount > currentCount) {
            currentCount = cloudActiveCount;
          }
        } catch (e) {
          debugPrint('ProfileRepository savePassage cloud count warning: $e');
        }
      }
      if (currentCount >= maxPassages) {
        throw PlanLimitExceededException(
          feature: 'pasajes guardados',
          limit: maxPassages,
        );
      }
    }

    final now = DateTime.now();
    final remoteId = (passage.remoteId != null && passage.remoteId!.isNotEmpty)
        ? passage.remoteId!
        : IdGenerator.uuidV4();
    int id = passage.id ?? existingMatch?.id ?? now.millisecondsSinceEpoch;

    var enriched = passage.copyWith(
      id: id,
      remoteId: remoteId,
      updatedAt: now,
    );

    final db = await _getDatabase();
    if (db != null) {
      try {
        // Evitar duplicados en SQLite resolviendo el id existente por remote_id
        final existingRows = await db.query(
          'pasajes_guardados',
          columns: ['id'],
          where: 'remote_id = ?',
          whereArgs: [remoteId],
          limit: 1,
        );
        if (existingRows.isNotEmpty) {
          id = existingRows.first['id'] as int;
          enriched = enriched.copyWith(id: id);
        }
        id = await db.insert(
          'pasajes_guardados',
          _toSqlitePassageMap(enriched),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        enriched = enriched.copyWith(id: id);
      } catch (e) {
        debugPrint('ProfileRepository savePassage SQLite warning: $e');
      }
    }

    final prefs = await SharedPreferences.getInstance();
    final uid = _currentUid;
    final scopedKey = (uid != null && uid.isNotEmpty)
        ? passagesPrefsKeyForUid(uid)
        : 'verbum_saved_passages';
    final listJson = List<String>.from(prefs.getStringList(scopedKey) ?? const <String>[]);
    listJson.removeWhere((str) {
      try {
        final m = jsonDecode(str) as Map<String, dynamic>;
        final entryRemote = (m['remote_id'] as String?)?.trim();
        if (entryRemote != null && entryRemote.isNotEmpty) {
          return entryRemote == remoteId;
        }
        return m['id'] == id;
      } catch (_) {
        return false;
      }
    });
    listJson.insert(0, jsonEncode(enriched.toExtendedMap()));
    await prefs.setStringList(scopedKey, listJson);

    try {
      await _firestore.enqueueAndSyncPassageUpsert(enriched);
    } catch (e) {
      debugPrint('ProfileRepository savePassage Firestore queue warning: $e');
    }
    return id;
  }

  /// Edita un pasaje guardado existente conservando su `remoteId`, `UID`, rango/selección
  /// de versículos y metadatos. Rechaza selecciones vacías o inválidas sin mutar el original.
  Future<int> updateSavedPassage(SavedPassage updated) async {
    if (!_isAuthenticated) return -1;
    _validatePassageSelectionOrThrow(updated);

    var resolved = updated;
    if ((resolved.remoteId == null || resolved.remoteId!.isEmpty) &&
        resolved.id != null) {
      final localExisting = await _getLocalSavedPassages();
      for (final p in localExisting) {
        if (p.id == resolved.id && p.remoteId != null && p.remoteId!.isNotEmpty) {
          resolved = resolved.copyWith(remoteId: p.remoteId);
          break;
        }
      }
      if (resolved.remoteId == null || resolved.remoteId!.isEmpty) {
        final existing = await getSavedPassages();
        for (final p in existing) {
          if (p.id == resolved.id && p.remoteId != null && p.remoteId!.isNotEmpty) {
            resolved = resolved.copyWith(remoteId: p.remoteId);
            break;
          }
        }
      }
    }
    return savePassage(resolved);
  }

  Future<void> deleteSavedPassage(int id, {String? remoteId}) async {
    if (!_isAuthenticated) return;

    final uid = _currentUid;
    String? resolvedRemoteId = remoteId?.trim();
    if (resolvedRemoteId != null && resolvedRemoteId.isEmpty) {
      resolvedRemoteId = null;
    }

    final db = await _getDatabase();
    if (db != null) {
      try {
        if (resolvedRemoteId == null) {
          final rows = await db.query(
            'pasajes_guardados',
            columns: ['remote_id'],
            where: 'id = ?',
            whereArgs: [id],
            limit: 1,
          );
          if (rows.isNotEmpty) {
            final dbRemote = (rows.first['remote_id'] as String?)?.trim();
            if (dbRemote != null && dbRemote.isNotEmpty) {
              resolvedRemoteId = dbRemote;
            }
          }
        }
        if (resolvedRemoteId != null) {
          // Eliminar exclusivamente por remote_id para impedir borrados accidentales
          await db.delete(
            'pasajes_guardados',
            where: 'remote_id = ?',
            whereArgs: [resolvedRemoteId],
          );
        } else {
          await db.delete('pasajes_guardados', where: 'id = ?', whereArgs: [id]);
        }
      } catch (e) {
        debugPrint('ProfileRepository deleteSavedPassage SQLite warning: $e');
      }
    }

    final prefs = await SharedPreferences.getInstance();
    final keysToClean = <String>[
      if (uid != null && uid.isNotEmpty) passagesPrefsKeyForUid(uid),
      'verbum_saved_passages',
    ];
    for (final key in keysToClean) {
      final rawList = prefs.getStringList(key);
      if (rawList == null) continue;
      final listJson = List<String>.from(rawList);
      listJson.removeWhere((str) {
        try {
          final map = jsonDecode(str) as Map<String, dynamic>;
          final entryRemote = (map['remote_id'] as String?)?.trim();
          if (resolvedRemoteId != null) {
            return entryRemote == resolvedRemoteId;
          }
          final matchesId = map['id'] == id;
          if (matchesId && entryRemote != null && entryRemote.isNotEmpty) {
            resolvedRemoteId = entryRemote;
          }
          return matchesId;
        } catch (_) {
          return false;
        }
      });
      await prefs.setStringList(key, listJson);
    }

    // Registrar tombstone local unificado por UID y encolado durable (write-ahead) por remoteId
    if (resolvedRemoteId != null) {
      if (uid != null && uid.isNotEmpty) {
        await FirestoreSyncService.markPassageDeletedLocallyForUid(
          uid,
          resolvedRemoteId!,
        );
      }
      try {
        await _firestore.enqueueAndSyncPassageDelete(resolvedRemoteId!);
      } catch (e) {
        debugPrint('ProfileRepository deleteSavedPassage Firestore queue warning: $e');
      }
    }
  }

  // ==================== HISTORIAL Y ESTADÍSTICAS (REQUIERE SESIÓN) ====================

  Future<void> logReading({
    required int libroId,
    required int capitulo,
    int? versiculoInicio,
    int? versiculoFin,
  }) async {
    if (!_isAuthenticated) return;

    final db = await _dbHelper.database;
    final logMap = {
      'perfil_id': 1,
      'libro_id': libroId,
      'capitulo': capitulo,
      'versiculo_inicio': versiculoInicio,
      'versiculo_fin': versiculoFin,
      'fecha': DateTime.now().toIso8601String(),
    };

    if (db != null) {
      try {
        await db.insert('historial_lectura', logMap);
      } catch (_) {}
    }

    final prefs = await SharedPreferences.getInstance();
    final listJson = prefs.getStringList('verbum_history') ?? [];
    listJson.insert(0, jsonEncode(logMap));
    if (listJson.length > 50) listJson.removeLast();
    await prefs.setStringList('verbum_history', listJson);

    unawaited(_firestore.logReading(logMap));
  }

  Future<List<ReadingHistory>> getReadingHistory({int limit = 30}) async {
    if (!_isAuthenticated) return [];

    // 1. Firestore
    try {
      final cloudHistory = await _firestore.getReadingHistory(limit: limit);
      if (cloudHistory.isNotEmpty) return cloudHistory;
    } catch (e) {
      debugPrint('ProfileRepository getReadingHistory Firestore fallback: $e');
    }

    // 2. Respaldo local de la sesión activa
    final prefs = await SharedPreferences.getInstance();
    final listJson = prefs.getStringList('verbum_history') ?? [];
    return listJson.take(limit).map((str) {
      final m = jsonDecode(str) as Map<String, dynamic>;
      final libroId = m['libro_id'] as int;
      final book = BibleInitialData.books.firstWhere(
        (b) => b.id == libroId,
        orElse: () => BibleInitialData.books.first,
      );
      return ReadingHistory.fromMap(m, libroNombre: book.nombre);
    }).toList();
  }

  Future<Map<String, dynamic>> getReadingStats() async {
    if (!_isAuthenticated) {
      return {
        'rachaDias': 0,
        'capitulosLeidos': 0,
        'pasajesGuardados': 0,
        'anotaciones': 0,
      };
    }

    final passages = await getSavedPassages();
    final history = await getReadingHistory();

    final uniqueChapters = <String>{};
    for (final h in history) {
      uniqueChapters.add('${h.libroId}-${h.capitulo}');
    }

    final prefs = await SharedPreferences.getInstance();
    final notes = prefs.getStringList('verbum_notes') ?? [];
    final highlights = prefs.getStringList('verbum_highlights') ?? [];
    final localAnnotations = notes.length + highlights.length;
    final cloudAnnotations = await _firestore.getAnnotationsCount();

    return {
      'rachaDias': calculateReadingStreak(history),
      'capitulosLeidos': uniqueChapters.length,
      'pasajesGuardados': passages.length,
      'anotaciones': cloudAnnotations > localAnnotations ? cloudAnnotations : localAnnotations,
    };
  }

  /// Calcula la racha real de días consecutivos con lectura registrada.
  static int calculateReadingStreak(List<ReadingHistory> history, {DateTime? referenceNow}) {
    if (history.isEmpty) return 0;

    final uniqueDays = <DateTime>{};
    for (final h in history) {
      uniqueDays.add(DateTime(h.fecha.year, h.fecha.month, h.fecha.day));
    }

    final sortedDays = uniqueDays.toList()..sort((a, b) => b.compareTo(a));
    final now = referenceNow ?? DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));

    // La racha sigue vigente si se leyó hoy o ayer
    if (sortedDays.first != today && sortedDays.first != yesterday) {
      return 0;
    }

    int streak = 1;
    DateTime expected = sortedDays.first.subtract(const Duration(days: 1));
    for (int i = 1; i < sortedDays.length; i++) {
      if (sortedDays[i] == expected) {
        streak++;
        expected = expected.subtract(const Duration(days: 1));
      } else {
        break;
      }
    }
    return streak;
  }

  // ==================== SUBRAYADOS Y NOTAS (REQUIERE SESIÓN) ====================

  /// Cuenta las anotaciones locales (notas + subrayados) deduplicando por identidad
  /// estable (`remote_id` / `canonical_key`) entre SQLite y `SharedPreferences` por UID
  /// para evitar falsos positivos de límite por duplicados locales.
  Future<int> _countLocalAnnotations() async {
    final noteKeys = <String>{};
    final highlightKeys = <String>{};

    final db = await _getDatabase();
    if (db != null) {
      try {
        final noteRows = await db.query(
          'notas',
          columns: ['id', 'remote_id'],
        );
        for (final row in noteRows) {
          final remote = (row['remote_id'] as String?)?.trim();
          final key = (remote != null && remote.isNotEmpty)
              ? 'r:$remote'
              : 'id:${row['id']}';
          noteKeys.add(key);
        }
        final hlRows = await db.query(
          'subrayados',
          columns: ['id', 'remote_id', 'canonical_key', 'versiculo_id'],
        );
        for (final row in hlRows) {
          final canonical = (row['canonical_key'] as String?)?.trim();
          final remote = (row['remote_id'] as String?)?.trim();
          final key = (canonical != null && canonical.isNotEmpty)
              ? 'c:$canonical'
              : ((remote != null && remote.isNotEmpty)
                  ? 'r:$remote'
                  : 'v:${row['versiculo_id'] ?? row['id']}');
          highlightKeys.add(key);
        }
      } catch (e) {
        debugPrint('ProfileRepository _countLocalAnnotations SQLite warning: $e');
      }
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final uid = _currentUid;
      final notesList = (uid != null && uid.isNotEmpty)
          ? (prefs.getStringList(notesPrefsKeyForUid(uid)) ??
              prefs.getStringList('verbum_notes') ??
              const <String>[])
          : (prefs.getStringList('verbum_notes') ?? const <String>[]);
      for (int i = 0; i < notesList.length; i++) {
        try {
          final m = jsonDecode(notesList[i]) as Map<String, dynamic>;
          final remote = (m['remote_id'] as String?)?.trim();
          final key = (remote != null && remote.isNotEmpty)
              ? 'r:$remote'
              : 'p:${m['id'] ?? i}';
          noteKeys.add(key);
        } catch (_) {}
      }

      final hlList = (uid != null && uid.isNotEmpty)
          ? (prefs.getStringList(highlightsPrefsKeyForUid(uid)) ??
              prefs.getStringList('verbum_highlights') ??
              const <String>[])
          : (prefs.getStringList('verbum_highlights') ?? const <String>[]);
      for (int i = 0; i < hlList.length; i++) {
        try {
          final m = jsonDecode(hlList[i]) as Map<String, dynamic>;
          final canonical = (m['canonical_key'] as String?)?.trim();
          final remote = (m['remote_id'] as String?)?.trim();
          final key = (canonical != null && canonical.isNotEmpty)
              ? 'c:$canonical'
              : ((remote != null && remote.isNotEmpty)
                  ? 'r:$remote'
                  : 'v:${m['versiculo_id'] ?? i}');
          highlightKeys.add(key);
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('ProfileRepository _countLocalAnnotations prefs warning: $e');
    }

    return noteKeys.length + highlightKeys.length;
  }

  /// Reconcilia una lista de notas con las operaciones pendientes en `SyncQueueService`
  /// para garantizar consistencia inmediata (*read-your-own-writes*) sin esperar a Firestore ni F5.
  Future<List<UserNote>> _applyPendingNoteQueueOverlay(
    List<UserNote> baseNotes, {
    required String? uid,
    String? filterCanonicalKey,
  }) async {
    final cleanUid = uid?.trim();
    if (cleanUid == null || cleanUid.isEmpty) return baseNotes;

    final pending = await SyncQueueService.instance.loadQueue(uid: cleanUid);
    final noteOps = pending
        .where((op) => op.entityType == 'note' && !op.requiresManualReview)
        .toList();
    if (noteOps.isEmpty) return baseNotes;

    final deletedIds = <String>{};
    final upsertsByRemoteId = <String, UserNote>{};
    for (final op in noteOps) {
      if (op.operation == 'delete') {
        deletedIds.add(op.entityId);
        upsertsByRemoteId.remove(op.entityId);
      } else if (op.operation == 'upsert') {
        deletedIds.remove(op.entityId);
        try {
          final mergedMap = Map<String, dynamic>.from(op.payload)
            ..['remote_id'] = op.entityId;
          final note = UserNote.fromMap(mergedMap);
          if (filterCanonicalKey == null ||
              note.canonicalKey == filterCanonicalKey) {
            upsertsByRemoteId[op.entityId] = note;
          }
        } catch (_) {}
      }
    }

    final result = <UserNote>[];
    final seenRemoteIds = <String>{};
    for (final note in baseNotes) {
      final rid = note.remoteId?.trim();
      if (rid != null && rid.isNotEmpty) {
        if (deletedIds.contains(rid)) continue;
        if (upsertsByRemoteId.containsKey(rid)) {
          result.add(upsertsByRemoteId.remove(rid)!);
          seenRemoteIds.add(rid);
          continue;
        }
        seenRemoteIds.add(rid);
      }
      result.add(note);
    }

    for (final entry in upsertsByRemoteId.entries) {
      if (!seenRemoteIds.contains(entry.key)) {
        result.add(entry.value);
      }
    }

    result.sort((a, b) => b.fechaModificacion.compareTo(a.fechaModificacion));
    return result;
  }

  /// Hidrata la caché local Web (`notesPrefsKeyForUid`) con el snapshot reconciliado
  /// para evitar que el conteo de límites o lecturas offline operen con caché incompleta.
  Future<void> _hydrateNotesWebCache(
    List<UserNote> notes, {
    required String? uid,
  }) async {
    final cleanUid = uid?.trim();
    if (cleanUid == null || cleanUid.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = notes.map((n) => jsonEncode(n.toExtendedMap())).toList();
      await prefs.setStringList(notesPrefsKeyForUid(cleanUid), encoded);
    } catch (e) {
      debugPrint('ProfileRepository _hydrateNotesWebCache warning: $e');
    }
  }

  Future<void> _enforceAnnotationLimit() async {
    UserEntitlement entitlement = UserEntitlement.caminoAbierto();
    try {
      final loader = _entitlementProviderOverride ??
          EntitlementService.instance.getCurrentEntitlement;
      entitlement = await loader().timeout(_entitlementTimeout);
    } catch (e) {
      // Fail-closed: si Firestore/entitlement no responde a tiempo, aplicar límite gratuito
      // sin bloquear indefinidamente la persistencia local offline.
      debugPrint('ProfileRepository _enforceAnnotationLimit fail-closed: $e');
      entitlement = UserEntitlement.caminoAbierto();
    }
    final maxAnnotations = VerbumPlanLimits.annotationsLimitFor(entitlement.isCustodio);

    int current = await _countLocalAnnotations();
    // Si la caché local aún está por debajo del límite (p. ej. sesión nueva o subrayados en otros capítulos),
    // consultar Firestore con timeout acotado (4s por defecto, o _entitlementTimeout si es menor en tests)
    // sin bloquear indefinidamente si el servidor está caído.
    if (current < maxAnnotations) {
      try {
        final cloudTimeout = _entitlementTimeout < const Duration(seconds: 2)
            ? _entitlementTimeout
            : const Duration(seconds: 4);
        final cloudCount = await _firestore.getAnnotationsCount(
          timeout: cloudTimeout,
        );
        if (cloudCount > current) {
          current = cloudCount;
        }
      } catch (e) {
        debugPrint('ProfileRepository _enforceAnnotationLimit cloud count warning: $e');
      }
    }

    if (current >= maxAnnotations) {
      throw PlanLimitExceededException(
        feature: 'notas y subrayados',
        limit: maxAnnotations,
      );
    }
  }

  /// Guarda un subrayado en SQLite v3 utilizando `toExtendedMap()`.
  /// - Cuando tiene `canonicalKey`, garantiza un único subrayado activo por `(perfil_id, canonical_key)`
  ///   sin tocar registros de otros versículos ni registros históricos ambiguos (`canonical_key IS NULL`).
  /// - Cuando no tiene `canonicalKey` (ruta legada), reemplaza únicamente filas legadas del mismo
  ///   `(perfil_id, versiculo_id)` con `canonical_key IS NULL`.
  Future<void> saveHighlightSqlite(
    UserHighlight highlight, {
    String? remoteId,
  }) async {
    final db = await _getDatabase();
    if (db == null) return;

    final nowIso = DateTime.now().toIso8601String();
    final canonicalKey = highlight.canonicalKey;
    final resolvedRemoteId = remoteId ??
        (highlight.identity != null
            ? highlight.identity!.remoteDocId('hl')
            : 'hl_v_${highlight.versiculoId}');

    final extended = Map<String, dynamic>.from(highlight.toExtendedMap())
      ..remove('referencia')
      ..remove('versiculo_texto')
      ..['remote_id'] = resolvedRemoteId
      ..['updated_at'] = nowIso;

    await db.transaction((txn) async {
      if (canonicalKey != null && canonicalKey.isNotEmpty) {
        await txn.delete(
          'subrayados',
          where: 'perfil_id = ? AND canonical_key = ? AND deleted_at IS NULL',
          whereArgs: [highlight.perfilId, canonicalKey],
        );
      } else {
        await txn.delete(
          'subrayados',
          where:
              'perfil_id = ? AND versiculo_id = ? AND canonical_key IS NULL AND deleted_at IS NULL',
          whereArgs: [highlight.perfilId, highlight.versiculoId],
        );
      }
      await txn.insert(
        'subrayados',
        extended,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  /// Consulta el subrayado activo en SQLite mediante clave canónica (`canonical_key`),
  /// sin depender del ID legado. Si no existe registro v3 y hay [LegacyVerseIdResolver],
  /// intenta recuperar únicamente registros históricos inequívocos (jamás ambiguos).
  Future<UserHighlight?> getHighlightByCanonicalKeySqlite(
    String canonicalKey, {
    int perfilId = 1,
  }) async {
    final db = await _getDatabase();
    if (db == null) return null;

    final directRows = await db.query(
      'subrayados',
      where: 'perfil_id = ? AND canonical_key = ? AND deleted_at IS NULL',
      whereArgs: [perfilId, canonicalKey],
      orderBy: 'updated_at DESC, id DESC',
      limit: 1,
    );
    if (directRows.isNotEmpty) {
      return UserHighlight.fromMap(directRows.first);
    }

    final resolver = _legacyResolver;
    if (resolver == null) return null;

    final VerseIdentity target;
    try {
      target = VerseIdentity.parseCanonicalKey(canonicalKey);
    } catch (_) {
      return null;
    }

    final legacyRows = await db.query(
      'subrayados',
      where: 'perfil_id = ? AND canonical_key IS NULL AND deleted_at IS NULL',
      whereArgs: [perfilId],
      orderBy: 'updated_at DESC, id DESC',
    );
    for (final row in legacyRows) {
      final candidate = UserHighlight.fromMap(row);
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
    return null;
  }

  /// Consulta los subrayados activos de un capítulo en SQLite mediante clave canónica
  /// (`<EDICION>:<libroId>:<capitulo>:%`) y recuperación segura de históricos inequívocos.
  /// Los registros históricos ambiguos permanecen intactos y no se asignan a ningún capítulo.
  Future<List<UserHighlight>> getHighlightsForChapterSqlite(
    int libroId,
    int capitulo, {
    int perfilId = 1,
    String editionCode = VerseIdentity.defaultEditionCode,
  }) async {
    final db = await _getDatabase();
    if (db == null) return [];

    final prefix = '${editionCode.trim().toUpperCase()}:$libroId:$capitulo:';
    final canonicalRows = await db.query(
      'subrayados',
      where: 'perfil_id = ? AND canonical_key LIKE ? AND deleted_at IS NULL',
      whereArgs: [perfilId, '$prefix%'],
      orderBy: 'updated_at DESC, id DESC',
    );

    final byCanonicalKey = <String, UserHighlight>{};
    for (final row in canonicalRows) {
      final hl = UserHighlight.fromMap(row);
      final key = hl.canonicalKey;
      if (key != null && !byCanonicalKey.containsKey(key)) {
        byCanonicalKey[key] = hl;
      }
    }

    final resolver = _legacyResolver;
    if (resolver != null) {
      final legacyRows = await db.query(
        'subrayados',
        where: 'perfil_id = ? AND canonical_key IS NULL AND deleted_at IS NULL',
        whereArgs: [perfilId],
        orderBy: 'updated_at DESC, id DESC',
      );
      for (final row in legacyRows) {
        final candidate = UserHighlight.fromMap(row);
        final resolution = candidate.resolveIdentity(
          resolver,
          assumedSchemaVersion: 1,
          assumedEditionCode: editionCode,
        );
        final resolved = resolution.resolved;
        if (resolved != null &&
            (resolution.status == VerseResolutionStatus.unambiguous ||
                resolution.status == VerseResolutionStatus.valid) &&
            resolved.libroId == libroId &&
            resolved.capitulo == capitulo &&
            resolved.editionCode == editionCode.trim().toUpperCase() &&
            !byCanonicalKey.containsKey(resolved.canonicalKey)) {
          byCanonicalKey[resolved.canonicalKey] =
              candidate.applyResolution(resolution);
        }
      }
    }

    final result = byCanonicalKey.values.toList()
      ..sort((a, b) => (a.versiculo ?? 0).compareTo(b.versiculo ?? 0));
    return result;
  }

  /// Guarda una nota en SQLite v3 utilizando `toExtendedMap()`, permitiendo múltiples
  /// notas diferentes para el mismo usuario y versículo (`canonical_key`).
  Future<void> saveNoteSqlite(
    UserNote note, {
    String? remoteId,
  }) async {
    final db = await _getDatabase();
    if (db == null) return;

    final resolvedRemoteId = remoteId ?? IdGenerator.uuidV4();
    final extended = Map<String, dynamic>.from(note.toExtendedMap())
      ..remove('referencia')
      ..remove('versiculo_texto')
      ..['remote_id'] = resolvedRemoteId;

    await db.insert(
      'notas',
      extended,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Consulta todas las notas activas de un versículo en SQLite mediante clave canónica
  /// (`canonical_key`), permitiendo múltiples notas y recuperando históricos inequívocos
  /// sin asignar ni alterar registros ambiguos.
  Future<List<UserNote>> getNotesByCanonicalKeySqlite(
    String canonicalKey, {
    int perfilId = 1,
  }) async {
    final db = await _getDatabase();
    if (db == null) return [];

    final directRows = await db.query(
      'notas',
      where: 'perfil_id = ? AND canonical_key = ? AND deleted_at IS NULL',
      whereArgs: [perfilId, canonicalKey],
      orderBy: 'fecha_modificacion DESC, id DESC',
    );
    final results = directRows.map((m) => UserNote.fromMap(m)).toList();

    final resolver = _legacyResolver;
    if (resolver != null) {
      VerseIdentity? target;
      try {
        target = VerseIdentity.parseCanonicalKey(canonicalKey);
      } catch (_) {
        target = null;
      }
      if (target != null) {
        final legacyRows = await db.query(
          'notas',
          where: 'perfil_id = ? AND canonical_key IS NULL AND deleted_at IS NULL',
          whereArgs: [perfilId],
          orderBy: 'fecha_modificacion DESC, id DESC',
        );
        for (final row in legacyRows) {
          final candidate = UserNote.fromMap(row);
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
    }

    results.sort((a, b) => b.fechaModificacion.compareTo(a.fechaModificacion));
    return results;
  }

  /// Recupera todas las notas activas de SQLite enriqueciendo en memoria los registros
  /// históricos inequívocos mediante [LegacyVerseIdResolver] y conservando intactos los ambiguos.
  Future<List<UserNote>> getAllNotesSqlite({
    int perfilId = 1,
    String editionCode = VerseIdentity.defaultEditionCode,
  }) async {
    final db = await _getDatabase();
    if (db == null) return [];

    final rows = await db.query(
      'notas',
      where: 'perfil_id = ? AND deleted_at IS NULL',
      whereArgs: [perfilId],
      orderBy: 'fecha_modificacion DESC, id DESC',
    );

    final resolver = _legacyResolver;
    return rows.map((row) {
      final note = UserNote.fromMap(row);
      if (note.canonicalKey == null && resolver != null) {
        final resolution = note.resolveIdentity(
          resolver,
          assumedSchemaVersion: 1,
          assumedEditionCode: editionCode,
        );
        return note.applyResolution(resolution);
      }
      return note;
    }).toList();
  }

  // ==================== PERSISTENCIA WEB (SHAREDPREFERENCES) CON VERSEIDENTITY ====================

  /// Guarda un subrayado en SharedPreferences aislado por `uid`, usando `toExtendedMap()`
  /// y `canonicalKey`. Garantiza un único subrayado activo por `(uid, canonicalKey)`
  /// sin afectar otras ediciones ni registros históricos ambiguos (`canonical_key == null`).
  Future<void> saveHighlightWeb(
    UserHighlight highlight, {
    required String uid,
    String? remoteId,
  }) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) {
      throw ArgumentError.value(uid, 'uid', 'El UID es obligatorio para aislar datos Web.');
    }

    final prefs = await SharedPreferences.getInstance();
    final key = highlightsPrefsKeyForUid(cleanUid);
    final existingList = List<String>.from(prefs.getStringList(key) ?? const []);

    final nowIso = DateTime.now().toIso8601String();
    final canonicalKey = highlight.canonicalKey;
    final resolvedRemoteId = remoteId ??
        (highlight.identity != null
            ? highlight.identity!.remoteDocId('hl')
            : 'hl_v_${highlight.versiculoId}');

    final payload = Map<String, dynamic>.from(highlight.toExtendedMap())
      ..['uid'] = cleanUid
      ..['remote_id'] = resolvedRemoteId
      ..['updated_at'] = nowIso;

    existingList.removeWhere((raw) {
      try {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        final existingKey = m['canonical_key'] as String?;
        if (canonicalKey != null && canonicalKey.isNotEmpty) {
          return existingKey == canonicalKey;
        }
        return existingKey == null && m['versiculo_id'] == highlight.versiculoId;
      } catch (_) {
        return false;
      }
    });

    existingList.add(jsonEncode(payload));
    await prefs.setStringList(key, existingList);
  }

  /// Recupera el subrayado activo de un `uid` en SharedPreferences mediante `canonicalKey`
  /// (aislado por UID y edición bíblica). Si hay [LegacyVerseIdResolver], intenta recuperar
  /// únicamente registros históricos inequívocos sin mutar SharedPreferences ni asignar ambiguos.
  Future<UserHighlight?> getHighlightByCanonicalKeyWeb(
    String canonicalKey, {
    required String uid,
    bool includeLegacyGlobalFallback = false,
  }) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) return null;

    final prefs = await SharedPreferences.getInstance();
    final rawEntries = <String>[
      ...(prefs.getStringList(highlightsPrefsKeyForUid(cleanUid)) ?? const []),
      if (includeLegacyGlobalFallback)
        ...(prefs.getStringList('verbum_highlights') ?? const []),
    ];

    UserHighlight? directMatch;
    final legacyCandidates = <UserHighlight>[];

    for (final raw in rawEntries) {
      try {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        final entryUid = m['uid'] as String?;
        if (entryUid != null && entryUid != cleanUid) continue;

        final hl = UserHighlight.fromMap(m);
        if (hl.canonicalKey == canonicalKey) {
          directMatch = hl;
        } else if (hl.canonicalKey == null) {
          legacyCandidates.add(hl);
        }
      } catch (_) {}
    }

    if (directMatch != null) return directMatch;

    final resolver = _legacyResolver;
    if (resolver == null) return null;

    final VerseIdentity target;
    try {
      target = VerseIdentity.parseCanonicalKey(canonicalKey);
    } catch (_) {
      return null;
    }

    for (final candidate in legacyCandidates.reversed) {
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
    return null;
  }

  /// Recupera los subrayados de un capítulo en SharedPreferences aislados por `uid` y
  /// `editionCode`, sin duplicados y protegiendo registros históricos ambiguos.
  Future<List<UserHighlight>> getHighlightsForChapterWeb(
    int libroId,
    int capitulo, {
    required String uid,
    String editionCode = VerseIdentity.defaultEditionCode,
    bool includeLegacyGlobalFallback = false,
  }) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) return [];

    final normEdition = editionCode.trim().toUpperCase();
    final prefix = '$normEdition:$libroId:$capitulo:';

    final prefs = await SharedPreferences.getInstance();
    final rawEntries = <String>[
      ...(prefs.getStringList(highlightsPrefsKeyForUid(cleanUid)) ?? const []),
      if (includeLegacyGlobalFallback)
        ...(prefs.getStringList('verbum_highlights') ?? const []),
    ];

    final byCanonicalKey = <String, UserHighlight>{};
    final legacyCandidates = <UserHighlight>[];

    for (final raw in rawEntries) {
      try {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        final entryUid = m['uid'] as String?;
        if (entryUid != null && entryUid != cleanUid) continue;

        final hl = UserHighlight.fromMap(m);
        final key = hl.canonicalKey;
        if (key != null && key.startsWith(prefix)) {
          byCanonicalKey[key] = hl;
        } else if (key == null) {
          legacyCandidates.add(hl);
        }
      } catch (_) {}
    }

    final resolver = _legacyResolver;
    if (resolver != null) {
      for (final candidate in legacyCandidates.reversed) {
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
    }

    final result = byCanonicalKey.values.toList()
      ..sort((a, b) => (a.versiculo ?? 0).compareTo(b.versiculo ?? 0));
    return result;
  }

  /// Guarda una nota en SharedPreferences aislada por `uid`, usando `toExtendedMap()`.
  /// Permite múltiples notas diferentes en el mismo versículo (`canonicalKey`).
  Future<void> saveNoteWeb(
    UserNote note, {
    required String uid,
    String? remoteId,
  }) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) {
      throw ArgumentError.value(uid, 'uid', 'El UID es obligatorio para aislar datos Web.');
    }

    final prefs = await SharedPreferences.getInstance();
    final key = notesPrefsKeyForUid(cleanUid);
    final existingList = List<String>.from(prefs.getStringList(key) ?? const []);

    final payload = Map<String, dynamic>.from(note.toExtendedMap())
      ..['uid'] = cleanUid
      ..['remote_id'] = remoteId ?? IdGenerator.uuidV4();

    existingList.add(jsonEncode(payload));
    await prefs.setStringList(key, existingList);
  }

  /// Consulta todas las notas de un versículo en SharedPreferences aisladas por `uid`
  /// y `canonicalKey` (edición incluida), recuperando históricos inequívocos vía
  /// [LegacyVerseIdResolver] y conservando intactos los registros ambiguos.
  Future<List<UserNote>> getNotesByCanonicalKeyWeb(
    String canonicalKey, {
    required String uid,
    bool includeLegacyGlobalFallback = false,
  }) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) return [];

    final prefs = await SharedPreferences.getInstance();
    final rawEntries = <String>[
      ...(prefs.getStringList(notesPrefsKeyForUid(cleanUid)) ?? const []),
      if (includeLegacyGlobalFallback)
        ...(prefs.getStringList('verbum_notes') ?? const []),
    ];

    final results = <UserNote>[];
    final legacyCandidates = <UserNote>[];

    for (final raw in rawEntries) {
      try {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        final entryUid = m['uid'] as String?;
        if (entryUid != null && entryUid != cleanUid) continue;

        final note = UserNote.fromMap(m);
        if (note.canonicalKey == canonicalKey) {
          results.add(note);
        } else if (note.canonicalKey == null) {
          legacyCandidates.add(note);
        }
      } catch (_) {}
    }

    final resolver = _legacyResolver;
    if (resolver != null) {
      VerseIdentity? target;
      try {
        target = VerseIdentity.parseCanonicalKey(canonicalKey);
      } catch (_) {
        target = null;
      }
      if (target != null) {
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
    }

    results.sort((a, b) => b.fechaModificacion.compareTo(a.fechaModificacion));
    return results;
  }

  /// Recupera todas las notas de un `uid` en SharedPreferences, enriqueciendo en memoria
  /// los registros históricos inequívocos y conservando intactos los ambiguos.
  Future<List<UserNote>> getAllNotesWeb({
    required String uid,
    String editionCode = VerseIdentity.defaultEditionCode,
    bool includeLegacyGlobalFallback = false,
  }) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) return [];

    final prefs = await SharedPreferences.getInstance();
    final rawEntries = <String>[
      ...(prefs.getStringList(notesPrefsKeyForUid(cleanUid)) ?? const []),
      if (includeLegacyGlobalFallback)
        ...(prefs.getStringList('verbum_notes') ?? const []),
    ];

    final resolver = _legacyResolver;
    final notes = <UserNote>[];
    for (final raw in rawEntries) {
      try {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        final entryUid = m['uid'] as String?;
        if (entryUid != null && entryUid != cleanUid) continue;

        final note = UserNote.fromMap(m);
        if (note.canonicalKey == null && resolver != null) {
          final resolution = note.resolveIdentity(
            resolver,
            assumedSchemaVersion: 1,
            assumedEditionCode: editionCode,
          );
          notes.add(note.applyResolution(resolution));
        } else {
          notes.add(note);
        }
      } catch (_) {}
    }

    notes.sort((a, b) => b.fechaModificacion.compareTo(a.fechaModificacion));
    return notes;
  }

  bool _highlightMapMatchesChapter(
    Map<String, dynamic> map, {
    required int libroId,
    required int capitulo,
    String? canonicalKey,
  }) {
    final rawKey = (canonicalKey ?? map['canonical_key'] as String?)?.trim();
    if (rawKey != null && rawKey.isNotEmpty) {
      try {
        final parsed = VerseIdentity.parseCanonicalKey(rawKey);
        return parsed.libroId == libroId && parsed.capitulo == capitulo;
      } catch (_) {}
    }
    final mapLibro = map['libro_id'];
    final mapCap = map['capitulo'];
    if (mapLibro is int && mapCap is int) {
      return mapLibro == libroId && mapCap == capitulo;
    }
    final vid = map['versiculo_id'];
    if (vid is int) {
      final primaryPrefix = libroId * 100000 + capitulo * 1000;
      final legacyPrefix = libroId * 1000000 + capitulo * 1000;
      return (vid >= primaryPrefix && vid < primaryPrefix + 1000) ||
          (vid >= legacyPrefix && vid < legacyPrefix + 1000);
    }
    return false;
  }

  Future<bool> _hasPendingHighlightOpsForChapter(
    String? uid,
    int libroId,
    int capitulo,
  ) async {
    final cleanUid = uid?.trim();
    if (cleanUid == null || cleanUid.isEmpty) return false;
    final pending = await SyncQueueService.instance.loadQueue(uid: cleanUid);
    return pending.any(
      (op) =>
          op.entityType == 'highlight' &&
          !op.requiresManualReview &&
          _highlightMapMatchesChapter(
            op.payload,
            libroId: libroId,
            capitulo: capitulo,
            canonicalKey: op.canonicalKey,
          ),
    );
  }

  /// Reconcilia los subrayados de un capítulo con las operaciones pendientes en
  /// `SyncQueueService` (*read-your-own-writes*) sin esperar a Firestore ni F5 (R9).
  Future<List<UserHighlight>> _applyPendingHighlightQueueOverlay(
    List<UserHighlight> baseHighlights, {
    required String? uid,
    required int libroId,
    required int capitulo,
  }) async {
    final cleanUid = uid?.trim();
    if (cleanUid == null || cleanUid.isEmpty) return baseHighlights;

    final pending = await SyncQueueService.instance.loadQueue(uid: cleanUid);
    final chapterOps = pending
        .where(
          (op) =>
              op.entityType == 'highlight' &&
              !op.requiresManualReview &&
              _highlightMapMatchesChapter(
                op.payload,
                libroId: libroId,
                capitulo: capitulo,
                canonicalKey: op.canonicalKey,
              ),
        )
        .toList();
    if (chapterOps.isEmpty) return baseHighlights;

    final deletedKeys = <String>{};
    final upsertsByKey = <String, UserHighlight>{};
    for (final op in chapterOps) {
      final key = (op.canonicalKey?.trim().isNotEmpty == true)
          ? op.canonicalKey!.trim()
          : op.entityId;
      if (op.operation == 'delete') {
        deletedKeys.add(key);
        deletedKeys.add(op.entityId);
        upsertsByKey.remove(key);
        upsertsByKey.remove(op.entityId);
      } else if (op.operation == 'upsert') {
        deletedKeys.remove(key);
        deletedKeys.remove(op.entityId);
        try {
          final mergedMap = Map<String, dynamic>.from(op.payload)
            ..['remote_id'] = op.entityId;
          final hl = UserHighlight.fromMap(mergedMap);
          upsertsByKey[key] = hl;
        } catch (_) {}
      }
    }

    final result = <UserHighlight>[];
    final seenKeys = <String>{};
    for (final hl in baseHighlights) {
      final cKey = hl.canonicalKey?.trim();
      final rId = (cKey != null && cKey.isNotEmpty)
          ? 'hl_${cKey.replaceAll(':', '_')}'
          : 'hl_v_${hl.versiculoId}';
      final lookupKey =
          (cKey != null && cKey.isNotEmpty) ? cKey : rId;

      if (deletedKeys.contains(lookupKey) || deletedKeys.contains(rId)) {
        continue;
      }
      if (upsertsByKey.containsKey(lookupKey)) {
        result.add(upsertsByKey.remove(lookupKey)!);
        seenKeys.add(lookupKey);
        continue;
      }
      if (upsertsByKey.containsKey(rId)) {
        result.add(upsertsByKey.remove(rId)!);
        seenKeys.add(rId);
        seenKeys.add(lookupKey);
        continue;
      }
      seenKeys.add(lookupKey);
      result.add(hl);
    }

    for (final entry in upsertsByKey.entries) {
      if (!seenKeys.contains(entry.key)) {
        result.add(entry.value);
      }
    }

    result.sort((a, b) => a.fechaCreacion.compareTo(b.fechaCreacion));
    return result;
  }

  /// Hidrata en la caché local Web (`highlightsPrefsKeyForUid`) los subrayados del
  /// capítulo consultado sin alterar los subrayados de otros capítulos.
  Future<void> _hydrateHighlightsWebCacheForChapter(
    List<UserHighlight> chapterHighlights, {
    required String? uid,
    required int libroId,
    required int capitulo,
  }) async {
    final cleanUid = uid?.trim();
    if (cleanUid == null || cleanUid.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = highlightsPrefsKeyForUid(cleanUid);
      final existing = List<String>.from(prefs.getStringList(key) ?? const []);
      existing.removeWhere((raw) {
        try {
          final m = jsonDecode(raw) as Map<String, dynamic>;
          return _highlightMapMatchesChapter(
            m,
            libroId: libroId,
            capitulo: capitulo,
          );
        } catch (_) {
          return false;
        }
      });
      for (final hl in chapterHighlights) {
        final remoteId = hl.canonicalKey != null
            ? 'hl_${hl.canonicalKey!.replaceAll(':', '_')}'
            : 'hl_v_${hl.versiculoId}';
        final map = <String, dynamic>{
          ...hl.toExtendedMap(),
          'uid': cleanUid,
          'remote_id': remoteId,
        };
        existing.add(jsonEncode(map));
      }
      await prefs.setStringList(key, existing);
    } catch (e) {
      debugPrint('ProfileRepository _hydrateHighlightsWebCacheForChapter warning: $e');
    }
  }

  Future<bool> _isHighlightAlreadyPresent({
    required String? uid,
    required int versiculoId,
    required List<String> webEntries,
    VerseIdentity? identity,
  }) async {
    final inWeb = webEntries.any((s) {
      try {
        final m = jsonDecode(s) as Map<String, dynamic>;
        if (identity != null) {
          return m['canonical_key'] == identity.canonicalKey;
        }
        return m['canonical_key'] == null && m['versiculo_id'] == versiculoId;
      } catch (_) {
        return false;
      }
    });
    if (inWeb) return true;

    final db = await _getDatabase();
    if (db != null) {
      try {
        final rows = identity != null
            ? await db.query(
                'subrayados',
                columns: ['id'],
                where: 'perfil_id = ? AND canonical_key = ?',
                whereArgs: [1, identity.canonicalKey],
                limit: 1,
              )
            : await db.query(
                'subrayados',
                columns: ['id'],
                where: 'perfil_id = ? AND canonical_key IS NULL AND versiculo_id = ?',
                whereArgs: [1, versiculoId],
                limit: 1,
              );
        if (rows.isNotEmpty) return true;
      } catch (_) {}
    }

    final cleanUid = uid?.trim();
    if (cleanUid != null && cleanUid.isNotEmpty) {
      final remoteId = identity != null
          ? identity.remoteDocId('hl')
          : 'hl_v_$versiculoId';
      final pending = await SyncQueueService.instance.loadQueue(uid: cleanUid);
      bool? pendingPresent;
      for (final op in pending) {
        if (op.entityType != 'highlight' || op.requiresManualReview) continue;
        final matches = op.entityId == remoteId ||
            (identity != null && op.canonicalKey == identity.canonicalKey);
        if (!matches) continue;
        pendingPresent = op.operation != 'delete';
      }
      if (pendingPresent == true) return true;
    }

    return false;
  }

  Future<void> addHighlight(
    int versiculoId,
    String color, {
    VerseIdentity? identity,
  }) async {
    if (!_isAuthenticated) return;

    final uid = _currentUid;
    final prefs = await SharedPreferences.getInstance();
    final prefsKey =
        (uid != null && uid.isNotEmpty) ? highlightsPrefsKeyForUid(uid) : 'verbum_highlights';
    final existingList = List<String>.from(prefs.getStringList(prefsKey) ?? const []);
    final alreadyHighlighted = await _isHighlightAlreadyPresent(
      uid: uid,
      versiculoId: versiculoId,
      webEntries: existingList,
      identity: identity,
    );
    if (!alreadyHighlighted) {
      await _enforceAnnotationLimit();
    }

    final now = DateTime.now();
    final nowIso = now.toIso8601String();
    // Identificador determinista por versículo: evita duplicados al cambiar de color
    final remoteId = identity != null
        ? identity.remoteDocId('hl')
        : 'hl_v_$versiculoId';
    final highlightModel = identity != null
        ? UserHighlight.withIdentity(
            perfilId: 1,
            identity: identity,
            versiculoId: versiculoId,
            color: color,
            fechaCreacion: now,
          )
        : UserHighlight(
            perfilId: 1,
            versiculoId: versiculoId,
            color: color,
            fechaCreacion: now,
          );
    final hlMap = {
      'remote_id': remoteId,
      'perfil_id': 1,
      'versiculo_id': versiculoId,
      'color': color,
      'fecha_creacion': nowIso,
      'updated_at': nowIso,
    };

    final db = await _getDatabase();
    if (db != null) {
      try {
        await saveHighlightSqlite(highlightModel, remoteId: remoteId);
      } catch (e) {
        debugPrint('ProfileRepository addHighlight SQLite warning: $e');
      }
    }

    if (uid != null && uid.isNotEmpty) {
      await saveHighlightWeb(highlightModel, uid: uid, remoteId: remoteId);
    } else {
      existingList.removeWhere((s) {
        try {
          final m = jsonDecode(s) as Map<String, dynamic>;
          return m['versiculo_id'] == versiculoId || m['remote_id'] == remoteId;
        } catch (_) {
          return false;
        }
      });
      existingList.add(jsonEncode(hlMap));
      await prefs.setStringList('verbum_highlights', existingList);
    }

    // No enviar IDs legados ambiguos al almacenamiento remoto sin VerseIdentity explícita
    if (identity == null && VerseIdentity.isLegacyIdAmbiguous(versiculoId)) {
      debugPrint(
        'ProfileRepository addHighlight: omitiendo envío remoto de ID legado ambiguo ($versiculoId).',
      );
      return;
    }

    try {
      if (identity != null) {
        await _firestore.enqueueAndSyncHighlightUpsert(
          highlightModel.toExtendedMap(),
          identity: identity,
        );
      } else {
        await _firestore.enqueueAndSyncHighlightUpsert(hlMap);
      }
    } catch (e) {
      debugPrint('ProfileRepository addHighlight Firestore queue warning: $e');
    }
  }

  /// Elimina en SQLite únicamente el subrayado correspondiente a `(perfil_id, canonical_key)`,
  /// sin tocar otros versículos que compartan ID legado ni registros históricos ambiguos.
  Future<void> removeHighlightSqlite(
    VerseIdentity identity, {
    int perfilId = 1,
  }) async {
    final db = await _getDatabase();
    if (db == null) return;
    await db.delete(
      'subrayados',
      where: 'perfil_id = ? AND canonical_key = ?',
      whereArgs: [perfilId, identity.canonicalKey],
    );
  }

  /// Elimina en SharedPreferences (Web) únicamente el subrayado del `uid` con igual `canonicalKey`,
  /// sin afectar otros versículos, ediciones ni registros históricos ambiguos.
  Future<void> removeHighlightWeb(
    VerseIdentity identity, {
    required String uid,
  }) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) return;

    final prefs = await SharedPreferences.getInstance();
    final key = highlightsPrefsKeyForUid(cleanUid);
    final existingList = List<String>.from(prefs.getStringList(key) ?? const []);
    final beforeLen = existingList.length;

    existingList.removeWhere((raw) {
      try {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        return m['canonical_key'] == identity.canonicalKey;
      } catch (_) {
        return false;
      }
    });

    if (existingList.length != beforeLen) {
      await prefs.setStringList(key, existingList);
    }
  }

  /// Elimina un subrayado de forma independiente usando [VerseIdentity] en SQLite, Web y Firestore.
  Future<void> removeHighlight(VerseIdentity identity) async {
    if (!_isAuthenticated) return;

    final db = await _getDatabase();
    if (db != null) {
      try {
        await removeHighlightSqlite(identity, perfilId: 1);
      } catch (e) {
        debugPrint('ProfileRepository removeHighlight SQLite warning: $e');
      }
    }

    final uid = _currentUid;
    if (uid != null && uid.isNotEmpty) {
      await removeHighlightWeb(identity, uid: uid);
    }

    try {
      await _firestore.enqueueAndSyncHighlightDelete(identity);
    } catch (e) {
      debugPrint('ProfileRepository removeHighlight Firestore queue warning: $e');
    }
  }

  Future<void> _reconcileHighlightsSqliteForChapter(
    List<UserHighlight> reconciled, {
    required int libroId,
    required int capitulo,
  }) async {
    final db = await _getDatabase();
    if (db == null) return;
    try {
      final keepKeys = reconciled
          .map((h) => h.canonicalKey?.trim())
          .whereType<String>()
          .where((k) => k.isNotEmpty)
          .toSet();
      final prefix = '${VerseIdentity.defaultEditionCode}:$libroId:$capitulo:';
      final rows = await db.query(
        'subrayados',
        columns: ['id', 'canonical_key'],
        where: 'perfil_id = ? AND canonical_key LIKE ?',
        whereArgs: [1, '$prefix%'],
      );
      for (final row in rows) {
        final ck = (row['canonical_key'] as String?)?.trim();
        if (ck != null && ck.isNotEmpty && !keepKeys.contains(ck)) {
          await db.delete(
            'subrayados',
            where: 'perfil_id = ? AND canonical_key = ?',
            whereArgs: [1, ck],
          );
        }
      }
    } catch (e) {
      debugPrint(
        'ProfileRepository _reconcileHighlightsSqliteForChapter warning: $e',
      );
    }
  }

  Future<List<UserHighlight>> getHighlightsForChapter(int libroId, int capitulo) async {
    if (!_isAuthenticated) return [];

    final uid = _currentUid;
    final chapterToken =
        (uid != null && uid.isNotEmpty) ? '$uid:$libroId:$capitulo' : null;

    // Si hay operaciones de subrayados pendientes en cola para este capítulo,
    // devolver estado local + overlay de inmediato sin esperar a Firestore (R9),
    // disparando en paralelo un intento no bloqueante de vaciado de cola.
    if (await _hasPendingHighlightOpsForChapter(uid, libroId, capitulo)) {
      unawaited(
        _firestore
            .flushPendingOperations(respectCooldown: true)
            .catchError((Object e) {
          debugPrint(
            'ProfileRepository getHighlightsForChapter background flush: $e',
          );
          return 0;
        }),
      );
      final db = await _getDatabase();
      if (db != null) {
        try {
          final sqliteHighlights =
              await getHighlightsForChapterSqlite(libroId, capitulo);
          if (sqliteHighlights.isNotEmpty) {
            return _applyPendingHighlightQueueOverlay(
              sqliteHighlights,
              uid: uid,
              libroId: libroId,
              capitulo: capitulo,
            );
          }
        } catch (e) {
          debugPrint('ProfileRepository getHighlightsForChapter SQLite warning: $e');
        }
      }
      final baseLocal = (uid != null && uid.isNotEmpty)
          ? await getHighlightsForChapterWeb(
              libroId,
              capitulo,
              uid: uid,
              includeLegacyGlobalFallback: true,
            )
          : const <UserHighlight>[];
      return _applyPendingHighlightQueueOverlay(
        baseLocal,
        uid: uid,
        libroId: libroId,
        capitulo: capitulo,
      );
    }

    // 1. Firestore (distinguiendo capítulo vacío legítimo de fallo de lectura)
    try {
      final cloud = await _firestore.getHighlights(
        libroId: libroId,
        capitulo: capitulo,
        rethrowOnError: true,
      );
      if (cloud.isNotEmpty) {
        final reconciled = await _applyPendingHighlightQueueOverlay(
          cloud,
          uid: uid,
          libroId: libroId,
          capitulo: capitulo,
        );
        if (chapterToken != null) {
          _hydratedRemoteHighlightChapters.add(chapterToken);
        }
        await _hydrateHighlightsWebCacheForChapter(
          reconciled,
          uid: uid,
          libroId: libroId,
          capitulo: capitulo,
        );
        await _reconcileHighlightsSqliteForChapter(
          reconciled,
          libroId: libroId,
          capitulo: capitulo,
        );
        return reconciled;
      }
      if (chapterToken != null &&
          _hydratedRemoteHighlightChapters.contains(chapterToken)) {
        final reconciled = await _applyPendingHighlightQueueOverlay(
          const <UserHighlight>[],
          uid: uid,
          libroId: libroId,
          capitulo: capitulo,
        );
        await _hydrateHighlightsWebCacheForChapter(
          reconciled,
          uid: uid,
          libroId: libroId,
          capitulo: capitulo,
        );
        await _reconcileHighlightsSqliteForChapter(
          reconciled,
          libroId: libroId,
          capitulo: capitulo,
        );
        return reconciled;
      }
    } catch (e) {
      debugPrint('ProfileRepository getHighlightsForChapter cloud warning: $e');
    }

    // 2. Fallback local SQLite (offline o sin remoto hidratado)
    final db = await _getDatabase();
    if (db != null) {
      try {
        final sqliteHighlights =
            await getHighlightsForChapterSqlite(libroId, capitulo);
        if (sqliteHighlights.isNotEmpty) {
          return _applyPendingHighlightQueueOverlay(
            sqliteHighlights,
            uid: uid,
            libroId: libroId,
            capitulo: capitulo,
          );
        }
      } catch (e) {
        debugPrint('ProfileRepository getHighlightsForChapter SQLite warning: $e');
      }
    }

    if (uid != null && uid.isNotEmpty) {
      final webHighlights = await getHighlightsForChapterWeb(
        libroId,
        capitulo,
        uid: uid,
        includeLegacyGlobalFallback: true,
      );
      if (webHighlights.isNotEmpty) {
        return _applyPendingHighlightQueueOverlay(
          webHighlights,
          uid: uid,
          libroId: libroId,
          capitulo: capitulo,
        );
      }
    }

    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList('verbum_highlights') ?? [];
    final primaryPrefix = libroId * 100000 + capitulo * 1000;
    final legacyPrefix = libroId * 1000000 + capitulo * 1000;
    final filtered = list
        .map((s) => UserHighlight.fromMap(jsonDecode(s) as Map<String, dynamic>))
        .where((h) =>
            (h.versiculoId >= primaryPrefix && h.versiculoId < primaryPrefix + 1000) ||
            (h.versiculoId >= legacyPrefix && h.versiculoId < legacyPrefix + 1000))
        .toList();
    filtered.sort((a, b) => a.fechaCreacion.compareTo(b.fechaCreacion));
    return _applyPendingHighlightQueueOverlay(
      filtered,
      uid: uid,
      libroId: libroId,
      capitulo: capitulo,
    );
  }

  Future<String> addNote(
    int versiculoId,
    String contenido, {
    VerseIdentity? identity,
    String? remoteIdOverride,
  }) async {
    if (!_isAuthenticated) return '';
    await _enforceAnnotationLimit();

    final now = DateTime.now();
    final nowIso = now.toIso8601String();
    final remoteId = (remoteIdOverride != null && remoteIdOverride.trim().isNotEmpty)
        ? remoteIdOverride.trim()
        : IdGenerator.uuidV4();
    final noteModel = identity != null
        ? UserNote.withIdentity(
            remoteId: remoteId,
            perfilId: 1,
            identity: identity,
            versiculoId: versiculoId,
            contenido: contenido,
            fechaCreacion: now,
            fechaModificacion: now,
          )
        : UserNote(
            remoteId: remoteId,
            perfilId: 1,
            versiculoId: versiculoId,
            contenido: contenido,
            fechaCreacion: now,
            fechaModificacion: now,
          );
    final noteMap = {
      'remote_id': remoteId,
      'perfil_id': 1,
      'versiculo_id': versiculoId,
      'contenido': contenido,
      'fecha_creacion': nowIso,
      'fecha_modificacion': nowIso,
    };

    final db = await _getDatabase();
    if (db != null) {
      try {
        await saveNoteSqlite(noteModel, remoteId: remoteId);
      } catch (e) {
        debugPrint('ProfileRepository addNote SQLite warning: $e');
      }
    }

    final uid = _currentUid;
    if (uid != null && uid.isNotEmpty) {
      await saveNoteWeb(noteModel, uid: uid, remoteId: remoteId);
    } else {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList('verbum_notes') ?? [];
      list.add(jsonEncode(noteMap));
      await prefs.setStringList('verbum_notes', list);
    }

    // No enviar IDs legados ambiguos al almacenamiento remoto sin VerseIdentity explícita
    if (identity == null && VerseIdentity.isLegacyIdAmbiguous(versiculoId)) {
      debugPrint(
        'ProfileRepository addNote: omitiendo envío remoto de ID legado ambiguo ($versiculoId).',
      );
      return remoteId;
    }

    // Registrar durablemente en SyncQueueService (write-ahead) ANTES de confirmar al usuario
    // y sincronizar en background por la cola serializada con control de revisiones.
    try {
      if (identity != null) {
        await _firestore.enqueueAndSyncNoteUpsert(
          noteModel.toExtendedMap(),
          identity: identity,
        );
      } else {
        await _firestore.enqueueAndSyncNoteUpsert(noteMap);
      }
    } catch (e) {
      debugPrint('ProfileRepository addNote Firestore queue warning: $e');
    }
    return remoteId;
  }

  /// Consulta todas las notas activas de un versículo específico utilizando `canonicalKey`.
  Future<List<UserNote>> getNotesForVerse(VerseIdentity identity) async {
    if (!_isAuthenticated) return [];

    final db = await _getDatabase();
    if (db != null) {
      try {
        final sqliteNotes =
            await getNotesByCanonicalKeySqlite(identity.canonicalKey);
        if (sqliteNotes.isNotEmpty) {
          return _applyPendingNoteQueueOverlay(
            sqliteNotes,
            uid: _currentUid,
            filterCanonicalKey: identity.canonicalKey,
          );
        }
      } catch (e) {
        debugPrint('ProfileRepository getNotesForVerse SQLite warning: $e');
      }
    }

    try {
      final cloudNotes =
          await _firestore.getNotesByCanonicalKey(identity.canonicalKey);
      if (cloudNotes.isNotEmpty) {
        return _applyPendingNoteQueueOverlay(
          cloudNotes,
          uid: _currentUid,
          filterCanonicalKey: identity.canonicalKey,
        );
      }
    } catch (e) {
      debugPrint('ProfileRepository getNotesForVerse cloud warning: $e');
    }

    final uid = _currentUid;
    if (uid != null && uid.isNotEmpty) {
      final webNotes = await getNotesByCanonicalKeyWeb(
        identity.canonicalKey,
        uid: uid,
        includeLegacyGlobalFallback: true,
      );
      return _applyPendingNoteQueueOverlay(
        webNotes,
        uid: uid,
        filterCanonicalKey: identity.canonicalKey,
      );
    }
    return [];
  }

  /// Edita una nota en SQLite por su `remote_id` estable sin alterar su identidad canónica
  /// ni tocar registros históricos ambiguos (`canonical_key IS NULL`).
  Future<void> updateNoteSqlite({
    required String remoteId,
    required String contenido,
    int perfilId = 1,
  }) async {
    final db = await _getDatabase();
    if (db == null) return;
    await db.update(
      'notas',
      {
        'contenido': contenido,
        'fecha_modificacion': DateTime.now().toIso8601String(),
      },
      where:
          'perfil_id = ? AND remote_id = ? AND canonical_key IS NOT NULL AND deleted_at IS NULL',
      whereArgs: [perfilId, remoteId],
    );
  }

  /// Edita una nota en SharedPreferences (Web) por su `remote_id` estable sin alterar su identidad
  /// ni duplicar entradas.
  Future<void> updateNoteWeb({
    required String remoteId,
    required String contenido,
    required String uid,
  }) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) return;

    final prefs = await SharedPreferences.getInstance();
    final key = notesPrefsKeyForUid(cleanUid);
    final existingList = List<String>.from(prefs.getStringList(key) ?? const []);
    bool changed = false;

    for (int i = 0; i < existingList.length; i++) {
      try {
        final m = jsonDecode(existingList[i]) as Map<String, dynamic>;
        if (m['remote_id'] == remoteId && m['canonical_key'] != null) {
          m['contenido'] = contenido;
          m['fecha_modificacion'] = DateTime.now().toIso8601String();
          existingList[i] = jsonEncode(m);
          changed = true;
          break;
        }
      } catch (_) {}
    }

    if (changed) {
      await prefs.setStringList(key, existingList);
    }
  }

  /// Edita una nota personal conservando exactamente su `remote_id` y su identidad canónica.
  Future<void> updateNote({
    required String remoteId,
    required VerseIdentity identity,
    required String contenido,
  }) async {
    if (!_isAuthenticated) return;

    final db = await _getDatabase();
    if (db != null) {
      try {
        await updateNoteSqlite(remoteId: remoteId, contenido: contenido, perfilId: 1);
      } catch (e) {
        debugPrint('ProfileRepository updateNote SQLite warning: $e');
      }
    }

    final uid = _currentUid;
    if (uid != null && uid.isNotEmpty) {
      await updateNoteWeb(remoteId: remoteId, contenido: contenido, uid: uid);
    }

    // Registrar durablemente la edición en SyncQueueService (write-ahead) antes de confirmar
    try {
      await _firestore.enqueueAndSyncNoteUpdate(
        remoteId: remoteId,
        identity: identity,
        contenido: contenido,
      );
    } catch (e) {
      debugPrint('ProfileRepository updateNote Firestore queue warning: $e');
    }
  }

  /// Elimina una nota en SQLite por su `remote_id` estable sin tocar otras notas
  /// ni registros históricos ambiguos (`canonical_key IS NULL`).
  Future<void> deleteNoteSqlite({
    required String remoteId,
    int perfilId = 1,
  }) async {
    final db = await _getDatabase();
    if (db == null) return;
    await db.delete(
      'notas',
      where: 'perfil_id = ? AND remote_id = ? AND canonical_key IS NOT NULL',
      whereArgs: [perfilId, remoteId],
    );
  }

  /// Elimina una nota en SharedPreferences (Web) por su `remote_id` estable sin tocar otras notas
  /// ni registros históricos ambiguos.
  Future<void> deleteNoteWeb({
    required String remoteId,
    required String uid,
  }) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) return;

    final prefs = await SharedPreferences.getInstance();
    final key = notesPrefsKeyForUid(cleanUid);
    final existingList = List<String>.from(prefs.getStringList(key) ?? const []);
    final beforeLen = existingList.length;

    existingList.removeWhere((raw) {
      try {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        return m['remote_id'] == remoteId && m['canonical_key'] != null;
      } catch (_) {
        return false;
      }
    });

    if (existingList.length != beforeLen) {
      await prefs.setStringList(key, existingList);
    }
  }

  /// Elimina una nota personal por su `remote_id` estable en SQLite, Web y Firestore.
  Future<void> deleteNote({
    required String remoteId,
    required VerseIdentity identity,
  }) async {
    if (!_isAuthenticated) return;

    final db = await _getDatabase();
    if (db != null) {
      try {
        await deleteNoteSqlite(remoteId: remoteId, perfilId: 1);
      } catch (e) {
        debugPrint('ProfileRepository deleteNote SQLite warning: $e');
      }
    }

    final uid = _currentUid;
    if (uid != null && uid.isNotEmpty) {
      await deleteNoteWeb(remoteId: remoteId, uid: uid);
    }

    // Registrar eliminación durablemente en SyncQueueService (write-ahead) por remoteId y UID
    try {
      await _firestore.enqueueAndSyncNoteDelete(
        remoteId: remoteId,
        identity: identity,
      );
    } catch (e) {
      debugPrint('ProfileRepository deleteNote Firestore queue warning: $e');
    }
  }

  Future<void> _reconcileNotesSqliteFromCloud(
    List<UserNote> reconciled,
  ) async {
    final db = await _getDatabase();
    if (db == null) return;
    try {
      final keepRemoteIds = reconciled
          .map((n) => n.remoteId?.trim())
          .whereType<String>()
          .where((id) => id.isNotEmpty)
          .toSet();
      // Solo reconciliar notas canónicas con remote_id; preservar históricos ambiguos (canonical_key IS NULL)
      final rows = await db.query(
        'notas',
        columns: ['id', 'remote_id', 'canonical_key'],
        where: 'perfil_id = ? AND canonical_key IS NOT NULL',
        whereArgs: [1],
      );
      for (final row in rows) {
        final rid = (row['remote_id'] as String?)?.trim();
        if (rid != null && rid.isNotEmpty && !keepRemoteIds.contains(rid)) {
          await db.delete(
            'notas',
            where: 'perfil_id = ? AND remote_id = ?',
            whereArgs: [1, rid],
          );
        }
      }
    } catch (e) {
      debugPrint('ProfileRepository _reconcileNotesSqliteFromCloud warning: $e');
    }
  }

  Future<List<UserNote>> getAllNotes() async {
    if (!_isAuthenticated) return [];

    final uid = _currentUid;

    // 1. Firestore (distinguiendo colección vacía legítima de fallo de lectura)
    try {
      final cloudNotes = await _firestore.getNotes(rethrowOnError: true);
      if (cloudNotes.isNotEmpty) {
        final reconciled = await _applyPendingNoteQueueOverlay(
          cloudNotes,
          uid: uid,
        );
        if (uid != null && uid.isNotEmpty) {
          _hydratedRemoteNotesUids.add(uid);
        }
        await _hydrateNotesWebCache(reconciled, uid: uid);
        await _reconcileNotesSqliteFromCloud(reconciled);
        return reconciled;
      }
      if (uid != null &&
          uid.isNotEmpty &&
          _hydratedRemoteNotesUids.contains(uid)) {
        final reconciled = await _applyPendingNoteQueueOverlay(
          const <UserNote>[],
          uid: uid,
        );
        await _hydrateNotesWebCache(reconciled, uid: uid);
        await _reconcileNotesSqliteFromCloud(reconciled);
        return reconciled;
      }
    } catch (e) {
      debugPrint('ProfileRepository getAllNotes cloud warning: $e');
    }

    // 2. Fallback local SQLite (offline o sin remoto hidratado)
    final db = await _getDatabase();
    if (db != null) {
      try {
        final sqliteNotes = await getAllNotesSqlite();
        if (sqliteNotes.isNotEmpty) {
          return _applyPendingNoteQueueOverlay(sqliteNotes, uid: uid);
        }
      } catch (e) {
        debugPrint('ProfileRepository getAllNotes SQLite warning: $e');
      }
    }

    if (uid != null && uid.isNotEmpty) {
      final webNotes = await getAllNotesWeb(
        uid: uid,
        includeLegacyGlobalFallback: true,
      );
      if (webNotes.isNotEmpty) {
        return _applyPendingNoteQueueOverlay(webNotes, uid: uid);
      }
    }

    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList('verbum_notes') ?? [];
    final localNotes = list
        .map((s) => UserNote.fromMap(jsonDecode(s) as Map<String, dynamic>))
        .toList();
    localNotes.sort((a, b) => b.fechaModificacion.compareTo(a.fechaModificacion));
    return _applyPendingNoteQueueOverlay(localNotes, uid: uid);
  }

  // ==================== EXPORTACIÓN / IMPORTACIÓN JSON ====================

  Future<String> exportBackupJson() async {
    final profile = await getProfile();
    final passages = await getSavedPassages();
    final bookmark = await getBookmark();
    final notes = await getAllNotes();

    final data = {
      'version': '1.1',
      'app': 'Verbum',
      'fechaExportacion': DateTime.now().toIso8601String(),
      'perfil': profile.toMap(),
      'marcador': bookmark?.toMap(),
      'pasajes': passages.map((p) => p.toMap()).toList(),
      'notas': notes.map((n) => n.toMap()).toList(),
    };

    return const JsonEncoder.withIndent('  ').convert(data);
  }

  Future<bool> importBackupJson(String jsonString) async {
    try {
      final data = jsonDecode(jsonString) as Map<String, dynamic>;
      if (data['perfil'] != null) {
        final profileMap = Map<String, dynamic>.from(data['perfil'] as Map);
        if (profileMap['preferencias'] is Map) {
          final cleanPrefs =
              Map<String, dynamic>.from(profileMap['preferencias'] as Map);
          cleanPrefs.remove('esCustodio');
          cleanPrefs.remove('custodio');
          cleanPrefs.remove('tier');
          cleanPrefs.remove('role');
          profileMap['preferencias'] = cleanPrefs;
        }
        final profile = UserProfile.fromMap(profileMap);
        await updateProfile(profile);
      }
      if (data['marcador'] != null) {
        final bookmark = Bookmark.fromMap(data['marcador'] as Map<String, dynamic>);
        await saveBookmark(bookmark);
      }
      if (data['pasajes'] != null && data['pasajes'] is List) {
        for (final p in data['pasajes']) {
          await savePassage(SavedPassage.fromMap(p as Map<String, dynamic>));
        }
      }
      return true;
    } catch (e) {
      debugPrint('ProfileRepository importBackupJson error: $e');
      return false;
    }
  }
}
