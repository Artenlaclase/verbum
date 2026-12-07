import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:verbum/core/providers/app_providers.dart';
import 'package:verbum/core/providers/auth_providers.dart';
import 'package:verbum/core/services/firestore_sync_service.dart';
import 'package:verbum/core/services/sync_queue_service.dart';
import 'package:verbum/features/bible/data/bible_initial_data.dart';
import 'package:verbum/features/bible/data/bible_repository.dart';
import 'package:verbum/features/bible/presentation/chapter_reader_screen.dart';
import 'package:verbum/features/bible/presentation/widgets/passage_range_helper.dart';
import 'package:verbum/features/profile/data/profile_repository.dart';
import 'package:verbum/features/profile/models/user_annotation.dart';
import 'package:verbum/features/profile/presentation/saved_passages_screen.dart';

class _RealHttpOverrides extends HttpOverrides {}

class _MinimalFakeProfileRepo extends ProfileRepository {
  @override
  Future<List<UserHighlight>> getHighlightsForChapter(
    int libroId,
    int capitulo,
  ) async =>
      const [];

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

  group('VerseRangeSelection - Salmos 23:1-6 (corpus real RVR09)', () {
    test('Construye un único SavedPassage con texto completo, identidad canónica y edición para Salmos 23:1-6', () async {
      final bibleRepo = BibleRepository();
      final psalm23 = await bibleRepo.getVerses(19, 23);
      expect(psalm23.length, equals(6));

      // Selección directa (1 -> 6) e inversa (6 -> 1) producen exactamente el mismo rango
      final forward = VerseRangeSelection.build(
        availableVerses: psalm23,
        anchor: psalm23.first,
        target: psalm23.last,
      )!;
      final backward = VerseRangeSelection.build(
        availableVerses: psalm23,
        anchor: psalm23.last,
        target: psalm23.first,
      )!;

      expect(forward.count, equals(6));
      expect(backward.count, equals(6));
      expect(forward.displayReference, equals('Sal 23:1-6'));
      expect(backward.displayReference, equals('Sal 23:1-6'));

      final passage = forward.toSavedPassage(
        titulo: 'El Buen Pastor',
        etiqueta: 'Paz',
        color: '#2E7D32',
        notas: 'Salmo completo',
      );

      expect(passage.referenciaInicio, equals('Sal 23:1'));
      expect(passage.referenciaFin, equals('Sal 23:6'));
      expect(passage.referenciaCompleta, equals('Sal 23:1 - Sal 23:6'));
      expect(passage.canonicalStartKey, equals('RVR09:19:23:1'));
      expect(passage.canonicalEndKey, equals('RVR09:19:23:6'));
      expect(passage.editionCode, equals('RVR09'));
      expect(passage.schemaVersion, equals(2));
      expect(passage.capituloInicio, equals(23));
      expect(passage.versiculoInicio, equals(1));
      expect(passage.capituloFin, equals(23));
      expect(passage.versiculoFin, equals(6));
      expect(passage.textoSnapshot, contains('JEHOVÁ es mi pastor'));
      expect(passage.textoSnapshot, contains('delicados pastos'));
      expect(passage.textoSnapshot, contains('moraré por largos días'));
    });
  });

