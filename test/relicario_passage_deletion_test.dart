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
import 'package:verbum/features/profile/data/profile_repository.dart';
import 'package:verbum/features/profile/models/saved_passage.dart';
import 'package:verbum/features/profile/models/user_annotation.dart';
import 'package:verbum/features/profile/presentation/saved_passages_screen.dart';

class _RealHttpOverrides extends HttpOverrides {}

class _FakeRelicarioDeletionRepo extends ProfileRepository {
  final List<SavedPassage> _passages;
  final List<String?> deletedRemoteIds = [];

  _FakeRelicarioDeletionRepo(List<SavedPassage> initial)
      : _passages = List<SavedPassage>.from(initial);

  @override
  Future<List<SavedPassage>> getSavedPassages({
    String? etiqueta,
    String? editionCode,
  }) async {
    return List<SavedPassage>.from(_passages);
  }

  @override
  Future<List<UserNote>> getAllNotes() async => const [];

  @override
  Future<Map<String, dynamic>> getReadingStats() async {
    return {
      'rachaDias': 1,
      'capitulosLeidos': 2,
      'pasajesGuardados': _passages.length,
      'anotaciones': 0,
    };
  }

  @override
  Future<void> deleteSavedPassage(int id, {String? remoteId}) async {
    deletedRemoteIds.add(remoteId);
    if (remoteId != null && remoteId.isNotEmpty) {
      _passages.removeWhere((p) => p.remoteId == remoteId);
    } else {
      _passages.removeWhere((p) => p.id == id);
    }
  }
}

