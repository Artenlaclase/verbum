import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:verbum/core/services/firestore_sync_service.dart';
import 'package:verbum/core/services/sync_queue_service.dart';
import 'package:verbum/core/utils/legacy_verse_id_resolver.dart';
import 'package:verbum/core/utils/verse_identity.dart';
import 'package:verbum/features/profile/models/user_annotation.dart';

class _RealHttpOverrides extends HttpOverrides {}

/// Almacén en memoria que emula la jerarquía `users/{uid}/{collection}/{docId}` de Firestore.
class _InMemoryFirestoreStore {
  final Map<String, Map<String, Map<String, Map<String, dynamic>>>> _data = {};
  bool failWrites = false;

  Future<void> write(
    String uid,
    String collection,
    String docId,
    Map<String, dynamic> payload,
  ) async {
    if (failWrites) {
      throw const SocketException('Simulated offline failure');
    }
    _data.putIfAbsent(uid, () => {});
    _data[uid]!.putIfAbsent(collection, () => {});
    final existing = _data[uid]![collection]![docId] ?? <String, dynamic>{};
    _data[uid]![collection]![docId] = {
      ...existing,
      ...payload,
    };
  }

  Future<List<Map<String, dynamic>>> read(String uid, String collection) async {
    final col = _data[uid]?[collection];
    if (col == null) return [];
    return col.entries.map((e) {
      final map = Map<String, dynamic>.from(e.value);
      map['remote_id'] = (map['remote_id'] as String?) ?? e.key;
      map['id'] = (map['id'] as int?) ?? e.key.hashCode;
      return map;
    }).toList();
  }

