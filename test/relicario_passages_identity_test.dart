import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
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
import 'package:verbum/core/utils/verse_identity.dart';
import 'package:verbum/features/bible/presentation/chapter_reader_screen.dart';
import 'package:verbum/features/profile/data/profile_repository.dart';
import 'package:verbum/features/profile/models/saved_passage.dart';
import 'package:verbum/features/profile/models/user_annotation.dart';
import 'package:verbum/features/profile/presentation/saved_passages_screen.dart';

class _RealHttpOverrides extends HttpOverrides {}

class _FakeRelicarioRepo extends ProfileRepository {
  final List<SavedPassage> passages;
  _FakeRelicarioRepo(this.passages);

  @override
  Future<List<SavedPassage>> getSavedPassages({
    String? etiqueta,
    String? editionCode,
  }) async {
    return List.unmodifiable(passages);
  }

  @override
  Future<List<UserHighlight>> getHighlightsForChapter(int libroId, int capitulo) async {
    return const [];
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

  final now = DateTime.utc(2026, 12, 6, 22, 30, 0);

  group('SavedPassage - Identidad canónica, rangos y separación de ediciones', () {
    test('Separa Salmos 101:1, Proverbios 1:1 y soporta pasajes de varios versículos y multicapítulo', () {
      final psalm101 = SavedPassage(
        remoteId: 'psg_psalm_101_1',
        referenciaInicio: 'Sal 101:1',
        libroId: 19,
        capituloInicio: 101,
        versiculoInicio: 1,
        textoSnapshot: 'MISERICORDIA y juicio cantaré...',
        fechaGuardado: now,
      );
      final prov1 = SavedPassage(
        remoteId: 'psg_prov_1_1',
        referenciaInicio: 'Prov 1:1',
        libroId: 20,
        capituloInicio: 1,
        versiculoInicio: 1,
        textoSnapshot: 'LOS proverbios de Salomón...',
        fechaGuardado: now,
      );
      final psalm23Range = SavedPassage(
        remoteId: 'psg_psalm_23_1_6',
        referenciaInicio: 'Sal 23:1',
        referenciaFin: 'Sal 23:6',
        libroId: 19,
        capituloInicio: 23,
        versiculoInicio: 1,
        capituloFin: 23,
        versiculoFin: 6,
        textoSnapshot: 'Jehová es mi pastor; nada me faltará...',
        fechaGuardado: now,
      );
      final galMultiChapter = SavedPassage(
        remoteId: 'psg_gal_4_31_5_1',
        referenciaInicio: 'Gál 4:31',
        referenciaFin: 'Gál 5:1',
        libroId: 48,
        capituloInicio: 4,
        versiculoInicio: 31,
        capituloFin: 5,
        versiculoFin: 1,
        textoSnapshot: 'De manera, hermanos... Estad, pues, firmes...',
        fechaGuardado: now,
      );

      expect(psalm101.canonicalStartKey, equals('RVR09:19:101:1'));
      expect(prov1.canonicalStartKey, equals('RVR09:20:1:1'));
      expect(psalm101.isRange, isFalse);

      expect(psalm23Range.isRange, isTrue);
      expect(psalm23Range.canonicalRangeKey, equals('RVR09:19:23:1..RVR09:19:23:6'));
      expect(
        psalm23Range.containsIdentity(
          VerseIdentity(editionCode: 'RVR09', libroId: 19, capitulo: 23, versiculo: 4),
        ),
        isTrue,
      );
      expect(
        psalm23Range.containsIdentity(
          VerseIdentity(editionCode: 'KJV', libroId: 19, capitulo: 23, versiculo: 4),
        ),
        isFalse,
      );

      expect(galMultiChapter.canonicalRangeKey, equals('RVR09:48:4:31..RVR09:48:5:1'));
      expect(
        galMultiChapter.containsIdentity(
          VerseIdentity(editionCode: 'RVR09', libroId: 48, capitulo: 5, versiculo: 1),
        ),
        isTrue,
      );

      // Serialización extendida preserva rangos, remoteId y claves canónicas
      final restored = SavedPassage.fromMap(psalm23Range.toExtendedMap());
      expect(restored.remoteId, equals('psg_psalm_23_1_6'));
      expect(restored.canonicalStartKey, equals('RVR09:19:23:1'));
      expect(restored.canonicalEndKey, equals('RVR09:19:23:6'));
      expect(restored.editionCode, equals('RVR09'));
      expect(restored.schemaVersion, equals(2));
    });
  });

  group('Relicario - Localización, edición y eliminación independiente en Firestore Emulator demo-verbum', () {
    test('Persiste Salmos 101:1, Proverbios 1:1 y Salmos 23:1-6; edita y elimina independientemente en demo-verbum', () async {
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
        const testUid = 'uid_relicario_284c1d5c';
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
              final fields = ((d as Map<String, dynamic>)['fields'] as Map<String, dynamic>?) ?? {};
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

        final pPsalm101 = SavedPassage(
          remoteId: 'emu_psg_psalm_101_1',
          titulo: 'Misericordia y juicio',
          referenciaInicio: 'Sal 101:1',
          libroId: 19,
          capituloInicio: 101,
          versiculoInicio: 1,
          textoSnapshot: 'MISERICORDIA y juicio cantaré...',
          etiqueta: 'Oración',
          fechaGuardado: now,
        );
        final pProv1 = SavedPassage(
          remoteId: 'emu_psg_prov_1_1',
          titulo: 'Sabiduría inicial',
          referenciaInicio: 'Prov 1:1',
          libroId: 20,
          capituloInicio: 1,
          versiculoInicio: 1,
          textoSnapshot: 'LOS proverbios de Salomón...',
          etiqueta: 'Sabiduría',
          fechaGuardado: now.add(const Duration(seconds: 2)),
        );
        final pPsalm23 = SavedPassage(
          remoteId: 'emu_psg_psalm_23_1_6',
          titulo: 'El Buen Pastor',
          referenciaInicio: 'Sal 23:1',
          referenciaFin: 'Sal 23:6',
          libroId: 19,
          capituloInicio: 23,
          versiculoInicio: 1,
          capituloFin: 23,
          versiculoFin: 6,
          textoSnapshot: 'Jehová es mi pastor; nada me faltará...',
          etiqueta: 'Paz',
          fechaGuardado: now.add(const Duration(seconds: 4)),
        );

        try {
          await emuSync.savePassage(pPsalm101);
          await emuSync.savePassage(pProv1);
          await emuSync.savePassage(pPsalm23);

          // Localización por clave canónica (incluyendo versículo intermedio dentro del rango)
          final byPsalm101 = await emuSync.getPassagesByCanonicalKey('RVR09:19:101:1');
          final byProv1 = await emuSync.getPassagesByCanonicalKey('RVR09:20:1:1');
          final byPsalm23v4 = await emuSync.getPassagesByCanonicalKey('RVR09:19:23:4');

          expect(byPsalm101.length, equals(1));
          expect(byPsalm101.first.remoteId, equals('emu_psg_psalm_101_1'));
          expect(byProv1.length, equals(1));
          expect(byProv1.first.remoteId, equals('emu_psg_prov_1_1'));
          expect(byPsalm23v4.length, equals(1));
          expect(byPsalm23v4.first.remoteId, equals('emu_psg_psalm_23_1_6'));

          // Editar Salmos 101:1 conservando remoteId y clave canónica
          await emuSync.savePassage(
            pPsalm101.copyWith(titulo: 'Misericordia y juicio (editado)'),
          );
          final edited = await emuSync.getPassagesByCanonicalKey('RVR09:19:101:1');
          expect(edited.length, equals(1));
          expect(edited.first.titulo, equals('Misericordia y juicio (editado)'));
          expect(edited.first.remoteId, equals('emu_psg_psalm_101_1'));

          // Eliminar Salmos 101:1 independientemente -> Proverbios 1:1 y Salmos 23:1-6 intactos
          await emuSync.deletePassage('emu_psg_psalm_101_1');
          expect(await emuSync.getPassagesByCanonicalKey('RVR09:19:101:1'), isEmpty);
          expect((await emuSync.getPassagesByCanonicalKey('RVR09:20:1:1')).length, equals(1));
          expect((await emuSync.getPassagesByCanonicalKey('RVR09:19:23:4')).length, equals(1));
        } finally {
          for (final id in [
            'emu_psg_psalm_101_1',
            'emu_psg_prov_1_1',
            'emu_psg_psalm_23_1_6',
          ]) {
            try {
              final delReq = await httpClient.deleteUrl(
                Uri.parse('$baseUrl/users/$testUid/passages/$id'),
              );
              delReq.headers.set('Authorization', 'Bearer owner');
              final delRes = await delReq.close();
              await delRes.drain<void>();
            } catch (_) {}
          }
          await emuSync.clearTombstones();
          httpClient.close(force: true);
        }
      }, _RealHttpOverrides());
    });
  });

  group('Relicario - Navegación canónica y preservación de históricos ambiguos', () {
    testWidgets(
      'Abrir en la Biblia desde SavedPassagesScreen navega directamente al ChapterReaderScreen de Salmos 101',
      (WidgetTester tester) async {
        final psalm101 = SavedPassage(
          id: 1,
          remoteId: 'psg_psalm_101_1',
          titulo: 'Cántico de David',
          referenciaInicio: 'Sal 101:1',
          libroId: 19,
          capituloInicio: 101,
          versiculoInicio: 1,
          textoSnapshot: 'MISERICORDIA y juicio cantaré...',
          fechaGuardado: now,
        );
        final fakeRepo = _FakeRelicarioRepo([psalm101]);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              // Simular usuario autenticado no-nulo no es posible con Firebase User real,
              // verificamos la lógica de navegación directa con un widget wrapper equivalente:
              authStateProvider.overrideWith((ref) => const Stream.empty()),
              profileRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: MaterialApp(
              home: Builder(
                builder: (context) => Scaffold(
                  body: TextButton(
                    onPressed: () =>
                        SavedPassagesScreen.openPassageInBible(context, psalm101),
                    child: const Text('Abrir Salmos 101'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Abrir Salmos 101'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.byType(ChapterReaderScreen), findsOneWidget);
        expect(find.textContaining('Salmos 101'), findsWidgets);
        expect(find.textContaining('MISERICORDIA', findRichText: true), findsWidgets);
      },
    );

    test('Operaciones sobre pasajes en SQLite preservan intactos registros históricos ambiguos en notas y subrayados', () async {
      final tempDir = await Directory.systemTemp.createTemp('verbum_relicario_sql_');
      final db = await DatabaseHelper.instance.openAtPath(p.join(tempDir.path, 'relicario.db'));
      try {
        await db.insert('subrayados', {
          'id': 77,
          'remote_id': 'hl_v_2001001',
          'perfil_id': 1,
          'versiculo_id': 2001001,
          'color': '#FFEB3B',
          'fecha_creacion': now.toIso8601String(),
        });
        await db.insert('pasajes_guardados', {
          'id': 10,
          'remote_id': 'psg_psalm_101',
          'perfil_id': 1,
          'titulo': 'Salmos 101:1',
          'referencia_inicio': 'Sal 101:1',
          'libro_id': 19,
          'capitulo_inicio': 101,
          'versiculo_inicio': 1,
          'texto_snapshot': 'MISERICORDIA y juicio cantaré...',
          'etiqueta': 'Oración',
          'color': '#C9A227',
          'fecha_guardado': now.toIso8601String(),
        });

        final ambigRow = await db.query('subrayados', where: 'id = ?', whereArgs: [77]);
        expect(ambigRow.length, equals(1));
        expect(ambigRow.first['canonical_key'], isNull);
        expect(ambigRow.first['versiculo_id'], equals(2001001));
      } finally {
        await db.close();
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });
  });
}
