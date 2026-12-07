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

  SavedPassage buildPsalm23Full({required String remoteId}) {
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
      notas: 'Offline-first',
      editionCode: 'RVR09',
      schemaVersion: 2,
      canonicalStartKey: 'RVR09:19:23:1',
      canonicalEndKey: 'RVR09:19:23:6',
    );
  }

  group('SyncQueueService - Pasajes discontinuos, deduplicación, orden temporal y delete', () {
    test('Deduplica ediciones sucesivas, impide escrituras antiguas y sobrevive reinicio', () async {
      final queue = SyncQueueService.instance;
      const uid = 'uid_sq_dedup';
      const remoteId = 'psg_sq_sal23';

      final full = buildPsalm23Full(remoteId: remoteId);
      final discont = full.removeVerse(
        'RVR09:19:23:3',
        corpus: corpus,
        now: DateTime.utc(2026, 12, 7, 12, 0),
      )!;

      // 1. Encolar versión inicial (T1)
      await queue.enqueue(
        uid: uid,
        entityType: 'passage',
        entityId: remoteId,
        canonicalKey: full.canonicalStartKey,
        operation: 'upsert',
        payload: {
          ...full.copyWith(updatedAt: DateTime.utc(2026, 12, 7, 11, 0)).toExtendedMap(),
          'updated_at': DateTime.utc(2026, 12, 7, 11, 0).toIso8601String(),
        },
      );

      // 2. Encolar edición discontinua más reciente (T2) -> deduplica en 1 sola operación
      await queue.enqueue(
        uid: uid,
        entityType: 'passage',
        entityId: remoteId,
        canonicalKey: discont.canonicalStartKey,
        operation: 'upsert',
        payload: {
          ...discont.toExtendedMap(),
          'updated_at': DateTime.utc(2026, 12, 7, 12, 0).toIso8601String(),
        },
      );

      // 3. Intentar encolar una escritura antigua (T0 < T2) -> NO debe restaurar Salmos 23:3
      await queue.enqueue(
        uid: uid,
        entityType: 'passage',
        entityId: remoteId,
        canonicalKey: full.canonicalStartKey,
        operation: 'upsert',
        payload: {
          ...full.copyWith(updatedAt: DateTime.utc(2026, 12, 7, 10, 30)).toExtendedMap(),
          'updated_at': DateTime.utc(2026, 12, 7, 10, 30).toIso8601String(),
        },
      );

      // 4. Rechazar verse_keys vacío
      await expectLater(
        queue.enqueue(
          uid: uid,
          entityType: 'passage',
          entityId: remoteId,
          operation: 'upsert',
          payload: {'verse_keys': <String>[]},
        ),
        throwsArgumentError,
      );

      // 5. Simular reinicio recargando desde SharedPreferences
      final persisted = await queue.loadQueue(uid: uid);
      expect(persisted.length, equals(1));
      expect(persisted.first.uid, equals(uid));
      expect(persisted.first.entityId, equals(remoteId));
      expect(persisted.first.payload['remote_id'], equals(remoteId));
      expect(persisted.first.payload['uid'], equals(uid));
      expect(persisted.first.payload['verse_keys'], equals([
        'RVR09:19:23:1',
        'RVR09:19:23:2',
        'RVR09:19:23:4',
        'RVR09:19:23:5',
        'RVR09:19:23:6',
      ]));
    });

    test('La eliminación prevalece sobre upserts pendientes/tardíos y mantiene aislamiento por UID', () async {
      final queue = SyncQueueService.instance;
      const remoteId = 'psg_shared_id';
      final discont = buildPsalm23Full(remoteId: remoteId)
          .removeVerse('RVR09:19:23:3', corpus: corpus)!;

      // uid_a encola upsert, luego delete, luego un upsert tardío
      await queue.enqueue(
        uid: 'uid_a',
        entityType: 'passage',
        entityId: remoteId,
        operation: 'upsert',
        payload: discont.toExtendedMap(),
      );
      await queue.enqueue(
        uid: 'uid_a',
        entityType: 'passage',
        entityId: remoteId,
        operation: 'delete',
        payload: {'deleted': true},
      );
      await queue.enqueue(
        uid: 'uid_a',
        entityType: 'passage',
        entityId: remoteId,
        operation: 'upsert',
        payload: discont.toExtendedMap(),
      );

      // uid_b encola su propio upsert con el mismo remoteId
      await queue.enqueue(
        uid: 'uid_b',
        entityType: 'passage',
        entityId: remoteId,
        operation: 'upsert',
        payload: discont.toExtendedMap(),
      );

      final qA = await queue.loadQueue(uid: 'uid_a');
      final qB = await queue.loadQueue(uid: 'uid_b');

      expect(qA.length, equals(1));
      expect(qA.first.operation, equals('delete'));
      expect(qB.length, equals(1));
      expect(qB.first.operation, equals('upsert'));
      expect(qB.first.payload['verse_keys'], equals(discont.verseKeys));
    });
  });

  group('SyncQueueService + Emulator demo-verbum - Reconexión y reintentos sin duplicados', () {
    test('Edición offline sucesiva, fallo transitorio y reconexión dejan 1 solo documento en demo-verbum con selección final', () async {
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

        const testUid = 'uid_sq_discont_284c1e10b4b';
        const docId = 'emu_sq_sal23_final';
        const baseUrl =
            'http://127.0.0.1:8085/v1/projects/demo-verbum/databases/(default)/documents';

        final queue = SyncQueueService.instance;
        bool simulateOffline = true;

        Future<void> writeToEmulator(
          String uid,
          String col,
          String id,
          Map<String, dynamic> payload,
        ) async {
          if (simulateOffline) {
            throw const SocketException('Simulated offline mode');
          }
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
        }

        final emuSync = FirestoreSyncService.forTesting(
          uidProvider: () => testUid,
          legacyResolver: resolver,
          docWriter: writeToEmulator,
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
          queue: queue,
        );

        try {
          // 1. Ediciones sucesivas en modo offline: 23:1-6 -> 23:1-2,4-6 -> 23:1-2,4-5
          final v1 = buildPsalm23Full(remoteId: docId);
          await emuSync.savePassage(v1);

          final v2 = v1.removeVerse('RVR09:19:23:3', corpus: corpus)!;
          await emuSync.savePassage(v2);

          final v3 = v2.removeVerse('RVR09:19:23:6', corpus: corpus)!;
          await emuSync.savePassage(v3);

          // Solo 1 operación deduplicada en cola con la selección final
          final pendingBeforeRetry = await queue.loadQueue(uid: testUid);
          expect(pendingBeforeRetry.length, equals(1));
          expect(pendingBeforeRetry.first.payload['verse_keys'], equals([
            'RVR09:19:23:1',
            'RVR09:19:23:2',
            'RVR09:19:23:4',
            'RVR09:19:23:5',
          ]));

          // 2. Primer intento de flush todavía offline -> incrementa retryCount sin perder la operación
          await queue.flush((op) async {
            await writeToEmulator(op.uid, 'passages', op.entityId, op.payload);
          }, uid: testUid);
          final pendingAfterFail = await queue.loadQueue(uid: testUid);
          expect(pendingAfterFail.length, equals(1));
          expect(pendingAfterFail.first.retryCount, equals(1));

          // 3. Reconexión -> segundo flush sube el documento final a demo-verbum
          simulateOffline = false;
          final synced = await queue.flush((op) async {
            await writeToEmulator(op.uid, 'passages', op.entityId, op.payload);
          }, uid: testUid);
          expect(synced, equals(1));
          expect(await queue.loadQueue(uid: testUid), isEmpty);

          // 4. Verificar en demo-verbum: exactamente 1 documento con Sal 23:1-2,4-5
          final remotePassages = await emuSync.getSavedPassages();
          expect(remotePassages.length, equals(1));
          expect(remotePassages.first.remoteId, equals(docId));
          expect(remotePassages.first.referenciaCompleta, equals('Sal 23:1-2,4-5'));
          expect(remotePassages.first.verseKeys, equals([
            'RVR09:19:23:1',
            'RVR09:19:23:2',
            'RVR09:19:23:4',
            'RVR09:19:23:5',
          ]));
          expect(await emuSync.getPassagesByCanonicalKey('RVR09:19:23:3'), isEmpty);
          expect(await emuSync.getPassagesByCanonicalKey('RVR09:19:23:6'), isEmpty);
        } finally {
          try {
            final delReq = await httpClient.deleteUrl(
              Uri.parse('$baseUrl/users/$testUid/passages/$docId'),
            );
            delReq.headers.set('Authorization', 'Bearer owner');
            final delRes = await delReq.close();
            await delRes.drain<void>();
          } catch (_) {}
          await queue.clear(uid: testUid);
          await emuSync.clearTombstones();
          httpClient.close(force: true);
        }
      }, _RealHttpOverrides());
    });
  });
}
