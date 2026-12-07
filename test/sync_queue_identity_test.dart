import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:verbum/core/services/sync_queue_service.dart';
import 'package:verbum/core/utils/verse_identity.dart';

class _RealHttpOverrides extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final queue = SyncQueueService.instance;
  final now = DateTime.utc(2026, 12, 6, 21, 30, 0);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await queue.clear(uid: 'uid_alice');
    await queue.clear(uid: 'uid_bob');
  });

  group('SyncQueueService - Identidad canónica, estabilidad de IDs y cero duplicados', () {
    test('Usa IDs remotos estables, UID y canonicalKey; reintentos no duplican subrayados ni notas', () async {
      final psalmId = VerseIdentity(editionCode: 'RVR09', libroId: 19, capitulo: 101, versiculo: 1);
      final provId = VerseIdentity(editionCode: 'RVR09', libroId: 20, capitulo: 1, versiculo: 1);

      // Encolar subrayado Salmos 101:1 y actualizar color -> deduplica por canonicalKey/entityId
      await queue.enqueue(
        uid: 'uid_alice',
        entityType: 'highlight',
        entityId: psalmId.remoteDocId('hl'),
        canonicalKey: psalmId.canonicalKey,
        operation: 'upsert',
        payload: {
          'versiculo_id': psalmId.legacyNumericId,
          'canonical_key': psalmId.canonicalKey,
          'color': '#FFEB3B',
          'fecha_creacion': now.toIso8601String(),
        },
      );
      await queue.enqueue(
        uid: 'uid_alice',
        entityType: 'highlight',
        entityId: psalmId.remoteDocId('hl'),
        canonicalKey: psalmId.canonicalKey,
        operation: 'upsert',
        payload: {
          'versiculo_id': psalmId.legacyNumericId,
          'canonical_key': psalmId.canonicalKey,
          'color': '#2196F3',
          'fecha_creacion': now.toIso8601String(),
        },
      );
      // Encolar subrayado Proverbios 1:1 -> no colisiona con Salmos 101:1
      await queue.enqueue(
        uid: 'uid_alice',
        entityType: 'highlight',
        entityId: provId.remoteDocId('hl'),
        canonicalKey: provId.canonicalKey,
        operation: 'upsert',
        payload: {
          'versiculo_id': provId.legacyNumericId,
          'canonical_key': provId.canonicalKey,
          'color': '#4CAF50',
          'fecha_creacion': now.toIso8601String(),
        },
      );

      final loaded = await queue.loadQueue(uid: 'uid_alice');
      expect(loaded.length, equals(2));

      final psalmOp = loaded.firstWhere((o) => o.canonicalKey == 'RVR09:19:101:1');
      final provOp = loaded.firstWhere((o) => o.canonicalKey == 'RVR09:20:1:1');
      expect(psalmOp.uid, equals('uid_alice'));
      expect(psalmOp.entityId, equals('hl_RVR09_19_101_1'));
      expect(psalmOp.payload['color'], equals('#2196F3'));
      expect(provOp.entityId, equals('hl_RVR09_20_1_1'));
      expect(provOp.payload['color'], equals('#4CAF50'));
    });

    test('Editar una nota en cola conserva exactamente el mismo entityId y canonicalKey', () async {
      await queue.enqueue(
        uid: 'uid_alice',
        entityType: 'note',
        entityId: 'note_stable_001',
        canonicalKey: 'RVR09:19:101:1',
        operation: 'upsert',
        payload: {
          'versiculo_id': 2001001,
          'canonical_key': 'RVR09:19:101:1',
          'contenido': 'Primera versión de la nota',
          'fecha_creacion': now.toIso8601String(),
        },
      );

      // Editar la misma nota -> debe mantener entityId y canonicalKey sin duplicar
      await queue.enqueue(
        uid: 'uid_alice',
        entityType: 'note',
        entityId: 'note_stable_001',
        canonicalKey: 'RVR09:19:101:1',
        operation: 'upsert',
        payload: {
          'versiculo_id': 2001001,
          'canonical_key': 'RVR09:19:101:1',
          'contenido': 'Versión editada de la nota',
          'fecha_creacion': now.toIso8601String(),
        },
      );

      // Agregar una segunda nota diferente en el mismo versículo -> coexiste con su propio ID
      await queue.enqueue(
        uid: 'uid_alice',
        entityType: 'note',
        entityId: 'note_stable_002',
        canonicalKey: 'RVR09:19:101:1',
        operation: 'upsert',
        payload: {
          'versiculo_id': 2001001,
          'canonical_key': 'RVR09:19:101:1',
          'contenido': 'Otra nota distinta en el mismo versículo',
          'fecha_creacion': now.add(const Duration(minutes: 1)).toIso8601String(),
        },
      );

      final loaded = await queue.loadQueue(uid: 'uid_alice');
      expect(loaded.length, equals(2));

      final edited = loaded.firstWhere((o) => o.entityId == 'note_stable_001');
      expect(edited.canonicalKey, equals('RVR09:19:101:1'));
      expect(edited.payload['remote_id'], equals('note_stable_001'));
      expect(edited.payload['contenido'], equals('Versión editada de la nota'));
    });
  });

  group('SyncQueueService - Operaciones históricas ambiguas, dead-letter y aislamiento', () {
    test('Conserva operaciones históricas ambiguas (2001001) sin ejecutarlas automáticamente en flush', () async {
      // Inyectar en SharedPreferences una operación histórica ambigua sin canonical_key
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('verbum_sync_queue_v2_uid_alice', [
        jsonEncode({
          'id': 'op_legacy_ambig_1',
          'uid': 'uid_alice',
          'entity_type': 'highlight',
          'entity_id': 'hl_v_2001001',
          'operation': 'upsert',
          'payload': {
            'versiculo_id': 2001001,
            'color': '#FFEB3B',
            'fecha_creacion': now.toIso8601String(),
          },
          'retry_count': 0,
          'is_dead_letter': false,
          'created_at': now.toIso8601String(),
          'updated_at': now.toIso8601String(),
        }),
      ]);

      // Además encolar una operación válida con canonicalKey
      await queue.enqueue(
        uid: 'uid_alice',
        entityType: 'highlight',
        entityId: 'hl_RVR09_19_101_1',
        canonicalKey: 'RVR09:19:101:1',
        operation: 'upsert',
        payload: {
          'versiculo_id': 2001001,
          'canonical_key': 'RVR09:19:101:1',
          'color': '#2196F3',
          'fecha_creacion': now.toIso8601String(),
        },
      );

      final executedIds = <String>[];
      final processed = await queue.flush((op) async {
        executedIds.add(op.entityId);
      }, uid: 'uid_alice');

      expect(processed, equals(1));
      expect(executedIds, equals(['hl_RVR09_19_101_1']));

      // La operación histórica ambigua permanece intacta y marcada sin haberse ejecutado
      final remaining = await queue.loadQueue(uid: 'uid_alice');
      expect(remaining.length, equals(1));
      expect(remaining.first.entityId, equals('hl_v_2001001'));
      expect(remaining.first.isAmbiguousLegacy, isTrue);
      expect(remaining.first.requiresManualReview, isTrue);
      expect(remaining.first.retryCount, equals(0));
      expect(queue.state.value.ambiguousCount, equals(1));

      // retryDeadLetters tampoco reactiva operaciones ambiguas
      expect(await queue.retryDeadLetters(uid: 'uid_alice'), equals(0));
    });

    test('Persistencia de cola, dead-letter, reconexión y aislamiento entre usuarios', () async {
      await queue.enqueue(
        uid: 'uid_alice',
        entityType: 'note',
        entityId: 'note_alice_1',
        canonicalKey: 'RVR09:19:101:1',
        operation: 'upsert',
        payload: {
          'versiculo_id': 2001001,
          'canonical_key': 'RVR09:19:101:1',
          'contenido': 'Nota offline de Alice',
        },
      );
      await queue.enqueue(
        uid: 'uid_bob',
        entityType: 'highlight',
        entityId: 'hl_RVR09_20_1_1',
        canonicalKey: 'RVR09:20:1:1',
        operation: 'upsert',
        payload: {
          'versiculo_id': 2001001,
          'canonical_key': 'RVR09:20:1:1',
          'color': '#4CAF50',
        },
      );

      // Aislamiento estricto entre Alice y Bob
      expect((await queue.loadQueue(uid: 'uid_alice')).length, equals(1));
      expect((await queue.loadQueue(uid: 'uid_bob')).length, equals(1));

      // Simular maxRetries fallos en Alice -> pasa a dead-letter sin perderse ni afectar a Bob
      for (int i = 0; i < SyncQueueService.maxRetries; i++) {
        await queue.flush((_) async {
          throw const SocketException('Sin conexión');
        }, uid: 'uid_alice');
      }

      final aliceAfterFail = await queue.loadQueue(uid: 'uid_alice');
      expect(aliceAfterFail.length, equals(1));
      expect(aliceAfterFail.first.isDeadLetter, isTrue);
      expect(aliceAfterFail.first.entityId, equals('note_alice_1'));
      expect(aliceAfterFail.first.canonicalKey, equals('RVR09:19:101:1'));

      // Bob sigue intacto y pendiente
      final bobBefore = await queue.loadQueue(uid: 'uid_bob');
      expect(bobBefore.first.isDeadLetter, isFalse);

      // Reconexión: reactivar dead-letters de Alice y ejecutar flush
      final reactivated = await queue.retryDeadLetters(uid: 'uid_alice');
      expect(reactivated, equals(1));

      final syncedAlice = <SyncOperation>[];
      final processedAlice = await queue.flush((op) async {
        syncedAlice.add(op);
      }, uid: 'uid_alice');

      expect(processedAlice, equals(1));
      expect(syncedAlice.length, equals(1));
      expect(syncedAlice.first.entityId, equals('note_alice_1'));
      expect(syncedAlice.first.canonicalKey, equals('RVR09:19:101:1'));
      expect(await queue.loadQueue(uid: 'uid_alice'), isEmpty);

      // La cola de Bob no se vio afectada por el flush de Alice
      expect((await queue.loadQueue(uid: 'uid_bob')).length, equals(1));
    });
  });

  group('SyncQueueService - Reconexión contra Firebase Emulator demo-verbum (localhost:8085)', () {
    test('Flush de cola pendiente sincroniza nota y subrayado canónicos en Firestore Emulator demo-verbum', () async {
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

        const testUid = 'uid_queue_test_284c1d4b';
        const baseUrl =
            'http://127.0.0.1:8085/v1/projects/demo-verbum/databases/(default)/documents';
        await queue.clear(uid: testUid);

        await queue.enqueue(
          uid: testUid,
          entityType: 'highlight',
          entityId: 'hl_RVR09_19_101_1',
          canonicalKey: 'RVR09:19:101:1',
          operation: 'upsert',
          payload: {
            'versiculo_id': 2001001,
            'canonical_key': 'RVR09:19:101:1',
            'edition_code': 'RVR09',
            'schema_version': 2,
            'color': '#FFEB3B',
          },
        );
        await queue.enqueue(
          uid: testUid,
          entityType: 'note',
          entityId: 'note_emu_stable_1',
          canonicalKey: 'RVR09:20:1:1',
          operation: 'upsert',
          payload: {
            'versiculo_id': 2001001,
            'canonical_key': 'RVR09:20:1:1',
            'edition_code': 'RVR09',
            'schema_version': 2,
            'contenido': 'Nota sincronizada tras reconexión',
          },
        );

        try {
          final processed = await queue.flush((op) async {
            final col = op.entityType == 'highlight' ? 'highlights' : 'notes';
            final uri = Uri.parse('$baseUrl/users/${op.uid}/$col/${op.entityId}');
            final fields = <String, dynamic>{};
            op.payload.forEach((k, v) {
              if (v == null) return;
              if (v is int) {
                fields[k] = {'integerValue': v.toString()};
              } else {
                fields[k] = {'stringValue': v.toString()};
              }
            });
            final req = await httpClient.patchUrl(uri);
            req.headers.set('Authorization', 'Bearer owner');
            req.headers.contentType = ContentType.json;
            req.write(jsonEncode({'fields': fields}));
            final res = await req.close();
            final body = await utf8.decoder.bind(res).join();
            if (res.statusCode < 200 || res.statusCode >= 300) {
              throw HttpException('Emulator sync failed (${res.statusCode}): $body', uri: uri);
            }
          }, uid: testUid);

          expect(processed, equals(2));
          expect(await queue.loadQueue(uid: testUid), isEmpty);
        } finally {
          for (final path in [
            'highlights/hl_RVR09_19_101_1',
            'notes/note_emu_stable_1',
          ]) {
            try {
              final delReq = await httpClient.deleteUrl(
                Uri.parse('$baseUrl/users/$testUid/$path'),
              );
              delReq.headers.set('Authorization', 'Bearer owner');
              final delRes = await delReq.close();
              await delRes.drain<void>();
            } catch (_) {}
          }
          await queue.clear(uid: testUid);
          httpClient.close(force: true);
        }
      }, _RealHttpOverrides());
    });
  });
}