  Map<String, Map<String, dynamic>> rawCollection(String uid, String collection) {
    return _data[uid]?[collection] ?? const {};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late BibleCorpusIndex rvr09Corpus;
  late LegacyVerseIdResolver resolver;
  late _InMemoryFirestoreStore store;
  late String currentUid;
  late FirestoreSyncService sync;

  final now = DateTime.utc(2026, 12, 6, 21, 0, 0);
  final psalm101Rvr = VerseIdentity(
    editionCode: 'RVR09',
    libroId: 19,
    capitulo: 101,
    versiculo: 1,
  );
  final prov1Rvr = VerseIdentity(
    editionCode: 'RVR09',
    libroId: 20,
    capitulo: 1,
    versiculo: 1,
  );
  final psalm101Kjv = VerseIdentity(
    editionCode: 'KJV',
    libroId: 19,
    capitulo: 101,
    versiculo: 1,
  );

  setUpAll(() {
    rvr09Corpus = BibleCorpusIndex.fromDirectory(
      Directory('assets/bible/books'),
      editionCode: VerseIdentity.defaultEditionCode,
    );
    resolver = LegacyVerseIdResolver(corpus: rvr09Corpus);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = _InMemoryFirestoreStore();
    currentUid = 'uid_alice';
    sync = FirestoreSyncService.forTesting(
      uidProvider: () => currentUid,
      legacyResolver: resolver,
      docWriter: store.write,
      collectionReader: store.read,
      queue: SyncQueueService.instance,
    );
    await SyncQueueService.instance.clear(uid: 'uid_alice');
    await SyncQueueService.instance.clear(uid: 'uid_bob');
  });

  group('FirestoreSyncService - Identidad canónica, Salmos 101:1 vs Proverbios 1:1', () {
    test('Usa IDs remotos deterministas para subrayados y separa Salmos 101:1 de Proverbios 1:1', () async {
      final hlPsalm = UserHighlight.withIdentity(
        identity: psalm101Rvr,
        color: '#FFEB3B',
        fechaCreacion: now,
      );
      final hlProv = UserHighlight.withIdentity(
        identity: prov1Rvr,
        color: '#4CAF50',
        fechaCreacion: now,
      );

      final docIdPsalm1 = await sync.addHighlight(hlPsalm.toExtendedMap());
      final docIdProv = await sync.addHighlight(hlProv.toExtendedMap());

      expect(docIdPsalm1, equals('hl_RVR09_19_101_1'));
      expect(docIdProv, equals('hl_RVR09_20_1_1'));
      expect(docIdPsalm1, isNot(equals(docIdProv)));

      // Actualizar color de Salmos 101:1 reutiliza el mismo docId determinista (0 duplicados)
      final docIdPsalm2 = await sync.addHighlight(
        UserHighlight.withIdentity(
          identity: psalm101Rvr,
          color: '#2196F3',
          fechaCreacion: now.add(const Duration(seconds: 5)),
        ).toExtendedMap(),
      );
      expect(docIdPsalm2, equals('hl_RVR09_19_101_1'));
      expect(store.rawCollection('uid_alice', 'highlights').length, equals(2));

      final fetchedPsalm = await sync.getHighlightByCanonicalKey('RVR09:19:101:1');
      final fetchedProv = await sync.getHighlightByCanonicalKey('RVR09:20:1:1');
      expect(fetchedPsalm?.color, equals('#2196F3'));
      expect(fetchedProv?.color, equals('#4CAF50'));

      final chPsalm = await sync.getHighlights(libroId: 19, capitulo: 101);
      final chProv = await sync.getHighlights(libroId: 20, capitulo: 1);
      expect(chPsalm.length, equals(1));
      expect(chPsalm.first.canonicalKey, equals('RVR09:19:101:1'));
      expect(chProv.length, equals(1));
      expect(chProv.first.canonicalKey, equals('RVR09:20:1:1'));
    });

    test('Genera IDs únicos para múltiples notas y estables ante reintentos offline', () async {
      final note1 = UserNote.withIdentity(
        identity: psalm101Rvr,
        contenido: 'Primera reflexión Salmos 101:1',
        fechaCreacion: now,
        fechaModificacion: now,
      );
      final note2 = UserNote.withIdentity(
        identity: psalm101Rvr,
        contenido: 'Segunda reflexión Salmos 101:1',
        fechaCreacion: now.add(const Duration(minutes: 1)),
        fechaModificacion: now.add(const Duration(minutes: 1)),
      );
      final noteProv = UserNote.withIdentity(
        identity: prov1Rvr,
        contenido: 'Nota en Proverbios 1:1',
        fechaCreacion: now,
        fechaModificacion: now,
      );

      // Simular fallo offline en la primera nota -> se encola con docId estable
      store.failWrites = true;
      final queuedDocId = await sync.addNote(note1.toExtendedMap());
      expect(queuedDocId, isNotEmpty);
      expect(store.rawCollection('uid_alice', 'notes'), isEmpty);

      // Reintentar escritura del mismo payload antes de reconectar -> mismo docId
      final retryDocId = await sync.addNote(note1.toExtendedMap());
      expect(retryDocId, equals(queuedDocId));

      // Reconectar y vaciar cola pendiente -> exactamente 1 documento para note1
      store.failWrites = false;
      final flushed = await sync.flushPendingOperations();
      expect(flushed, equals(1));

      final docId2 = await sync.addNote(note2.toExtendedMap());
      final docIdProv = await sync.addNote(noteProv.toExtendedMap());
      expect(docId2, isNot(equals(queuedDocId)));
      expect(docIdProv, isNot(equals(queuedDocId)));

      final psalmNotes = await sync.getNotesByCanonicalKey('RVR09:19:101:1');
      final provNotes = await sync.getNotesByCanonicalKey('RVR09:20:1:1');
      expect(psalmNotes.length, equals(2));
      expect(provNotes.length, equals(1));
      expect(provNotes.first.contenido, equals('Nota en Proverbios 1:1'));
    });
  });

  group('FirestoreSyncService - Aislamiento por UID y edición bíblica', () {
    test('Aísla subrayados y notas por UID y edición (RVR09 vs KJV)', () async {
      // Alice guarda en RVR09 y en KJV
      final idRvr = await sync.addHighlight(
        UserHighlight.withIdentity(
          identity: psalm101Rvr,
          color: '#FFEB3B',
          fechaCreacion: now,
        ).toExtendedMap(),
      );
      final idKjv = await sync.addHighlight(
        UserHighlight.withIdentity(
          identity: psalm101Kjv,
          color: '#E91E63',
          fechaCreacion: now,
        ).toExtendedMap(),
      );
      expect(idRvr, equals('hl_RVR09_19_101_1'));
      expect(idKjv, equals('hl_KJV_19_101_1'));

      await sync.addNote(
        UserNote.withIdentity(
          identity: psalm101Rvr,
          contenido: 'Nota RVR09',
          fechaCreacion: now,
          fechaModificacion: now,
        ).toExtendedMap(),
      );
      await sync.addNote(
        UserNote.withIdentity(
          identity: psalm101Kjv,
          contenido: 'Note KJV',
          fechaCreacion: now,
          fechaModificacion: now,
        ).toExtendedMap(),
      );

      // Aislamiento por edición dentro de uid_alice
      final aliceRvr = await sync.getHighlights(
        libroId: 19,
        capitulo: 101,
        editionCode: 'RVR09',
      );
      final aliceKjv = await sync.getHighlights(
        libroId: 19,
        capitulo: 101,
        editionCode: 'KJV',
      );
      expect(aliceRvr.length, equals(1));
      expect(aliceRvr.first.canonicalKey, equals('RVR09:19:101:1'));
      expect(aliceKjv.length, equals(1));
      expect(aliceKjv.first.canonicalKey, equals('KJV:19:101:1'));

      final notesRvr = await sync.getNotes(editionCode: 'RVR09');
      final notesKjv = await sync.getNotes(editionCode: 'KJV');
      expect(notesRvr.length, equals(1));
      expect(notesRvr.first.contenido, equals('Nota RVR09'));
      expect(notesKjv.length, equals(1));
      expect(notesKjv.first.contenido, equals('Note KJV'));

      // Cambiar a uid_bob: aislamiento total
      currentUid = 'uid_bob';
      expect(await sync.getHighlights(libroId: 19, capitulo: 101), isEmpty);
      expect(await sync.getNotes(), isEmpty);
    });
  });

  group('FirestoreSyncService - Conservación de históricos y bloqueo de ambiguos', () {
    test('Bloquea escritura/encolado de IDs ambiguos y conserva históricos intactos sin autoasignación', () async {
      // 1. Intento de escribir subrayado y nota con ID legado ambiguo (2001001) sin VerseIdentity
      final blockedHl = await sync.addHighlight({
        'versiculo_id': 2001001,
        'color': '#FFEB3B',
        'fecha_creacion': now.toIso8601String(),
      });
      final blockedNote = await sync.addNote({
        'versiculo_id': 2001001,
        'contenido': 'Nota ambigua bloqueada',
        'fecha_creacion': now.toIso8601String(),
      });
      expect(blockedHl, isEmpty);
      expect(blockedNote, isEmpty);
      expect(store.rawCollection('uid_alice', 'highlights'), isEmpty);
      expect(store.rawCollection('uid_alice', 'notes'), isEmpty);

      // 2. Documentos históricos preexistentes en Firestore (inequívocos + ambiguo)
      await store.write('uid_alice', 'highlights', 'hl_v_101001', {
        'versiculo_id': 101001,
        'color': '#FFEB3B',
        'fecha_creacion': now.toIso8601String(),
      });
      await store.write('uid_alice', 'highlights', 'hl_v_2019176', {
        'versiculo_id': 2019176,
        'color': '#9C27B0',
        'fecha_creacion': now.toIso8601String(),
      });
      await store.write('uid_alice', 'highlights', 'hl_v_2001001', {
        'versiculo_id': 2001001,
        'color': '#4CAF50',
        'fecha_creacion': now.toIso8601String(),
      });
      await store.write('uid_alice', 'notes', 'note_legacy_ambig', {
        'versiculo_id': 2001001,
        'contenido': 'Histórica ambigua existente',
        'fecha_creacion': now.toIso8601String(),
        'fecha_modificacion': now.toIso8601String(),
      });

      // Históricos inequívocos se recuperan correctamente
      final gen1 = await sync.getHighlightByCanonicalKey('RVR09:1:1:1');
      expect(gen1?.canonicalKey, equals('RVR09:1:1:1'));
      final psalm119 = await sync.getHighlights(libroId: 19, capitulo: 119);
      expect(psalm119.length, equals(1));
      expect(psalm119.first.canonicalKey, equals('RVR09:19:119:176'));

      // Ambiguo (2001001) jamás se asigna a Salmos 101:1 ni a Proverbios 1:1
      expect(await sync.getHighlightByCanonicalKey('RVR09:19:101:1'), isNull);
      expect(await sync.getHighlightByCanonicalKey('RVR09:20:1:1'), isNull);
      expect(await sync.getHighlights(libroId: 19, capitulo: 101), isEmpty);
      expect(await sync.getHighlights(libroId: 20, capitulo: 1), isEmpty);
      expect(await sync.getNotesByCanonicalKey('RVR09:19:101:1'), isEmpty);
      expect(await sync.getNotesByCanonicalKey('RVR09:20:1:1'), isEmpty);

      // Documento histórico ambiguo permanece intacto en el almacén
      final rawAmbig = store.rawCollection('uid_alice', 'highlights')['hl_v_2001001'];
      expect(rawAmbig, isNotNull);
      expect(rawAmbig!['canonical_key'], isNull);
      expect(rawAmbig['versiculo_id'], equals(2001001));

      // getNotes() sin filtro conserva la nota ambigua con canonicalKey == null
      final allNotes = await sync.getNotes();
      expect(allNotes.length, equals(1));
      expect(allNotes.first.canonicalKey, isNull);
      expect(allNotes.first.identity, isNull);
    });
  });

  group('FirestoreSyncService - Validación contra Firebase Emulator demo-verbum (localhost:8085)', () {
    test('Persiste y separa Salmos 101:1 y Proverbios 1:1 en Firestore Emulator demo-verbum si está activo', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        // Verificar disponibilidad del Emulator local demo-verbum (nunca producción)
        final httpClient = HttpClient()..connectionTimeout = const Duration(seconds: 2);
        bool emulatorReachable = false;
        try {
          final req = await httpClient.getUrl(Uri.parse('http://127.0.0.1:8085/'));
          final res = await req.close();
          await res.drain<void>();
          emulatorReachable = res.statusCode == 200;
        } catch (_) {
          emulatorReachable = false;
        }

        if (!emulatorReachable) {
          httpClient.close(force: true);
          return;
        }

        const testUid = 'uid_test_284c1d4a';
        const baseUrl =
            'http://127.0.0.1:8085/v1/projects/demo-verbum/databases/(default)/documents';

        Map<String, dynamic> toFirestoreFields(Map<String, dynamic> map) {
          final fields = <String, dynamic>{};
          map.forEach((k, v) {
            if (v == null) return;
            if (v is int) {
              fields[k] = {'integerValue': v.toString()};
            } else if (v is bool) {
              fields[k] = {'booleanValue': v};
            } else {
              fields[k] = {'stringValue': v.toString()};
            }
          });
          return {'fields': fields};
        }

        Map<String, dynamic> fromFirestoreDoc(Map<String, dynamic> doc) {
          final fields = (doc['fields'] as Map<String, dynamic>?) ?? const {};
          final out = <String, dynamic>{};
          fields.forEach((k, v) {
            final valMap = v as Map<String, dynamic>;
            if (valMap.containsKey('integerValue')) {
              out[k] = int.parse(valMap['integerValue'].toString());
            } else if (valMap.containsKey('booleanValue')) {
              out[k] = valMap['booleanValue'] as bool;
            } else if (valMap.containsKey('stringValue')) {
              out[k] = valMap['stringValue'] as String;
            }
          });
          return out;
        }

        final emulatorSync = FirestoreSyncService.forTesting(
          uidProvider: () => testUid,
          legacyResolver: resolver,
          docWriter: (uid, collection, docId, payload) async {
            final uri = Uri.parse('$baseUrl/users/$uid/$collection/$docId');
            final req = await httpClient.patchUrl(uri);
            req.headers.set('Authorization', 'Bearer owner');
            req.headers.contentType = ContentType.json;
            req.write(jsonEncode(toFirestoreFields(payload)));
            final res = await req.close();
            final body = await utf8.decoder.bind(res).join();
            if (res.statusCode < 200 || res.statusCode >= 300) {
              throw HttpException('Emulator write failed (${res.statusCode}): $body', uri: uri);
            }
          },
          collectionReader: (uid, collection) async {
            final uri = Uri.parse('$baseUrl/users/$uid/$collection');
            final req = await httpClient.getUrl(uri);
            req.headers.set('Authorization', 'Bearer owner');
            final res = await req.close();
            final body = await utf8.decoder.bind(res).join();
            if (res.statusCode == 404 || body.trim().isEmpty) return [];
            final decoded = jsonDecode(body) as Map<String, dynamic>;
            final docs = (decoded['documents'] as List<dynamic>?) ?? const [];
            return docs.map((d) => fromFirestoreDoc(d as Map<String, dynamic>)).toList();
          },
          queue: SyncQueueService.instance,
        );

        try {
          final idPsalm = await emulatorSync.addHighlight(
            UserHighlight.withIdentity(
              identity: psalm101Rvr,
              color: '#FFEB3B',
              fechaCreacion: now,
            ).toExtendedMap(),
          );
          final idProv = await emulatorSync.addHighlight(
            UserHighlight.withIdentity(
              identity: prov1Rvr,
              color: '#4CAF50',
              fechaCreacion: now,
            ).toExtendedMap(),
          );

          expect(idPsalm, equals('hl_RVR09_19_101_1'));
          expect(idProv, equals('hl_RVR09_20_1_1'));

          final emuPsalm = await emulatorSync.getHighlightByCanonicalKey('RVR09:19:101:1');
          final emuProv = await emulatorSync.getHighlightByCanonicalKey('RVR09:20:1:1');
          expect(emuPsalm?.color, equals('#FFEB3B'));
          expect(emuProv?.color, equals('#4CAF50'));
        } finally {
          // Limpiar documentos temporales en el emulador demo-verbum
          for (final docId in ['hl_RVR09_19_101_1', 'hl_RVR09_20_1_1']) {
            try {
              final delReq = await httpClient.deleteUrl(
                Uri.parse('$baseUrl/users/$testUid/highlights/$docId'),
              );
              delReq.headers.set('Authorization', 'Bearer owner');
              final delRes = await delReq.close();
              await delRes.drain<void>();
            } catch (_) {}
          }
          httpClient.close(force: true);
        }
      }, _RealHttpOverrides());
    });
  });
}