SavedPassage _makePassage({
  required String remoteId,
  required int id,
  required String ref,
  required int libroId,
  required int cap,
  required int vers,
  required String texto,
}) {
  return SavedPassage(
    id: id,
    remoteId: remoteId,
    titulo: ref,
    referenciaInicio: ref,
    referenciaFin: ref,
    libroId: libroId,
    capituloInicio: cap,
    versiculoInicio: vers,
    capituloFin: cap,
    versiculoFin: vers,
    textoSnapshot: texto,
    etiqueta: 'Estudio',
    color: '#D4AF37',
    fechaGuardado: DateTime.utc(2026, 12, 7),
    editionCode: 'RVR09',
    schemaVersion: 2,
    canonicalStartKey: 'RVR09:$libroId:$cap:$vers',
    canonicalEndKey: 'RVR09:$libroId:$cap:$vers',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SavedPassagesScreen - Eliminación individual con confirmación', () {
    testWidgets(
      'Muestra acción visible Eliminar, cancela sin borrar, y al confirmar elimina solo por remoteId y actualiza contadores',
      (tester) async {
        final sal101 = _makePassage(
          remoteId: 'psg_sal_101_1',
          id: 101,
          ref: 'Sal 101:1',
          libroId: 19,
          cap: 101,
          vers: 1,
          texto: 'MISERICORDIA y juicio cantaré: á ti cantaré yo, oh Jehová.',
        );
        final pr1 = _makePassage(
          remoteId: 'psg_pr_1_1',
          id: 201,
          ref: 'Pr 1:1',
          libroId: 20,
          cap: 1,
          vers: 1,
          texto: 'LOS proverbios de Salomón, hijo de David, rey de Israel:',
        );

        final fakeRepo = _FakeRelicarioDeletionRepo([sal101, pr1]);
        late ProviderContainer container;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authStateProvider.overrideWith((ref) => const Stream.empty()),
              isAuthenticatedProvider.overrideWithValue(true),
              profileRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: Consumer(
              builder: (context, ref, _) {
                container = ProviderScope.containerOf(context, listen: false);
                return const MaterialApp(
                  home: SavedPassagesScreen(),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Verifica ambos pasajes y botones visibles «Eliminar»
        expect(find.text('Sal 101:1'), findsWidgets);
        expect(find.text('Pr 1:1'), findsWidgets);
        final deleteButtons = find.text('Eliminar');
        expect(deleteButtons, findsNWidgets(2));

        // Contador inicial = 2
        final initialStats = await container.read(readingStatsProvider.future);
        expect(initialStats['pasajesGuardados'], equals(2));

        // 1. Tocar Eliminar en el primer pasaje y Cancelar -> no elimina nada
        await tester.tap(deleteButtons.first);
        await tester.pumpAndSettle();

        expect(find.text('Eliminar pasaje guardado'), findsOneWidget);
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();

        expect(fakeRepo.deletedRemoteIds, isEmpty);
        expect(find.text('Sal 101:1'), findsWidgets);
        expect(find.text('Pr 1:1'), findsWidgets);

        // 2. Tocar Eliminar en Sal 101:1 y confirmar -> elimina solo por remoteId
        await tester.tap(find.text('Eliminar').first);
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(FilledButton, 'Eliminar'));
        await tester.pumpAndSettle();

        expect(fakeRepo.deletedRemoteIds, equals(['psg_sal_101_1']));
        expect(find.text('Sal 101:1'), findsNothing);
        expect(find.text('Pr 1:1'), findsWidgets);
        expect(find.text('Pasaje eliminado del Relicario'), findsOneWidget);

        // 3. El provider de estadísticas refleja el contador actualizado (1)
        final updatedStats = await container.read(readingStatsProvider.future);
        expect(updatedStats['pasajesGuardados'], equals(1));
      },
    );
  });

  group('ProfileRepository - Aislamiento por UID y tombstones en eliminación de pasajes', () {
    test('Elimina exclusivamente por remoteId y UID e impide reaparición al recargar', () async {
      final sal101 = _makePassage(
        remoteId: 'psg_uid_a_sal101',
        id: 1,
        ref: 'Sal 101:1',
        libroId: 19,
        cap: 101,
        vers: 1,
        texto: 'MISERICORDIA y juicio cantaré',
      );
      final pr1 = _makePassage(
        remoteId: 'psg_uid_a_pr1',
        id: 2,
        ref: 'Pr 1:1',
        libroId: 20,
        cap: 1,
        vers: 1,
        texto: 'LOS proverbios de Salomón',
      );
      final otherUserPassage = _makePassage(
        remoteId: 'psg_uid_b_sal101',
        id: 1, // mismo id local a propósito para probar aislamiento por UID + remoteId
        ref: 'Sal 101:1',
        libroId: 19,
        cap: 101,
        vers: 1,
        texto: 'Pasaje de otro usuario',
      );

      SharedPreferences.setMockInitialValues({
        ProfileRepository.passagesPrefsKeyForUid('uid_a'): [
          jsonEncode(sal101.toExtendedMap()),
          jsonEncode(pr1.toExtendedMap()),
        ],
        ProfileRepository.passagesPrefsKeyForUid('uid_b'): [
          jsonEncode(otherUserPassage.toExtendedMap()),
        ],
      });

      final repoA = ProfileRepository(
        isAuthenticatedOverride: true,
        uidOverride: 'uid_a',
      );
      final repoB = ProfileRepository(
        isAuthenticatedOverride: true,
        uidOverride: 'uid_b',
      );

      await repoA.deleteSavedPassage(1, remoteId: 'psg_uid_a_sal101');

      // Recarga para uid_a: solo queda Pr 1:1 y existe tombstone para psg_uid_a_sal101
      final afterA = await repoA.getSavedPassages();
      expect(afterA.map((p) => p.remoteId).toList(), equals(['psg_uid_a_pr1']));

      final prefs = await SharedPreferences.getInstance();
      final tombstonesA =
          prefs.getStringList(ProfileRepository.deletedPassagesPrefsKeyForUid('uid_a')) ?? [];
      expect(tombstonesA, contains('psg_uid_a_sal101'));

      // uid_b permanece completamente intacto
      final afterB = await repoB.getSavedPassages();
      expect(afterB.map((p) => p.remoteId).toList(), equals(['psg_uid_b_sal101']));
    });
  });

  group('Integración Emulator demo-verbum - Eliminación sin reaparición tras recarga', () {
    test('Soft-delete remoto en demo-verbum impide reaparición y conserva los demás pasajes', () async {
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
        const testUid = 'uid_del_passage_284c1e5a';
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

        final p1 = _makePassage(
          remoteId: 'emu_del_sal101_1',
          id: 1,
          ref: 'Sal 101:1',
          libroId: 19,
          cap: 101,
          vers: 1,
          texto: 'MISERICORDIA y juicio cantaré',
        );
        final p2 = _makePassage(
          remoteId: 'emu_del_pr1_1',
          id: 2,
          ref: 'Pr 1:1',
          libroId: 20,
          cap: 1,
          vers: 1,
          texto: 'LOS proverbios de Salomón',
        );

        try {
          await emuSync.savePassage(p1);
          await emuSync.savePassage(p2);

          final before = await emuSync.getSavedPassages();
          expect(before.length, equals(2));

          // Eliminar únicamente Sal 101:1 por remoteId
          await emuSync.deletePassage('emu_del_sal101_1');

          // Simular recarga limpia en otro dispositivo (sin caché local de tombstones)
          await emuSync.clearTombstones();
          final afterReload = await emuSync.getSavedPassages();

          expect(afterReload.length, equals(1));
          expect(afterReload.first.remoteId, equals('emu_del_pr1_1'));
          expect(afterReload.first.canonicalStartKey, equals('RVR09:20:1:1'));
        } finally {
          for (final docId in const ['emu_del_sal101_1', 'emu_del_pr1_1']) {
            try {
              final delReq = await httpClient.deleteUrl(
                Uri.parse('$baseUrl/users/$testUid/passages/$docId'),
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
}
