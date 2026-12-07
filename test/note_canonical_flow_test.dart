import 'dart:convert';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:verbum/core/database/database_helper.dart';
import 'package:verbum/core/providers/app_providers.dart';
import 'package:verbum/core/providers/auth_providers.dart';
import 'package:verbum/core/services/firestore_sync_service.dart';
import 'package:verbum/core/services/sync_queue_service.dart';
import 'package:verbum/core/utils/legacy_verse_id_resolver.dart';
import 'package:verbum/core/utils/verse_identity.dart';
import 'package:verbum/features/bible/data/bible_repository.dart';
import 'package:verbum/features/profile/data/profile_repository.dart';
import 'package:verbum/features/profile/models/user_annotation.dart';

class _RealHttpOverrides extends HttpOverrides {}

class _FakeNotesProfileRepo extends ProfileRepository {
  final Map<String, List<UserNote>> byCanonicalKey = {};

  @override
  Future<List<UserNote>> getNotesForVerse(VerseIdentity identity) async {
    return List.unmodifiable(byCanonicalKey[identity.canonicalKey] ?? const []);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  final now = DateTime.utc(2026, 12, 6, 22, 15, 0);

  group('Flujo completo de notas personales (Salmos 101:1 vs Proverbios 1:1) en SQLite y Web', () {
    late Directory tempDir;
    late Database db;
    late LegacyVerseIdResolver resolver;
    late ProfileRepository profileRepo;
    late BibleRepository bibleRepo;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tempDir = await Directory.systemTemp.createTemp('verbum_note_flow_');
      db = await DatabaseHelper.instance.openAtPath(p.join(tempDir.path, 'note_flow.db'));
      final corpus = BibleCorpusIndex.fromDirectory(
        Directory('assets/bible/books'),
        editionCode: VerseIdentity.defaultEditionCode,
      );
      resolver = LegacyVerseIdResolver(corpus: corpus);
      profileRepo = ProfileRepository(
        databaseOverride: db,
        legacyResolver: resolver,
        isAuthenticatedOverride: true,
        uidOverride: 'uid_alice',
      );
      bibleRepo = BibleRepository();
    });

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('Creación múltiple, edición con remote_id estable, eliminación independiente y preservación de ambiguas', () async {
      final psalmVerse = (await bibleRepo.getVerses(19, 101)).firstWhere((v) => v.numero == 1);
      final provVerse = (await bibleRepo.getVerses(20, 1)).firstWhere((v) => v.numero == 1);

      // Sembrar nota histórica ambigua (2001001 sin canonical_key) en SQLite y Web
      await db.insert('notas', {
        'id': 88,
        'remote_id': 'note_legacy_ambig',
        'perfil_id': 1,
        'versiculo_id': 2001001,
        'contenido': 'Nota histórica ambigua intacta',
        'fecha_creacion': now.toIso8601String(),
        'fecha_modificacion': now.toIso8601String(),
      });
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        ProfileRepository.notesPrefsKeyForUid('uid_alice'),
        [
          jsonEncode({
            'uid': 'uid_alice',
            'remote_id': 'note_legacy_ambig',
            'perfil_id': 1,
            'versiculo_id': 2001001,
            'contenido': 'Nota histórica ambigua intacta',
            'fecha_creacion': now.toIso8601String(),
            'fecha_modificacion': now.toIso8601String(),
          }),
        ],
      );

      // 1. Crear 2 notas diferentes en Salmos 101:1 y 1 nota en Proverbios 1:1
      final notePsalm1 = UserNote.withIdentity(
        remoteId: 'note_psalm_1',
        identity: psalmVerse.identity,
        contenido: 'Primera nota Salmos 101:1',
        fechaCreacion: now,
        fechaModificacion: now,
      );
      final notePsalm2 = UserNote.withIdentity(
        remoteId: 'note_psalm_2',
        identity: psalmVerse.identity,
        contenido: 'Segunda nota Salmos 101:1',
        fechaCreacion: now.add(const Duration(minutes: 1)),
        fechaModificacion: now.add(const Duration(minutes: 1)),
      );
      final noteProv1 = UserNote.withIdentity(
        remoteId: 'note_prov_1',
        identity: provVerse.identity,
        contenido: 'Nota Proverbios 1:1',
        fechaCreacion: now,
        fechaModificacion: now,
      );

      for (final n in [notePsalm1, notePsalm2, noteProv1]) {
        await profileRepo.saveNoteSqlite(n, remoteId: n.remoteId);
        await profileRepo.saveNoteWeb(n, uid: 'uid_alice', remoteId: n.remoteId);
      }

      // 2. Editar note_psalm_1 conservando remote_id y canonicalKey sin duplicar
      await profileRepo.updateNoteSqlite(
        remoteId: 'note_psalm_1',
        contenido: 'Primera nota Salmos 101:1 (editada)',
      );
      await profileRepo.updateNoteWeb(
        remoteId: 'note_psalm_1',
        contenido: 'Primera nota Salmos 101:1 (editada)',
        uid: 'uid_alice',
      );

      final sqlitePsalmAfterEdit =
          await profileRepo.getNotesByCanonicalKeySqlite('RVR09:19:101:1');
      final webPsalmAfterEdit = await profileRepo.getNotesByCanonicalKeyWeb(
        'RVR09:19:101:1',
        uid: 'uid_alice',
      );
      expect(sqlitePsalmAfterEdit.length, equals(2));
      expect(webPsalmAfterEdit.length, equals(2));
      expect(
        sqlitePsalmAfterEdit.firstWhere((n) => n.remoteId == 'note_psalm_1').contenido,
        equals('Primera nota Salmos 101:1 (editada)'),
      );
      expect(
        webPsalmAfterEdit.firstWhere((n) => n.remoteId == 'note_psalm_1').contenido,
        equals('Primera nota Salmos 101:1 (editada)'),
      );

      // 3. Eliminar note_psalm_2 independientemente -> note_psalm_1, note_prov_1 y la ambigua intactas
      await profileRepo.deleteNoteSqlite(remoteId: 'note_psalm_2');
      await profileRepo.deleteNoteWeb(remoteId: 'note_psalm_2', uid: 'uid_alice');

      final sqlitePsalmAfterDelete =
          await profileRepo.getNotesByCanonicalKeySqlite('RVR09:19:101:1');
      final sqliteProvAfterDelete =
          await profileRepo.getNotesByCanonicalKeySqlite('RVR09:20:1:1');
      final webPsalmAfterDelete = await profileRepo.getNotesByCanonicalKeyWeb(
        'RVR09:19:101:1',
        uid: 'uid_alice',
      );
      final webProvAfterDelete = await profileRepo.getNotesByCanonicalKeyWeb(
        'RVR09:20:1:1',
        uid: 'uid_alice',
      );

      expect(sqlitePsalmAfterDelete.length, equals(1));
      expect(sqlitePsalmAfterDelete.first.remoteId, equals('note_psalm_1'));
      expect(sqliteProvAfterDelete.length, equals(1));
      expect(sqliteProvAfterDelete.first.remoteId, equals('note_prov_1'));

      expect(webPsalmAfterDelete.length, equals(1));
      expect(webPsalmAfterDelete.first.remoteId, equals('note_psalm_1'));
      expect(webProvAfterDelete.length, equals(1));
      expect(webProvAfterDelete.first.remoteId, equals('note_prov_1'));

      // Nota histórica ambigua permanece intacta en SQLite y Web
      final ambigSqlite = await db.query('notas', where: 'id = ?', whereArgs: [88]);
      expect(ambigSqlite.length, equals(1));
      expect(ambigSqlite.first['canonical_key'], isNull);
      expect(ambigSqlite.first['contenido'], equals('Nota histórica ambigua intacta'));

      final allWebNotes = await profileRepo.getAllNotesWeb(uid: 'uid_alice');
      final ambigWeb = allWebNotes.firstWhere((n) => n.remoteId == 'note_legacy_ambig');
      expect(ambigWeb.canonicalKey, isNull);
      expect(ambigWeb.identity, isNull);
    });
  });

  group('Flujo completo de notas en Firestore Emulator demo-verbum', () {
    test('Crea múltiples notas, edita con remote_id estable y elimina independientemente en demo-verbum', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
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

        const testUid = 'uid_note_flow_284c1d5b';
        const baseUrl =
            'http://127.0.0.1:8085/v1/projects/demo-verbum/databases/(default)/documents';
        final psalmId = VerseIdentity(editionCode: 'RVR09', libroId: 19, capitulo: 101, versiculo: 1);
        final provId = VerseIdentity(editionCode: 'RVR09', libroId: 20, capitulo: 1, versiculo: 1);

        final emuSync = FirestoreSyncService.forTesting(
          uidProvider: () => testUid,
          docWriter: (uid, col, docId, payload) async {
            final fields = <String, dynamic>{};
            payload.forEach((k, v) {
              if (v == null) return;
              fields[k] = v is int
                  ? {'integerValue': v.toString()}
                  : {'stringValue': v.toString()};
            });
            final req = await httpClient.patchUrl(
              Uri.parse('$baseUrl/users/$uid/$col/$docId'),
            );
            req.headers.set('Authorization', 'Bearer owner');
            req.headers.contentType = ContentType.json;
            req.write(jsonEncode({'fields': fields}));
            final res = await req.close();
            await res.drain<void>();
          },
          docDeleter: (uid, col, docId) async {
            final req = await httpClient.deleteUrl(
              Uri.parse('$baseUrl/users/$uid/$col/$docId'),
            );
            req.headers.set('Authorization', 'Bearer owner');
            final res = await req.close();
            await res.drain<void>();
          },
          collectionReader: (uid, col) async {
            final req = await httpClient.getUrl(Uri.parse('$baseUrl/users/$uid/$col'));
            req.headers.set('Authorization', 'Bearer owner');
            final res = await req.close();
            final body = await utf8.decoder.bind(res).join();
            if (res.statusCode == 404 || body.trim().isEmpty) return [];
            final decoded = jsonDecode(body) as Map<String, dynamic>;
            final docs = (decoded['documents'] as List<dynamic>?) ?? const [];
            return docs.map((d) {
              final fields = ((d as Map<String, dynamic>)['fields'] as Map<String, dynamic>?) ?? {};
              final out = <String, dynamic>{};
              fields.forEach((k, v) {
                final m = v as Map<String, dynamic>;
                if (m.containsKey('integerValue')) {
                  out[k] = int.parse(m['integerValue'].toString());
                } else if (m.containsKey('stringValue')) {
                  out[k] = m['stringValue'] as String;
                }
              });
              return out;
            }).toList();
          },
          queue: SyncQueueService.instance,
        );

        try {
          final id1 = await emuSync.addNote(
            UserNote.withIdentity(
              remoteId: 'emu_note_psalm_1',
              identity: psalmId,
              contenido: 'Nota 1 Salmos 101:1',
              fechaCreacion: now,
              fechaModificacion: now,
            ).toExtendedMap(),
            identity: psalmId,
          );
          final id2 = await emuSync.addNote(
            UserNote.withIdentity(
              remoteId: 'emu_note_psalm_2',
              identity: psalmId,
              contenido: 'Nota 2 Salmos 101:1',
              fechaCreacion: now.add(const Duration(seconds: 5)),
              fechaModificacion: now.add(const Duration(seconds: 5)),
            ).toExtendedMap(),
            identity: psalmId,
          );
          final idProv = await emuSync.addNote(
            UserNote.withIdentity(
              remoteId: 'emu_note_prov_1',
              identity: provId,
              contenido: 'Nota Proverbios 1:1',
              fechaCreacion: now,
              fechaModificacion: now,
            ).toExtendedMap(),
            identity: provId,
          );

          expect(id1, equals('emu_note_psalm_1'));
          expect(id2, equals('emu_note_psalm_2'));
          expect(idProv, equals('emu_note_prov_1'));

          // Editar emu_note_psalm_1 preservando remote_id e identidad
          expect(
            await emuSync.updateNote(
              remoteId: id1,
              identity: psalmId,
              contenido: 'Nota 1 Salmos 101:1 editada',
              fechaCreacion: now,
            ),
            isTrue,
          );

          // Eliminar emu_note_psalm_2 sin afectar emu_note_psalm_1 ni emu_note_prov_1
          expect(await emuSync.deleteNote(remoteId: id2, identity: psalmId), isTrue);

          final emuPsalm = await emuSync.getNotesByCanonicalKey('RVR09:19:101:1');
          final emuProv = await emuSync.getNotesByCanonicalKey('RVR09:20:1:1');
          expect(emuPsalm.length, equals(1));
          expect(emuPsalm.first.remoteId, equals('emu_note_psalm_1'));
          expect(emuPsalm.first.contenido, equals('Nota 1 Salmos 101:1 editada'));
          expect(emuProv.length, equals(1));
          expect(emuProv.first.remoteId, equals('emu_note_prov_1'));
        } finally {
          await emuSync.deleteNote(remoteId: 'emu_note_psalm_1', identity: psalmId);
          await emuSync.deleteNote(remoteId: 'emu_note_psalm_2', identity: psalmId);
          await emuSync.deleteNote(remoteId: 'emu_note_prov_1', identity: provId);
          httpClient.close(force: true);
        }
      }, _RealHttpOverrides());
    });
  });

  group('notesForVerseProvider - Separación por VerseIdentity', () {
    test('Consulta notas independientemente por VerseIdentity (Salmos 101:1 vs Proverbios 1:1)', () async {
      final psalmId = VerseIdentity(editionCode: 'RVR09', libroId: 19, capitulo: 101, versiculo: 1);
      final provId = VerseIdentity(editionCode: 'RVR09', libroId: 20, capitulo: 1, versiculo: 1);

      final fakeRepo = _FakeNotesProfileRepo()
        ..byCanonicalKey[psalmId.canonicalKey] = [
          UserNote.withIdentity(
            remoteId: 'n_p1',
            identity: psalmId,
            contenido: 'Nota Salmos 101:1',
            fechaCreacion: now,
            fechaModificacion: now,
          ),
        ]
        ..byCanonicalKey[provId.canonicalKey] = [
          UserNote.withIdentity(
            remoteId: 'n_pr1',
            identity: provId,
            contenido: 'Nota Proverbios 1:1',
            fechaCreacion: now,
            fechaModificacion: now,
          ),
        ];

      final container = ProviderContainer(
        overrides: [
          authStateProvider.overrideWith((ref) => const Stream.empty()),
          profileRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );
      addTearDown(container.dispose);

      final psalmNotes = await container.read(notesForVerseProvider(psalmId).future);
      final provNotes = await container.read(notesForVerseProvider(provId).future);

      expect(psalmNotes.length, equals(1));
      expect(psalmNotes.first.contenido, equals('Nota Salmos 101:1'));
      expect(provNotes.length, equals(1));
      expect(provNotes.first.contenido, equals('Nota Proverbios 1:1'));
    });
  });

  group('Consolidación 2.8.4C.2 - Salmos 101:7 vs Proverbios 1:7 (colisión legada 2001007)', () {
    test('CRUD múltiple, reapertura SQLite, aislamiento por UID en Web y preservación de ambigua 2001007', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('verbum_notes_101_7_');
      final dbPath = p.join(tempDir.path, 'notes_101_7.db');
      final db = await DatabaseHelper.instance.openAtPath(dbPath);
      final corpus = BibleCorpusIndex.fromDirectory(
        Directory('assets/bible/books'),
        editionCode: VerseIdentity.defaultEditionCode,
      );
      final resolver = LegacyVerseIdResolver(corpus: corpus);

      final psalm101v7 = VerseIdentity(editionCode: 'RVR09', libroId: 19, capitulo: 101, versiculo: 7);
      final prov1v7 = VerseIdentity(editionCode: 'RVR09', libroId: 20, capitulo: 1, versiculo: 7);

      try {
        final repoA = ProfileRepository(
          databaseOverride: db,
          legacyResolver: resolver,
          isAuthenticatedOverride: true,
          uidOverride: 'uid_a_101_7',
        );
        final repoB = ProfileRepository(
          legacyResolver: resolver,
          isAuthenticatedOverride: true,
          uidOverride: 'uid_b_101_7',
        );

        // Sembrar nota histórica ambigua en 2001007 (Sal 101:7 vs Pr 1:7)
        await db.insert('notas', {
          'id': 907,
          'remote_id': 'note_ambig_2001007',
          'perfil_id': 1,
          'versiculo_id': 2001007,
          'contenido': 'Nota histórica ambigua 2001007',
          'fecha_creacion': now.toIso8601String(),
          'fecha_modificacion': now.toIso8601String(),
        });

        // Crear 2 notas en Salmos 101:7 y 1 nota en Proverbios 1:7 para uid_a
        final nSal1 = UserNote.withIdentity(
          remoteId: 'note_sal101_7_a',
          identity: psalm101v7,
          contenido: 'Los que realizan fraudes no entran.',
          fechaCreacion: now,
          fechaModificacion: now,
        );
        final nSal2 = UserNote.withIdentity(
          remoteId: 'note_sal101_7_b',
          identity: psalm101v7,
          contenido: 'Segunda reflexión en Salmos 101:7',
          fechaCreacion: now.add(const Duration(minutes: 1)),
          fechaModificacion: now.add(const Duration(minutes: 1)),
        );
        final nProv1 = UserNote.withIdentity(
          remoteId: 'note_pr1_7_a',
          identity: prov1v7,
          contenido: 'Los insensatos desprecian la sabiduría y la enseñanza',
          fechaCreacion: now,
          fechaModificacion: now,
        );
        final nBob = UserNote.withIdentity(
          remoteId: 'note_bob_sal101_7',
          identity: psalm101v7,
          contenido: 'Nota privada de uid_b en Salmos 101:7',
          fechaCreacion: now,
          fechaModificacion: now,
        );

        for (final n in [nSal1, nSal2, nProv1]) {
          await repoA.saveNoteSqlite(n, remoteId: n.remoteId);
          await repoA.saveNoteWeb(n, uid: 'uid_a_101_7', remoteId: n.remoteId);
        }
        await repoB.saveNoteWeb(nBob, uid: 'uid_b_101_7', remoteId: nBob.remoteId);

        // Editar nSal1 conservando remoteId estable sin duplicar
        await repoA.updateNoteSqlite(
          remoteId: 'note_sal101_7_a',
          contenido: 'Los que realizan fraudes no entran (revisada).',
        );
        await repoA.updateNoteWeb(
          remoteId: 'note_sal101_7_a',
          contenido: 'Los que realizan fraudes no entran (revisada).',
          uid: 'uid_a_101_7',
        );

        // Eliminar nSal2 independientemente
        await repoA.deleteNoteSqlite(remoteId: 'note_sal101_7_b');
        await repoA.deleteNoteWeb(remoteId: 'note_sal101_7_b', uid: 'uid_a_101_7');

        // Aislamiento por UID en Web
        final webASal = await repoA.getNotesByCanonicalKeyWeb('RVR09:19:101:7', uid: 'uid_a_101_7');
        final webAProv = await repoA.getNotesByCanonicalKeyWeb('RVR09:20:1:7', uid: 'uid_a_101_7');
        final webBSal = await repoB.getNotesByCanonicalKeyWeb('RVR09:19:101:7', uid: 'uid_b_101_7');

        expect(webASal.length, equals(1));
        expect(webASal.first.remoteId, equals('note_sal101_7_a'));
        expect(webASal.first.contenido, equals('Los que realizan fraudes no entran (revisada).'));
        expect(webAProv.length, equals(1));
        expect(webAProv.first.remoteId, equals('note_pr1_7_a'));
        expect(webBSal.length, equals(1));
        expect(webBSal.first.remoteId, equals('note_bob_sal101_7'));

        await db.close();

        // Reapertura real de SQLite -> persistencia intacta y ambigua 2001007 sin autoasignación
        final reopenedDb = await DatabaseHelper.instance.openAtPath(dbPath);
        final reopenedRepo = ProfileRepository(
          databaseOverride: reopenedDb,
          legacyResolver: resolver,
          isAuthenticatedOverride: true,
          uidOverride: 'uid_a_101_7',
        );

        final sqliteSal = await reopenedRepo.getNotesByCanonicalKeySqlite('RVR09:19:101:7');
        final sqliteProv = await reopenedRepo.getNotesByCanonicalKeySqlite('RVR09:20:1:7');
        expect(sqliteSal.length, equals(1));
        expect(sqliteSal.first.remoteId, equals('note_sal101_7_a'));
        expect(sqliteSal.first.contenido, equals('Los que realizan fraudes no entran (revisada).'));
        expect(sqliteProv.length, equals(1));
        expect(sqliteProv.first.remoteId, equals('note_pr1_7_a'));

        final ambigRow = await reopenedDb.query('notas', where: 'id = ?', whereArgs: [907]);
        expect(ambigRow.length, equals(1));
        expect(ambigRow.first['canonical_key'], isNull);
        expect(ambigRow.first['versiculo_id'], equals(2001007));

        await reopenedDb.close();
      } finally {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });

    test('Emulator demo-verbum: múltiples notas, independencia Salmos 101:7 vs Proverbios 1:7 y aislamiento por UID', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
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

        const uidA = 'uid_notes_a_284c2';
        const uidB = 'uid_notes_b_284c2';
        const baseUrl =
            'http://127.0.0.1:8085/v1/projects/demo-verbum/databases/(default)/documents';
        final psalm101v7 = VerseIdentity(editionCode: 'RVR09', libroId: 19, capitulo: 101, versiculo: 7);
        final prov1v7 = VerseIdentity(editionCode: 'RVR09', libroId: 20, capitulo: 1, versiculo: 7);

        FirestoreSyncService makeSync(String activeUid) {
          return FirestoreSyncService.forTesting(
            uidProvider: () => activeUid,
            docWriter: (uid, col, docId, payload) async {
              final fields = <String, dynamic>{};
              payload.forEach((k, v) {
                if (v == null) return;
                fields[k] = v is int
                    ? {'integerValue': v.toString()}
                    : {'stringValue': v.toString()};
              });
              final req = await httpClient.patchUrl(
                Uri.parse('$baseUrl/users/$uid/$col/$docId'),
              );
              req.headers.set('Authorization', 'Bearer owner');
              req.headers.contentType = ContentType.json;
              req.write(jsonEncode({'fields': fields}));
              final res = await req.close();
              await res.drain<void>();
            },
            docDeleter: (uid, col, docId) async {
              final req = await httpClient.deleteUrl(
                Uri.parse('$baseUrl/users/$uid/$col/$docId'),
              );
              req.headers.set('Authorization', 'Bearer owner');
              final res = await req.close();
              await res.drain<void>();
            },
            collectionReader: (uid, col) async {
              final req = await httpClient.getUrl(Uri.parse('$baseUrl/users/$uid/$col'));
              req.headers.set('Authorization', 'Bearer owner');
              final res = await req.close();
              final body = await utf8.decoder.bind(res).join();
              if (res.statusCode == 404 || body.trim().isEmpty) return [];
              final decoded = jsonDecode(body) as Map<String, dynamic>;
              final docs = (decoded['documents'] as List<dynamic>?) ?? const [];
              return docs.map((d) {
                final fields = ((d as Map<String, dynamic>)['fields'] as Map<String, dynamic>?) ?? {};
                final out = <String, dynamic>{};
                fields.forEach((k, v) {
                  final m = v as Map<String, dynamic>;
                  if (m.containsKey('integerValue')) {
                    out[k] = int.parse(m['integerValue'].toString());
                  } else if (m.containsKey('stringValue')) {
                    out[k] = m['stringValue'] as String;
                  }
                });
                return out;
              }).toList();
            },
            queue: SyncQueueService.instance,
          );
        }

        final syncA = makeSync(uidA);
        final syncB = makeSync(uidB);

        try {
          await syncA.addNote(
            UserNote.withIdentity(
              remoteId: 'emu_sal101_7_n1',
              identity: psalm101v7,
              contenido: 'Nota 1 Salmos 101:7',
              fechaCreacion: now,
              fechaModificacion: now,
            ).toExtendedMap(),
            identity: psalm101v7,
          );
          await syncA.addNote(
            UserNote.withIdentity(
              remoteId: 'emu_sal101_7_n2',
              identity: psalm101v7,
              contenido: 'Nota 2 Salmos 101:7',
              fechaCreacion: now.add(const Duration(seconds: 5)),
              fechaModificacion: now.add(const Duration(seconds: 5)),
            ).toExtendedMap(),
            identity: psalm101v7,
          );
          await syncA.addNote(
            UserNote.withIdentity(
              remoteId: 'emu_pr1_7_n1',
              identity: prov1v7,
              contenido: 'Nota Proverbios 1:7',
              fechaCreacion: now,
              fechaModificacion: now,
            ).toExtendedMap(),
            identity: prov1v7,
          );
          await syncB.addNote(
            UserNote.withIdentity(
              remoteId: 'emu_bob_sal101_7',
              identity: psalm101v7,
              contenido: 'Nota aislada de uidB',
              fechaCreacion: now,
              fechaModificacion: now,
            ).toExtendedMap(),
            identity: psalm101v7,
          );

          // Editar n1 y eliminar n2 en uidA
          expect(
            await syncA.updateNote(
              remoteId: 'emu_sal101_7_n1',
              identity: psalm101v7,
              contenido: 'Nota 1 Salmos 101:7 actualizada',
              fechaCreacion: now,
            ),
            isTrue,
          );
          expect(await syncA.deleteNote(remoteId: 'emu_sal101_7_n2', identity: psalm101v7), isTrue);

          final aSal = await syncA.getNotesByCanonicalKey('RVR09:19:101:7');
          final aProv = await syncA.getNotesByCanonicalKey('RVR09:20:1:7');
          final bSal = await syncB.getNotesByCanonicalKey('RVR09:19:101:7');

          expect(aSal.length, equals(1));
          expect(aSal.first.remoteId, equals('emu_sal101_7_n1'));
          expect(aSal.first.contenido, equals('Nota 1 Salmos 101:7 actualizada'));
          expect(aProv.length, equals(1));
          expect(aProv.first.remoteId, equals('emu_pr1_7_n1'));
          expect(bSal.length, equals(1));
          expect(bSal.first.remoteId, equals('emu_bob_sal101_7'));
        } finally {
          await syncA.deleteNote(remoteId: 'emu_sal101_7_n1', identity: psalm101v7);
          await syncA.deleteNote(remoteId: 'emu_sal101_7_n2', identity: psalm101v7);
          await syncA.deleteNote(remoteId: 'emu_pr1_7_n1', identity: prov1v7);
          await syncB.deleteNote(remoteId: 'emu_bob_sal101_7', identity: psalm101v7);
          httpClient.close(force: true);
        }
      }, _RealHttpOverrides());
    });
  });
}
