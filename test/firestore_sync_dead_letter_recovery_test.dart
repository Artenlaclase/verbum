import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:verbum/core/services/firestore_sync_service.dart';
import 'package:verbum/core/services/sync_queue_service.dart';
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

SavedPassage _buildPassage(String remoteId) {
  return SavedPassage(
    remoteId: remoteId,
    perfilId: 1,
    referenciaInicio: 'Sal 23:1',
    referenciaFin: 'Sal 23:6',
    libroId: 19,
    capituloInicio: 23,
    versiculoInicio: 1,
    capituloFin: 23,
    versiculoFin: 6,
    textoSnapshot: '1 Jehová es mi pastor.',
    etiqueta: 'Paz',
    fechaGuardado: DateTime.utc(2026, 4, 15, 10, 0),
    updatedAt: DateTime.utc(2026, 4, 15, 10, 0),
    editionCode: 'RVR09',
    schemaVersion: 2,
    canonicalStartKey: 'RVR09:19:23:1',
    canonicalEndKey: 'RVR09:19:23:6',
    verseKeys: const ['RVR09:19:23:1', 'RVR09:19:23:2', 'RVR09:19:23:4'],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final queue = SyncQueueService.instance;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('R5 - Ruta unificada de pasajes y UID obligatorio en tombstones encolados', () {
    test('flushPendingOperations usa _writeCollectionDoc para pasajes e incluye uid en tombstones', () async {
      const uid = 'uid_r5_passages';
      final written = <String, Map<String, dynamic>>{};
      bool isOnline = false;

      final sync = FirestoreSyncService.forTesting(
        uidProvider: () => uid,
        docWriter: (reqUid, col, docId, payload) async {
          if (!isOnline) {
            throw const SocketException('Simulated offline');
          }
          written['$reqUid/$col/$docId'] = Map<String, dynamic>.from(payload);
        },
        queue: queue,
      );

      // 1. Guardar pasaje discontinuo offline -> encolado
      final p1 = _buildPassage('psg_r5_keep');
      await sync.savePassage(p1);

      // 2. Eliminar otro pasaje offline -> encolado como tombstone
      await sync.deletePassage('psg_r5_delete');

      expect((await queue.loadQueue(uid: uid)).length, equals(2));

      // 3. Reconectar y vaciar por ruta unificada
      isOnline = true;
      final flushed = await sync.flushPendingOperations();
      expect(flushed, equals(2));
      expect(await queue.loadQueue(uid: uid), isEmpty);

      // Verificar que ambos pasaron por _writeCollectionDoc con uid y remote_id
      final savedPayload = written['$uid/passages/psg_r5_keep'];
      expect(savedPayload, isNotNull);
      expect(savedPayload!['uid'], equals(uid));
      expect(savedPayload['remote_id'], equals('psg_r5_keep'));
      expect(
        savedPayload['verse_keys'],
        equals(['RVR09:19:23:1', 'RVR09:19:23:2', 'RVR09:19:23:4']),
      );

      final tombstonePayload = written['$uid/passages/psg_r5_delete'];
      expect(tombstonePayload, isNotNull);
      expect(tombstonePayload!['uid'], equals(uid));
      expect(tombstonePayload['remote_id'], equals('psg_r5_delete'));
      expect(tombstonePayload['deleted'], isTrue);
      expect(tombstonePayload['deleted_at'], isNotNull);
      expect(tombstonePayload['updated_at'], isNotNull);
    });
  });

  group('R5 - Clasificación de errores y recuperación controlada de dead-letter', () {
    test('Distingue transitorios, permanentes y ambiguos; recupera transitorios tras reinicio', () async {
      const uid = 'uid_r5_classify';

      // 1. Operación con error transitorio
      await queue.enqueue(
        uid: uid,
        entityType: 'note',
        entityId: 'note_transient',
        canonicalKey: 'RVR09:19:23:1',
        operation: 'upsert',
        payload: {'contenido': 'Transitoria'},
      );
      // 2. Operación con error permanente (permission-denied)
      await queue.enqueue(
        uid: uid,
        entityType: 'note',
        entityId: 'note_permanent',
        canonicalKey: 'RVR09:19:23:2',
        operation: 'upsert',
        payload: {'contenido': 'Permanente'},
      );
      // 3. Operación histórica ambigua (2001001 sin canonical_key)
      await queue.enqueue(
        uid: uid,
        entityType: 'note',
        entityId: 'note_ambiguous',
        operation: 'upsert',
        payload: {'versiculo_id': 2001001, 'contenido': 'Ambigua'},
      );

      int transientAttempts = 0;
      int permanentAttempts = 0;
      int ambiguousAttempts = 0;
      bool transientRecoversNow = false;

      Future<void> executor(SyncOperation op) async {
        if (op.entityId == 'note_ambiguous') {
          ambiguousAttempts++;
          return;
        }
        if (op.entityId == 'note_permanent') {
          permanentAttempts++;
          throw Exception('cloud_firestore/permission-denied: Missing permissions');
        }
        if (op.entityId == 'note_transient') {
          transientAttempts++;
          if (!transientRecoversNow) {
            throw const SocketException('Temporary network outage');
          }
        }
      }

      // Ejecutar maxRetries (5) ciclos mientras hay corte (corte temprano R8 agota note_transient)
      // + 1 ciclo adicional para que note_permanent se ejecute una sola vez y pase a dead-letter.
      for (int i = 0; i < SyncQueueService.maxRetries + 1; i++) {
        await queue.flush(executor, uid: uid);
      }

      // Permanente falló 1 sola vez y pasó directo a dead-letter; transitoria llegó a maxRetries; ambigua nunca se ejecutó
      expect(permanentAttempts, equals(1));
      expect(transientAttempts, equals(SyncQueueService.maxRetries));
      expect(ambiguousAttempts, equals(0));

      // Simular reinicio leyendo desde SharedPreferences
      final afterOutage = await queue.loadQueue(uid: uid);
      expect(afterOutage.length, equals(3));

      final opTransient =
          afterOutage.firstWhere((o) => o.entityId == 'note_transient');
      final opPermanent =
          afterOutage.firstWhere((o) => o.entityId == 'note_permanent');
      final opAmbiguous =
          afterOutage.firstWhere((o) => o.entityId == 'note_ambiguous');

      expect(opTransient.isDeadLetter, isTrue);
      expect(opTransient.failureCategory, equals('transient'));
      expect(opPermanent.isDeadLetter, isTrue);
      expect(opPermanent.isPermanentFailure, isTrue);
      expect(opAmbiguous.requiresManualReview, isTrue);

      // Recuperación controlada tras reconexión: solo reactiva la transitoria
      transientRecoversNow = true;
      final reactivated = await queue.retryDeadLetters(uid: uid);
      expect(reactivated, equals(1));

      final synced = await queue.flush(executor, uid: uid);
      expect(synced, equals(1));

      // La transitoria salió de cola; permanente y ambigua permanecen preservadas sin pérdida
      final remaining = await queue.loadQueue(uid: uid);
      expect(
        remaining.map((o) => o.entityId).toSet(),
        equals({'note_permanent', 'note_ambiguous'}),
      );
      expect(permanentAttempts, equals(1));
      expect(ambiguousAttempts, equals(0));
    });

    test('Impide reintentos infinitos respetando maxDeadLetterRecoveries sin perder la operación', () async {
      const uid = 'uid_r5_cap';

      await queue.enqueue(
        uid: uid,
        entityType: 'highlight',
        entityId: 'hl_RVR09_19_23_1',
        canonicalKey: 'RVR09:19:23:1',
        operation: 'upsert',
        payload: {'color': '#2196F3'},
      );

      Future<void> alwaysFail(SyncOperation _) async {
        throw const SocketException('Persistent network failure');
      }

      // Agotar ciclo inicial -> dead-letter
      for (int i = 0; i < SyncQueueService.maxRetries; i++) {
        await queue.flush(alwaysFail, uid: uid);
      }

      // Agotar los maxDeadLetterRecoveries (2) ciclos permitidos
      for (int cycle = 0;
          cycle < SyncQueueService.maxDeadLetterRecoveries;
          cycle++) {
        final reactivated = await queue.retryDeadLetters(uid: uid);
        expect(reactivated, equals(1));
        for (int i = 0; i < SyncQueueService.maxRetries; i++) {
          await queue.flush(alwaysFail, uid: uid);
        }
      }

      // Un ciclo adicional NO debe reactivar la operación (fin de reintentos infinitos)
      final extraReactivated = await queue.retryDeadLetters(uid: uid);
      expect(extraReactivated, equals(0));

      // Pero la operación sigue preservada en dead-letter (0 pérdida de datos)
      final finalQueue = await queue.loadQueue(uid: uid);
      expect(finalQueue.length, equals(1));
      expect(finalQueue.first.isDeadLetter, isTrue);
      expect(
        finalQueue.first.deadLetterRecoveryCount,
        equals(SyncQueueService.maxDeadLetterRecoveries),
      );
    });
  });

  group('Integración Emulator demo-verbum (R5) - maxRetries, reinicio y recuperación', () {
    test('Tombstone en dead-letter tras maxRetries se recupera y persiste con uid en demo-verbum', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final httpClient = HttpClient()
          ..connectionTimeout = const Duration(seconds: 2);
        bool emulatorReachable = false;
        try {
          final req =
              await httpClient.getUrl(Uri.parse('http://127.0.0.1:8085/'));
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

        const projectId = 'demo-verbum';
        final testUid = 'test_r5_dl_${DateTime.now().millisecondsSinceEpoch}';
        final baseUrl =
            'http://127.0.0.1:8085/v1/projects/$projectId/databases/(default)/documents';
        const passageId = 'psg_r5_emu_del';
        bool isOnline = true;

        Future<void> emulatorWrite(
          String uid,
          String collection,
          String docId,
          Map<String, dynamic> payload,
        ) async {
          if (!isOnline) {
            throw const SocketException('Simulated prolonged outage');
          }
          final uri = Uri.parse('$baseUrl/users/$uid/$collection/$docId');
          final req = await httpClient.patchUrl(uri);
          req.headers.set('Authorization', 'Bearer owner');
          req.headers.contentType = ContentType.json;
          final fields = <String, dynamic>{};
          payload.forEach((k, v) {
            if (v != null) fields[k] = _encodeFirestoreValue(v);
          });
          req.write(jsonEncode({'fields': fields}));
          final res = await req.close();
          final body = await utf8.decodeStream(res);
          if (res.statusCode < 200 || res.statusCode >= 300) {
            throw HttpException('Emulator write ${res.statusCode}: $body');
          }
        }

        Future<Map<String, dynamic>?> emulatorGetDoc(
          String collection,
          String docId,
        ) async {
          final uri = Uri.parse('$baseUrl/users/$testUid/$collection/$docId');
          final req = await httpClient.getUrl(uri);
          req.headers.set('Authorization', 'Bearer owner');
          final res = await req.close();
          final body = await utf8.decodeStream(res);
          if (res.statusCode == 404) return null;
          final decoded = jsonDecode(body) as Map<String, dynamic>;
          final fields =
              (decoded['fields'] as Map<String, dynamic>?) ?? const {};
          final out = <String, dynamic>{};
          fields.forEach((k, v) {
            out[k] = _decodeFirestoreValue(v as Map<String, dynamic>);
          });
          return out;
        }

        Future<void> emulatorDeleteDoc(String collection, String docId) async {
          try {
            final uri =
                Uri.parse('$baseUrl/users/$testUid/$collection/$docId');
            final req = await httpClient.deleteUrl(uri);
            req.headers.set('Authorization', 'Bearer owner');
            final res = await req.close();
            await res.drain<void>();
          } catch (_) {}
        }

        try {
          final syncBeforeOutage = FirestoreSyncService.forTesting(
            uidProvider: () => testUid,
            docWriter: emulatorWrite,
            queue: queue,
          );

          // 1. Guardar pasaje inicialmente online en demo-verbum
          await syncBeforeOutage.savePassage(_buildPassage(passageId));
          final created = await emulatorGetDoc('passages', passageId);
          expect(created, isNotNull);
          expect(created!['deleted'], isFalse);

          // 2. Corte prolongado: deletePassage se encola y agota maxRetries -> dead-letter
          isOnline = false;
          await syncBeforeOutage.deletePassage(passageId);

          for (int i = 0; i < SyncQueueService.maxRetries; i++) {
            await syncBeforeOutage.flushPendingOperations(
              respectCooldown: false,
            );
          }

          final deadQueue = await queue.loadQueue(uid: testUid);
          expect(deadQueue.length, equals(1));
          expect(deadQueue.first.isDeadLetter, isTrue);
          expect(deadQueue.first.failureCategory, equals('transient'));

          // 3. Reinicio + reconexión: nueva instancia recupera dead-letter y sincroniza con demo-verbum
          isOnline = true;
          final syncAfterRestart = FirestoreSyncService.forTesting(
            uidProvider: () => testUid,
            docWriter: emulatorWrite,
            queue: queue,
          );

          final recovered = await syncAfterRestart.recoverDeadLetterOperations(
            respectCooldown: false,
          );
          expect(recovered, equals(1));
          expect(await queue.loadQueue(uid: testUid), isEmpty);

          // 4. Verificar en demo-verbum que el tombstone se escribió con uid y deleted: true
          final remoteAfter = await emulatorGetDoc('passages', passageId);
          expect(remoteAfter, isNotNull);
          expect(remoteAfter!['uid'], equals(testUid));
          expect(remoteAfter['remote_id'], equals(passageId));
          expect(remoteAfter['deleted'], isTrue);
        } finally {
          await FirestoreSyncService.clearTombstonesForUid(testUid);
          await emulatorDeleteDoc('passages', passageId);
          httpClient.close(force: true);
        }
      }, _RealHttpOverrides());
    });
  });
}
