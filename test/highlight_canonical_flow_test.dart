import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Tristate;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:verbum/core/database/database_helper.dart';
import 'package:verbum/core/providers/app_providers.dart';
import 'package:verbum/core/services/firestore_sync_service.dart';
import 'package:verbum/core/services/sync_queue_service.dart';
import 'package:verbum/core/utils/legacy_verse_id_resolver.dart';
import 'package:verbum/core/utils/verse_identity.dart';
import 'package:verbum/features/bible/data/bible_initial_data.dart';
import 'package:verbum/features/bible/data/bible_repository.dart';
import 'package:verbum/features/bible/presentation/chapter_reader_screen.dart';
import 'package:verbum/features/profile/data/profile_repository.dart';
import 'package:verbum/features/profile/models/user_annotation.dart';

class _RealHttpOverrides extends HttpOverrides {}

class _CanonicalFakeProfileRepo extends ProfileRepository {
  final Map<String, UserHighlight> byCanonicalKey = {};

  @override
  Future<List<UserHighlight>> getHighlightsForChapter(int libroId, int capitulo) async {
    final prefix = 'RVR09:$libroId:$capitulo:';
    return byCanonicalKey.entries
        .where((e) => e.key.startsWith(prefix))
        .map((e) => e.value)
        .toList();
  }

  @override
  Future<void> logReading({
    required int libroId,
    required int capitulo,
    int? versiculoInicio,
    int? versiculoFin,
  }) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  final now = DateTime.utc(2026, 12, 6, 22, 0, 0);

