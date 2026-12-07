import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:verbum/core/services/firestore_sync_service.dart';
import 'package:verbum/core/services/sync_queue_service.dart';
import 'package:verbum/core/utils/legacy_verse_id_resolver.dart';
import 'package:verbum/core/utils/verse_identity.dart';
import 'package:verbum/features/profile/models/saved_passage.dart';

class _RealHttpOverrides extends HttpOverrides {}

Map<String, dynamic> _encodeFirestoreValue(dynamic v) {
  if (v is int) return {'integerValue': v.toString()};
  if (v is bool) return {'booleanValue': v};
  if (v is List) {
    return {
      'arrayValue': {
        'values': v.map(_encodeFirestoreValue).toList(),
      },
    };
  }
  return {'stringValue': v.toString()};
}

dynamic _decodeFirestoreValue(Map<String, dynamic> m) {
  if (m.containsKey('integerValue')) {
    return int.parse(m['integerValue'].toString());
  }
  if (m.containsKey('booleanValue')) {
    return m['booleanValue'] as bool;
  }
  if (m.containsKey('arrayValue')) {
    final arr = m['arrayValue'] as Map<String, dynamic>;
    final values = (arr['values'] as List<dynamic>?) ?? const [];
    return values
        .map((e) => _decodeFirestoreValue(e as Map<String, dynamic>))
        .toList();
  }
  if (m.containsKey('stringValue')) {
    return m['stringValue'] as String;
  }
  return null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late BibleCorpusIndex corpus;
  late LegacyVerseIdResolver resolver;

  setUpAll(() {
    corpus = BibleCorpusIndex.fromDirectory(
      Directory('assets/bible/books'),
      editionCode: VerseIdentity.defaultEditionCode,
    );
    resolver = LegacyVerseIdResolver(corpus: corpus);
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  SavedPassage buildPsalm23Full({
    required String remoteId,
    List<String>? verseKeys,
  }) {
    final texts = [
      for (int v = 1; v <= 6; v++) '$v ${corpus.getVerseText(19, 23, v)}',
    ].join(' ');
    return SavedPassage(
      remoteId: remoteId,
      perfilId: 1,
      titulo: 'El Buen Pastor',
      referenciaInicio: 'Sal 23:1',
      referenciaFin: 'Sal 23:6',
      libroId: 19,
      capituloInicio: 23,
      versiculoInicio: 1,
      capituloFin: 23,
      versiculoFin: 6,
      textoSnapshot: texts,
      etiqueta: 'Paz',
      color: '#2E7D32',
      fechaGuardado: DateTime.utc(2026, 12, 7, 10, 0),
      notas: 'Salmo completo en Firestore',
      editionCode: 'RVR09',
      schemaVersion: 2,
      canonicalStartKey: 'RVR09:19:23:1',
      canonicalEndKey: 'RVR09:19:23:6',
      verseKeys: verseKeys,
    );
  }

  group('FirestoreSyncService - Validación previa, históricos y tombstones en pasajes discontinuos', () {
    test('Rechaza selecciones vacías o inválidas antes de escribir, conserva históricos y respeta tombstones', () async {
      final store = <String, Map<String, dynamic>>{};
      int writeCalls = 0;

      final sync = FirestoreSyncService.forTesting(
        uidProvider: () => 'uid_mem_discont',
        legacyResolver: resolver,
        docWriter: (uid, col, docId, payload) async {
          writeCalls++;
          store['$uid/$col/$docId'] = Map<String, dynamic>.from(payload);
        },
        collectionReader: (uid, col) async {
          final prefix = '$uid/$col/';
          return store.entries
              .where((e) => e.key.startsWith(prefix))
              .map((e) => Map<String, dynamic>.from(e.value))
              .toList();
        },
        queue: SyncQueueService.instance,
      );

      final base = buildPsalm23Full(remoteId: 'psg_mem_sal23', verseKeys: null);

      // 1. Selección vacía o inválida es rechazada antes de escribir o encolar
      await expectLater(
        sync.savePassage(base.copyWith(verseKeys: const [])),
        throwsArgumentError,
      );
      await expectLater(
        sync.savePassage(base.copyWith(verseKeys: const ['RVR09:19:23:4', 'RVR09:19:23:1'])),
        throwsArgumentError,
      );
      await expectLater(
        sync.savePassage(base.copyWith(verseKeys: const ['RVR09:19:23:1', 'RVR09:19:23:99'])),
        throwsArgumentError,
      );
      expect(writeCalls, equals(0));
      expect((await SyncQueueService.instance.loadQueue(uid: 'uid_mem_discont')).length, equals(0));

      // 2. Histórico continuo (verseKeys == null) se guarda sin verse_keys y se recupera intacto
      await sync.savePassage(base);
      expect(store['uid_mem_discont/passages/psg_mem_sal23']!.containsKey('verse_keys'), isFalse);
      final loadedHist = await sync.getSavedPassages();
      expect(loadedHist.length, equals(1));
      expect(loadedHist.first.isHistoricalContinuousRange, isTrue);

      // 3. Tombstone impide resucitar un pasaje eliminado
      await sync.deletePassage('psg_mem_sal23');
      final resAfterDelete = await sync.savePassage(base);
      expect(resAfterDelete, isEmpty);
      expect(await sync.getSavedPassages(), isEmpty);
    });
  });

  group('FirestoreSyncService - Integración real en Emulator demo-verbum (Salmos 23:1-6 -> 23:1-2,4-6)', () {
    test('Actualiza el mismo documento en demo-verbum sin duplicados y la lectura remota no restaura Salmos 23:3', () async {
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

        const testUid = 'uid_fs_discont_284c1e10b4a';
        const docId = 'emu_psg_sal23_discont';
        const baseUrl =
            'http://127.0.0.1:8085/v1/projects/demo-verbum/databases/(default)/documents';

        final emuSync = FirestoreSyncService.forTesting(
          uidProvider: () => testUid,
          legacyResolver: resolver,
          docWriter: (uid, col, id, payload) async {
            final fields = <String, dynamic>{};
            payload.forEach((k, v) {
              if (v == null) return;
              fields[k] = _encodeFirestoreValue(v);
            });
            final req = await httpClient.patchUrl(
              Uri.parse('$baseUrl/users/$uid/$col/$id'),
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
                out[k] = _decodeFirestoreValue(v as Map<String, dynamic>);
              });
              return out;
            }).toList();
          },
          queue: SyncQueueService.instance,
        );

        try {
          // 1. Guardar inicialmente Salmos 23:1-6
          final initial = buildPsalm23Full(remoteId: docId, verseKeys: null);
          final savedId1 = await emuSync.savePassage(initial);
          expect(savedId1, equals(docId));

          // 2. Retirar Salmos 23:3 -> Salmos 23:1-2,4-6 y guardar sobre el mismo remoteId
          final updated = initial.removeVerse('RVR09:19:23:3', corpus: corpus)!;
          final savedId2 = await emuSync.savePassage(updated);
          expect(savedId2, equals(docId));

          // 3. Lectura remota fresca: exactamente 1 documento, sin duplicados, sin restaurar Salmos 23:3
          final remoteList = await emuSync.getSavedPassages();
          expect(remoteList.length, equals(1));

          final remotePassage = remoteList.first;
          expect(remotePassage.remoteId, equals(docId));
          expect(remotePassage.referenciaCompleta, equals('Sal 23:1-2,4-6'));
          expect(remotePassage.isDiscontinuous, isTrue);
          expect(remotePassage.verseKeys, equals([
            'RVR09:19:23:1',
            'RVR09:19:23:2',
            'RVR09:19:23:4',
            'RVR09:19:23:5',
            'RVR09:19:23:6',
          ]));
          expect(remotePassage.titulo, equals('El Buen Pastor'));
          expect(remotePassage.etiqueta, equals('Paz'));
          expect(remotePassage.color, equals('#2E7D32'));
          expect(remotePassage.notas, equals('Salmo completo en Firestore'));
          expect(remotePassage.textoSnapshot, isNot(contains('Confortará mi alma')));
          expect(remotePassage.textoSnapshot, contains('JEHOVÁ es mi pastor'));
          expect(remotePassage.textoSnapshot, contains('moraré por largos días'));

          // 4. Consulta remota por clave canónica excluye el versículo 3 retirado
          expect(await emuSync.getPassagesByCanonicalKey('RVR09:19:23:3'), isEmpty);
          for (final v in [1, 2, 4, 5, 6]) {
            final hits = await emuSync.getPassagesByCanonicalKey('RVR09:19:23:$v');
            expect(hits.length, equals(1));
            expect(hits.first.remoteId, equals(docId));
          }
        } finally {
          try {
            final delReq = await httpClient.deleteUrl(
              Uri.parse('$baseUrl/users/$testUid/passages/$docId'),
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
  });
}
