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
import 'auth_service.dart';
import 'entitlement_service.dart';
import 'sync_queue_service.dart';

/// Servicio de sincronización offline-first con Cloud Firestore.
/// Cada usuario posee su propio árbol: users/{uid}/...
/// - Usa identificadores únicos (UUID / deterministas) para prevenir duplicados.
/// - Encola operaciones fallidas en SyncQueueService para reintentos controlados.
/// - Mantiene tombstones locales para que registros eliminados no reaparezcan.
class FirestoreSyncService {
  static final FirestoreSyncService instance = FirestoreSyncService._();
  FirestoreSyncService._();

  final FirebaseFirestore _db = FirebaseFirestore.instance;
  final SyncQueueService _queue = SyncQueueService.instance;

  static const Duration _timeout = Duration(seconds: 10);
  static const String _deletedPassagesPrefix = 'verbum_deleted_passages_v2_';

  String? get _uid => AuthService.instance.uid;
  bool get _hasUser => _uid != null;
  String get _deletedPassagesKey => '$_deletedPassagesPrefix${_uid ?? 'anonymous'}';

  DocumentReference<Map<String, dynamic>> _userDoc() =>
      _db.collection('users').doc(_uid!);

  /// Limpia claves reservadas de permisos que nunca deben escribirse desde cliente.
  Map<String, dynamic> _sanitizeProfilePreferences(Map<String, dynamic> prefs) =>
      EntitlementService.sanitizePreferences(prefs);