  group('Inicialización de LegacyVerseIdResolver via Riverpod', () {
    test('legacyVerseIdResolverProvider carga el corpus real RVR09 y protege ambiguos', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final resolver = await container.read(legacyVerseIdResolverProvider.future);
      final gen1 = resolver.resolve(
        const LegacyVerseRecord(
          versiculoId: 101001,
          editionCode: 'RVR09',
          schemaVersion: 1,
        ),
      );
      expect(gen1.status, equals(VerseResolutionStatus.unambiguous));
      expect(gen1.resolved?.canonicalKey, equals('RVR09:1:1:1'));

      final ambig = resolver.resolve(
        const LegacyVerseRecord(
          versiculoId: 2001001,
          editionCode: 'RVR09',
          schemaVersion: 1,
        ),
      );
      expect(ambig.status, equals(VerseResolutionStatus.ambiguous));
      expect(ambig.resolved, isNull);
    });
  });

  group('Flujo completo de subrayados (Salmos 101:1 vs Proverbios 1:1) en SQLite y Web', () {
    late Directory tempDir;
    late Database db;
    late LegacyVerseIdResolver resolver;
    late ProfileRepository profileRepo;
    late BibleRepository bibleRepo;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tempDir = await Directory.systemTemp.createTemp('verbum_hl_flow_');
      db = await DatabaseHelper.instance.openAtPath(p.join(tempDir.path, 'hl_flow.db'));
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

    test('Crear, cambiar color y eliminar Salmos 101:1 es independiente de Proverbios 1:1 en SQLite y Web', () async {
      final psalmVerse = (await bibleRepo.getVerses(19, 101)).firstWhere((v) => v.numero == 1);
      final provVerse = (await bibleRepo.getVerses(20, 1)).firstWhere((v) => v.numero == 1);

      expect(psalmVerse.id, equals(2001001));
      expect(provVerse.id, equals(2001001));
      expect(psalmVerse.canonicalKey, equals('RVR09:19:101:1'));
      expect(provVerse.canonicalKey, equals('RVR09:20:1:1'));

      // Sembrar registro histórico ambiguo (2001001 sin canonical_key) en SQLite
      await db.insert('subrayados', {
        'id': 99,
        'remote_id': 'hl_v_2001001',
        'perfil_id': 1,
        'versiculo_id': 2001001,
        'color': '#CE93D8',
        'fecha_creacion': now.toIso8601String(),
        'updated_at': now.toIso8601String(),
      });

      // 1. Crear ambos subrayados con BibleVerse.identity
      final hlPsalm = UserHighlight.withIdentity(
        identity: psalmVerse.identity,
        color: '#FFF176',
        fechaCreacion: now,
      );
      final hlProv = UserHighlight.withIdentity(
        identity: provVerse.identity,
        color: '#A5D6A7',
        fechaCreacion: now,
      );
      await profileRepo.saveHighlightSqlite(hlPsalm);
      await profileRepo.saveHighlightSqlite(hlProv);
      await profileRepo.saveHighlightWeb(hlPsalm, uid: 'uid_alice');
      await profileRepo.saveHighlightWeb(hlProv, uid: 'uid_alice');

      // 2. Cambiar color de Salmos 101:1 -> Proverbios 1:1 permanece intacto
      final hlPsalmBlue = UserHighlight.withIdentity(
        identity: psalmVerse.identity,
        color: '#90CAF9',
        fechaCreacion: now.add(const Duration(seconds: 5)),
      );
      await profileRepo.saveHighlightSqlite(hlPsalmBlue);
      await profileRepo.saveHighlightWeb(hlPsalmBlue, uid: 'uid_alice');

      expect(
        (await profileRepo.getHighlightByCanonicalKeySqlite('RVR09:19:101:1'))?.color,
        equals('#90CAF9'),
      );
      expect(
        (await profileRepo.getHighlightByCanonicalKeySqlite('RVR09:20:1:1'))?.color,
        equals('#A5D6A7'),
      );
      expect(
        (await profileRepo.getHighlightByCanonicalKeyWeb('RVR09:19:101:1', uid: 'uid_alice'))?.color,
        equals('#90CAF9'),
      );
      expect(
        (await profileRepo.getHighlightByCanonicalKeyWeb('RVR09:20:1:1', uid: 'uid_alice'))?.color,
        equals('#A5D6A7'),
      );

      // 3. Eliminar Salmos 101:1 independientemente -> Proverbios 1:1 y el registro ambiguo siguen intactos
      await profileRepo.removeHighlightSqlite(psalmVerse.identity);
      await profileRepo.removeHighlightWeb(psalmVerse.identity, uid: 'uid_alice');

      expect(await profileRepo.getHighlightByCanonicalKeySqlite('RVR09:19:101:1'), isNull);
      expect(
        (await profileRepo.getHighlightByCanonicalKeySqlite('RVR09:20:1:1'))?.color,
        equals('#A5D6A7'),
      );
      expect(
        await profileRepo.getHighlightByCanonicalKeyWeb('RVR09:19:101:1', uid: 'uid_alice'),
        isNull,
      );
      expect(
        (await profileRepo.getHighlightByCanonicalKeyWeb('RVR09:20:1:1', uid: 'uid_alice'))?.color,
        equals('#A5D6A7'),
      );

      // El registro histórico ambiguo (id 99) sigue intacto en SQLite
      final ambigRows = await db.query('subrayados', where: 'id = ?', whereArgs: [99]);
      expect(ambigRows.length, equals(1));
      expect(ambigRows.first['canonical_key'], isNull);
    });
  });

  group('Flujo de eliminación independiente en Firestore Emulator demo-verbum', () {
    test('Crear, cambiar color y eliminar Salmos 101:1 sin afectar Proverbios 1:1 en demo-verbum', () async {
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

        const testUid = 'uid_hl_flow_284c1d5a';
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
          await emuSync.addHighlight(
            UserHighlight.withIdentity(identity: psalmId, color: '#FFF176', fechaCreacion: now)
                .toExtendedMap(),
            identity: psalmId,
          );
          await emuSync.addHighlight(
            UserHighlight.withIdentity(identity: provId, color: '#A5D6A7', fechaCreacion: now)
                .toExtendedMap(),
            identity: provId,
          );

          // Cambiar color de Salmos 101:1
          await emuSync.addHighlight(
            UserHighlight.withIdentity(identity: psalmId, color: '#90CAF9', fechaCreacion: now)
                .toExtendedMap(),
            identity: psalmId,
          );
          expect((await emuSync.getHighlightByCanonicalKey('RVR09:19:101:1'))?.color, '#90CAF9');
          expect((await emuSync.getHighlightByCanonicalKey('RVR09:20:1:1'))?.color, '#A5D6A7');

          // Eliminar Salmos 101:1 -> Proverbios 1:1 intacto
          expect(await emuSync.deleteHighlight(psalmId), isTrue);
          expect(await emuSync.getHighlightByCanonicalKey('RVR09:19:101:1'), isNull);
          expect((await emuSync.getHighlightByCanonicalKey('RVR09:20:1:1'))?.color, '#A5D6A7');
        } finally {
          await emuSync.deleteHighlight(psalmId);
          await emuSync.deleteHighlight(provId);
          httpClient.close(force: true);
        }
      }, _RealHttpOverrides());
    });
  });

  group('Lector por capítulo - Separación visual por canonicalKey (Salmos 101:1 vs Proverbios 1:1)', () {
    testWidgets(
      'ChapterReaderScreen en Salmos 101 selecciona Amarillo (RVR09:19:101:1), expone Quitar subrayado y no confunde Proverbios 1:1',
      (WidgetTester tester) async {
        final semantics = tester.ensureSemantics();
        final psalmsBook = BibleInitialData.books.firstWhere((b) => b.id == 19);
        final psalmId = VerseIdentity(editionCode: 'RVR09', libroId: 19, capitulo: 101, versiculo: 1);
        final provId = VerseIdentity(editionCode: 'RVR09', libroId: 20, capitulo: 1, versiculo: 1);

        final fakeRepo = _CanonicalFakeProfileRepo()
          ..byCanonicalKey[psalmId.canonicalKey] = UserHighlight.withIdentity(
            identity: psalmId,
            color: '#FFF176',
            fechaCreacion: now,
          )
          ..byCanonicalKey[provId.canonicalKey] = UserHighlight.withIdentity(
            identity: provId,
            color: '#A5D6A7',
            fechaCreacion: now,
          );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              profileRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: MaterialApp(
              home: ChapterReaderScreen(book: psalmsBook, chapter: 101),
            ),
          ),
        );

        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // Abrir modal de Salmos 101:1
        final verseFinder = find.textContaining('MISERICORDIA', findRichText: true);
        expect(verseFinder, findsWidgets);
        await tester.tap(verseFinder.first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        // Amarillo debe estar seleccionado (Salmos 101:1), Verde NO (Proverbios 1:1)
        final yellowNode = tester.getSemantics(find.bySemanticsLabel('Subrayar en Amarillo'));
        final greenNode = tester.getSemantics(find.bySemanticsLabel('Subrayar en Verde'));
        expect(yellowNode.getSemanticsData().flagsCollection.isSelected, Tristate.isTrue);
        expect(greenNode.getSemanticsData().flagsCollection.isSelected, isNot(Tristate.isTrue));

        // Opción explícita de eliminación independiente visible
        expect(find.text('Quitar subrayado'), findsOneWidget);

        semantics.dispose();
      },
    );
  });
}