  group('ChapterReaderScreen - Selección interactiva de rango Salmos 23:1-6', () {
    testWidgets('Permite iniciar selección en 23:1, extender hasta 23:6, muestra indicador y permite cancelar', (tester) async {
      final psalmsBook = BibleInitialData.books.firstWhere((b) => b.id == 19);
      final fakeRepo = _MinimalFakeProfileRepo();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authStateProvider.overrideWith((ref) => const Stream.empty()),
            profileRepositoryProvider.overrideWithValue(fakeRepo),
          ],
          child: MaterialApp(
            home: ChapterReaderScreen(book: psalmsBook, chapter: 23),
          ),
        ),
      );

      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 1. Abrir menú contextual de Salmos 23:1
      final v1Finder = find.textContaining('JEHOVÁ es mi pastor', findRichText: true);
      expect(v1Finder, findsWidgets);
      await tester.tap(v1Finder.first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      // Conserva guardado individual y ofrece selección de rango
      expect(find.text('Guardar en mi perfil'), findsOneWidget);
      expect(find.text('Seleccionar pasaje (rango)'), findsOneWidget);

      // 2. Activar selección de rango
      await tester.tap(find.text('Seleccionar pasaje (rango)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(VerseSelectionBar), findsOneWidget);
      expect(find.text('Sal 23:1'), findsOneWidget);
      expect(find.textContaining('1 versículo'), findsOneWidget);

      // 3. Desplazar hasta el versículo 6 y tocarlo para extender el rango completo Sal 23:1-6
      final v6Finder = find.textContaining('moraré por largos días', findRichText: true);
      await tester.drag(find.byType(ListView), const Offset(0, -400));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(v6Finder, findsWidgets);
      await tester.tap(v6Finder.first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Sal 23:1-6'), findsOneWidget);
      expect(find.textContaining('6 versículos'), findsOneWidget);
      expect(find.text('Guardar pasaje'), findsOneWidget);

      // 4. Cancelar limpia la barra de selección
      await tester.tap(find.text('Cancelar'));
      await tester.pump();
      expect(find.byType(VerseSelectionBar), findsNothing);
    });
  });

  group('Persistencia de Salmos 23:1-6 en Emulator demo-verbum y apertura desde Relicario', () {
    test('Guarda Salmos 23:1-6 en demo-verbum y verifica texto completo e identidad canónica', () async {
      final bibleRepo = BibleRepository();
      final psalm23 = await bibleRepo.getVerses(19, 23);
      final selection = VerseRangeSelection.build(
        availableVerses: psalm23,
        anchor: psalm23.first,
        target: psalm23.last,
      )!;
      final passage = selection
          .toSavedPassage(
            titulo: 'Salmos 23 completo',
            etiqueta: 'Paz',
            color: '#2E7D32',
          )
          .copyWith(remoteId: 'emu_psg_sal23_1_6_test');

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

        SharedPreferences.setMockInitialValues({});
        const testUid = 'uid_sal23_range_284c1e3c';
        const baseUrl =
            'http://127.0.0.1:8085/v1/projects/demo-verbum/databases/(default)/documents';

        final emuSync = FirestoreSyncService.forTesting(
          uidProvider: () => testUid,
          docWriter: (uid, col, docId, payload) async {
            final fields = <String, dynamic>{};
            payload.forEach((k, v) {
              if (v == null) return;
              if (v is int) {
                fields[k] = {'integerValue': v.toString()};
              } else if (v is bool) {
                fields[k] = {'booleanValue': v};
              } else {
                fields[k] = {'stringValue': v.toString()};
              }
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
          collectionReader: (uid, col) async {
            final req = await httpClient.getUrl(Uri.parse('$baseUrl/users/$uid/$col'));
            req.headers.set('Authorization', 'Bearer owner');
            final res = await req.close();
            final body = await utf8.decoder.bind(res).join();
            if (res.statusCode == 404 || body.trim().isEmpty) return [];
            final decoded = jsonDecode(body) as Map<String, dynamic>;
            final docs = (decoded['documents'] as List<dynamic>?) ?? const [];
            return docs.map((d) {
              final fields =
                  ((d as Map<String, dynamic>)['fields'] as Map<String, dynamic>?) ?? {};
              final out = <String, dynamic>{};
              fields.forEach((k, v) {
                final m = v as Map<String, dynamic>;
                if (m.containsKey('integerValue')) {
                  out[k] = int.parse(m['integerValue'].toString());
                } else if (m.containsKey('booleanValue')) {
                  out[k] = m['booleanValue'] as bool;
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
          await emuSync.savePassage(passage);
          final found = await emuSync.getPassagesByCanonicalKey('RVR09:19:23:4');
          expect(found.length, equals(1));
          expect(found.first.canonicalStartKey, equals('RVR09:19:23:1'));
          expect(found.first.canonicalEndKey, equals('RVR09:19:23:6'));
          expect(found.first.textoSnapshot, contains('JEHOVÁ es mi pastor'));
          expect(found.first.textoSnapshot, contains('moraré por largos días'));
        } finally {
          try {
            final delReq = await httpClient.deleteUrl(
              Uri.parse('$baseUrl/users/$testUid/passages/emu_psg_sal23_1_6_test'),
            );
            delReq.headers.set('Authorization', 'Bearer owner');
            final delRes = await delReq.close();
            await delRes.drain<void>();
          } catch (_) {}
          await emuSync.clearTombstones();
          httpClient.close(force: true);
        }
      }, _RealHttpOverrides());
    });

    testWidgets('Abre Salmos 23:1-6 desde Relicario directamente en ChapterReaderScreen', (tester) async {
      final bibleRepo = BibleRepository();
      final psalm23 = await tester.runAsync(() => bibleRepo.getVerses(19, 23));
      final selection = VerseRangeSelection.build(
        availableVerses: psalm23!,
        anchor: psalm23.first,
        target: psalm23.last,
      )!;
      final passage = selection.toSavedPassage(
        titulo: 'Salmos 23 completo',
        etiqueta: 'Paz',
        color: '#2E7D32',
      );

      final fakeRepo = _MinimalFakeProfileRepo();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authStateProvider.overrideWith((ref) => const Stream.empty()),
            profileRepositoryProvider.overrideWithValue(fakeRepo),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (ctx) => Scaffold(
                body: TextButton(
                  onPressed: () =>
                      SavedPassagesScreen.openPassageInBible(ctx, passage),
                  child: const Text('Abrir Salmos 23:1-6'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Abrir Salmos 23:1-6'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.byType(ChapterReaderScreen), findsOneWidget);
      expect(find.textContaining('Salmos 23'), findsWidgets);
    });
  });
}