  Future<Set<String>> _getDeletedPassageIds() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return (prefs.getStringList(_deletedPassagesKey) ?? []).toSet();
    } catch (_) {
      return {};
    }
  }

  Future<void> markPassageDeletedLocally(String docId) async {
    if (docId.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final set = (prefs.getStringList(_deletedPassagesKey) ?? []).toSet();
    set.add(docId);
    await prefs.setStringList(_deletedPassagesKey, set.toList());
  }

  Future<void> clearTombstones() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_deletedPassagesKey);
  }

  // ==================== COLA OFFLINE / REINTENTOS ====================

  Future<int> flushPendingOperations() async {
    if (!_hasUser) return 0;
    return _queue.flush((op) async {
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
            // Tombstone remoto persistente para sincronización multidispositivo
            await _userDoc()
                .collection('passages')
                .doc(op.entityId)
                .set(
                  {
                    'remote_id': op.entityId,
                    'deleted': true,
                    'deleted_at': DateTime.now().toUtc().toIso8601String(),
                    'updated_at': DateTime.now().toUtc().toIso8601String(),
                  },
                  SetOptions(merge: true),
                )
                .timeout(_timeout);
          } else {
            await _userDoc()
                .collection('passages')
                .doc(op.entityId)
                .set(op.payload, SetOptions(merge: true))
                .timeout(_timeout);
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
          await _userDoc()
              .collection('highlights')
              .doc(op.entityId)
              .set(op.payload, SetOptions(merge: true))
              .timeout(_timeout);
          break;
        case 'note':
          await _userDoc()
              .collection('notes')
              .doc(op.entityId)
              .set(op.payload, SetOptions(merge: true))
              .timeout(_timeout);
          break;
      }
    }, uid: _uid);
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

  Future<List<SavedPassage>> getSavedPassages({String? etiqueta}) async {
    if (!_hasUser) return [];
    try {
      // Intentar vaciar eliminaciones/cambios pendientes antes de leer
      await flushPendingOperations();
      final deletedIds = await _getDeletedPassageIds();

      Query<Map<String, dynamic>> query = _userDoc().collection('passages');

      if (etiqueta != null && etiqueta != 'Todos') {
        query = query.where('etiqueta', isEqualTo: etiqueta);
      } else {
        query = query.orderBy('fecha_guardado', descending: true);
      }

      final snap = await query.get().timeout(_timeout);
      final list = <SavedPassage>[];
      for (final d in snap.docs) {
        final data = Map<String, dynamic>.from(d.data());
        // Respetar tanto tombstones locales como soft-delete remoto (multidispositivo)
        if (data['deleted'] == true || deletedIds.contains(d.id)) {
          await markPassageDeletedLocally(d.id);
          continue;
        }
        data['remote_id'] = d.id;
        data['id'] = (data['id'] as int?) ?? int.tryParse(d.id) ?? d.id.hashCode;
        list.add(SavedPassage.fromMap(data));
      }
      list.sort((a, b) => b.fechaGuardado.compareTo(a.fechaGuardado));
      return list;
    } catch (e) {
      debugPrint('FirestoreSyncService getSavedPassages: $e');
    }
    return [];
  }

  Future<String> savePassage(SavedPassage passage) async {
    if (!_hasUser) return '';
    final docId = (passage.remoteId != null && passage.remoteId!.isNotEmpty)
        ? passage.remoteId!
        : IdGenerator.deterministicId(
            'psg',
            '${passage.libroId}|${passage.capituloInicio}|${passage.versiculoInicio}|${passage.fechaGuardado.toIso8601String()}',
          );

    final payload = {
      ...passage.copyWith(remoteId: docId, updatedAt: DateTime.now()).toMap(),
      'remote_id': docId,
      'updated_at': DateTime.now().toIso8601String(),
    };

    try {
      await _userDoc()
          .collection('passages')
          .doc(docId)
          .set(payload, SetOptions(merge: true))
          .timeout(_timeout);
      return docId;
    } catch (e) {
      debugPrint('FirestoreSyncService savePassage enqueued: $e');
      await _queue.enqueue(
        uid: _uid,
        entityType: 'passage',
        entityId: docId,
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
      'remote_id': docId,
      'deleted': true,
      'deleted_at': nowIso,
      'updated_at': nowIso,
    };
    try {
      // Soft-delete persistente en Firestore para garantizar propagación multidispositivo
      await _userDoc()
          .collection('passages')
          .doc(docId)
          .set(tombstonePayload, SetOptions(merge: true))
          .timeout(_timeout);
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

  Future<String> addHighlight(Map<String, dynamic> hlMap) async {
    if (!_hasUser) return '';
    final versiculoId = hlMap['versiculo_id'];
    final docId = (hlMap['remote_id'] as String?) ??
        (versiculoId != null
            ? 'hl_v_$versiculoId'
            : IdGenerator.deterministicId(
                'hl',
                '${hlMap['versiculo_id']}|${hlMap['color']}|${hlMap['fecha_creacion']}',
              ));
    final payload = {
      ...hlMap,
      'remote_id': docId,
      'updated_at': DateTime.now().toIso8601String(),
    };

    try {
      await _userDoc()
          .collection('highlights')
          .doc(docId)
          .set(payload, SetOptions(merge: true))
          .timeout(_timeout);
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

  Future<List<UserHighlight>> getHighlights({int? libroId, int? capitulo}) async {
    if (!_hasUser) return [];
    try {
      final snap = await _userDoc()
          .collection('highlights')
          .get()
          .timeout(_timeout);
      final list = snap.docs.map((d) {
        final data = Map<String, dynamic>.from(d.data());
        data['id'] = (data['id'] as int?) ?? d.id.hashCode;
        return UserHighlight.fromMap(data);
      }).toList();

      if (libroId != null && capitulo != null) {
        final primaryPrefix = libroId * 100000 + capitulo * 1000;
        final legacyPrefix = libroId * 1000000 + capitulo * 1000;
        final filtered = list.where((h) {
          final vId = h.versiculoId;
          if (vId >= primaryPrefix && vId < primaryPrefix + 1000) return true;
          if (vId >= legacyPrefix && vId < legacyPrefix + 1000) return true;
          return h.referencia != null && h.referencia!.contains(' $capitulo:');
        }).toList();
        filtered.sort((a, b) => a.fechaCreacion.compareTo(b.fechaCreacion));
        return filtered;
      }
      list.sort((a, b) => a.fechaCreacion.compareTo(b.fechaCreacion));
      return list;
    } catch (e) {
      debugPrint('FirestoreSyncService getHighlights: $e');
      return [];
    }
  }

  // ==================== NOTAS ====================

  Future<String> addNote(Map<String, dynamic> noteMap) async {
    if (!_hasUser) return '';
    final docId = (noteMap['remote_id'] as String?) ??
        IdGenerator.deterministicId(
          'note',
          '${noteMap['versiculo_id']}|${noteMap['contenido']}|${noteMap['fecha_creacion']}',
        );
    final payload = {
      ...noteMap,
      'remote_id': docId,
      'fecha_modificacion': DateTime.now().toIso8601String(),
    };

    try {
      await _userDoc()
          .collection('notes')
          .doc(docId)
          .set(payload, SetOptions(merge: true))
          .timeout(_timeout);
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

  Future<List<UserNote>> getNotes() async {
    if (!_hasUser) return [];
    try {
      final snap = await _userDoc()
          .collection('notes')
          .get()
          .timeout(_timeout);
      final list = snap.docs.map((d) {
        final data = Map<String, dynamic>.from(d.data());
        data['id'] = (data['id'] as int?) ?? d.id.hashCode;
        return UserNote.fromMap(data);
      }).toList();
      list.sort((a, b) => b.fechaModificacion.compareTo(a.fechaModificacion));
      return list;
    } catch (e) {
      debugPrint('FirestoreSyncService getNotes: $e');
      return [];
    }
  }

  Future<int> getAnnotationsCount() async {
    if (!_hasUser) return 0;
    try {
      final notesSnap = await _userDoc().collection('notes').get().timeout(_timeout);
      final hlSnap = await _userDoc().collection('highlights').get().timeout(_timeout);
      return notesSnap.docs.length + hlSnap.docs.length;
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
