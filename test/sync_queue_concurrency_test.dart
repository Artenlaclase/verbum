import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:verbum/core/services/sync_queue_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('SyncQueueService (R1) - Concurrencia enqueue/flush, revisiones y aislamiento por UID', () {
    test('Nuevas operaciones encoladas durante un flush lento no se bloquean ni se pierden', () async {
      final queue = SyncQueueService.instance;
      const uid = 'uid_r1_new_ops';

      await queue.enqueue(
        uid: uid,
        entityType: 'note',
        entityId: 'note_1',
        canonicalKey: 'RVR09:19:101:7',
        operation: 'upsert',
        payload: {'contenido': 'Primera nota'},
      );

      final networkStarted = Completer<void>();
      final releaseNetwork = Completer<void>();
      final syncedIds = <String>[];

      final flushFuture = queue.flush((op) async {
        if (!networkStarted.isCompleted) networkStarted.complete();
        await releaseNetwork.future;
        syncedIds.add(op.entityId);
      }, uid: uid);

      await networkStarted.future;

      // Mientras la llamada de red está en vuelo, encolar nuevas operaciones debe completarse
      // de inmediato sin bloquearse por la red ni perderse al cerrar el flush.
      await queue.enqueue(
        uid: uid,
        entityType: 'highlight',
        entityId: 'hl_RVR09_20_1_1',
        canonicalKey: 'RVR09:20:1:1',
        operation: 'upsert',
        payload: {'color': '#A5D6A7'},
      );
      await queue.enqueue(
        uid: uid,
        entityType: 'passage',
        entityId: 'psg_sal23',
        canonicalKey: 'RVR09:19:23:1',
        operation: 'upsert',
        payload: {
          'verse_keys': ['RVR09:19:23:1', 'RVR09:19:23:2', 'RVR09:19:23:4'],
        },
      );

      releaseNetwork.complete();
      final count1 = await flushFuture;
      expect(count1, equals(1));
      expect(syncedIds, equals(['note_1']));

      // Persistencia tras reinicio: las 2 operaciones nuevas siguen intactas en SharedPreferences
      final remaining = await queue.loadQueue(uid: uid);
      expect(
        remaining.map((o) => o.entityId).toList(),
        equals(['hl_RVR09_20_1_1', 'psg_sal23']),
      );

      // Segundo flush sincroniza las 2 restantes
      final count2 = await queue.flush((op) async {
        syncedIds.add(op.entityId);
      }, uid: uid);
      expect(count2, equals(2));
      expect(await queue.loadQueue(uid: uid), isEmpty);
    });

    test('Editar el mismo registro durante un flush exitoso conserva la revisión 2 para el siguiente ciclo', () async {
      final queue = SyncQueueService.instance;
      const uid = 'uid_r1_edit_same';

      await queue.enqueue(
        uid: uid,
        entityType: 'note',
        entityId: 'note_same',
        canonicalKey: 'RVR09:19:101:7',
        operation: 'upsert',
        payload: {'contenido': 'Versión 1'},
      );

      final started = Completer<void>();
      final release = Completer<void>();
      final sentContents = <String>[];

      final flushFuture = queue.flush((op) async {
        if (!started.isCompleted) started.complete();
        await release.future;
        sentContents.add(op.payload['contenido'] as String);
      }, uid: uid);

      await started.future;

      // Editar el mismo registro mientras se envía la revisión 1
      await queue.enqueue(
        uid: uid,
        entityType: 'note',
        entityId: 'note_same',
        canonicalKey: 'RVR09:19:101:7',
        operation: 'upsert',
        payload: {'contenido': 'Versión 2 editada'},
      );

      release.complete();
      expect(await flushFuture, equals(1));
      expect(sentContents, equals(['Versión 1']));

      // La revisión 2 NO fue eliminada por el flush de la revisión 1
      final afterFirstFlush = await queue.loadQueue(uid: uid);
      expect(afterFirstFlush.length, equals(1));
      expect(afterFirstFlush.first.revision, equals(2));
      expect(afterFirstFlush.first.payload['contenido'], equals('Versión 2 editada'));

      // Segundo flush envía la revisión 2 y deja la cola vacía
      expect(
        await queue.flush((op) async {
          sentContents.add(op.payload['contenido'] as String);
        }, uid: uid),
        equals(1),
      );
      expect(sentContents, equals(['Versión 1', 'Versión 2 editada']));
      expect(await queue.loadQueue(uid: uid), isEmpty);
    });

    test('Fallo durante flush imputa reintento solo a la revisión sin cambios y preserva una edición concurrente limpia', () async {
      final queue = SyncQueueService.instance;
      const uid = 'uid_r1_fail_retry';

      await queue.enqueue(
        uid: uid,
        entityType: 'note',
        entityId: 'note_edited_during_fail',
        canonicalKey: 'RVR09:19:101:7',
        operation: 'upsert',
        payload: {'contenido': 'Rev 1 que falla'},
      );
      await queue.enqueue(
        uid: uid,
        entityType: 'note',
        entityId: 'note_unchanged_fail',
        canonicalKey: 'RVR09:20:1:7',
        operation: 'upsert',
        payload: {'contenido': 'Sin cambios'},
      );

      final firstStarted = Completer<void>();
      final releaseFirst = Completer<void>();

      final flushFuture = queue.flush((op) async {
        if (op.entityId == 'note_edited_during_fail') {
          if (!firstStarted.isCompleted) firstStarted.complete();
          await releaseFirst.future;
        }
        throw Exception('Error de red simulado');
      }, uid: uid);

      await firstStarted.future;

      // Editar note_edited_during_fail mientras falla su rev 1
      await queue.enqueue(
        uid: uid,
        entityType: 'note',
        entityId: 'note_edited_during_fail',
        canonicalKey: 'RVR09:19:101:7',
        operation: 'upsert',
        payload: {'contenido': 'Rev 2 fresca'},
      );

      releaseFirst.complete();
      expect(await flushFuture, equals(0));

      final afterFail = await queue.loadQueue(uid: uid);
      final editedOp = afterFail.firstWhere((o) => o.entityId == 'note_edited_during_fail');
      final unchangedOp = afterFail.firstWhere((o) => o.entityId == 'note_unchanged_fail');

      expect(editedOp.revision, equals(2));
      expect(editedOp.retryCount, equals(0));
      expect(editedOp.payload['contenido'], equals('Rev 2 fresca'));

      expect(unchangedOp.revision, equals(1));
      expect(unchangedOp.retryCount, equals(1));
    });

    test('Impide flush simultáneos para el mismo UID, permite flush paralelo de otro UID y serializa enqueues paralelos', () async {
      final queue = SyncQueueService.instance;
      const uidA = 'uid_r1_a';
      const uidB = 'uid_r1_b';

      // Múltiples enqueues concurrentes para uidA se serializan sin perder ninguno
      await Future.wait([
        for (int i = 1; i <= 5; i++)
          queue.enqueue(
            uid: uidA,
            entityType: 'note',
            entityId: 'note_a_$i',
            canonicalKey: 'RVR09:19:101:7',
            operation: 'upsert',
            payload: {'contenido': 'Nota $i'},
          ),
      ]);
      expect((await queue.loadQueue(uid: uidA)).length, equals(5));

      await queue.enqueue(
        uid: uidB,
        entityType: 'note',
        entityId: 'note_b_1',
        canonicalKey: 'RVR09:20:1:7',
        operation: 'upsert',
        payload: {'contenido': 'Nota de B'},
      );

      final aStarted = Completer<void>();
      final releaseA = Completer<void>();
      int aCalls = 0;

      final flushA1 = queue.flush((op) async {
        aCalls++;
        if (!aStarted.isCompleted) aStarted.complete();
        await releaseA.future;
      }, uid: uidA);

      await aStarted.future;

      // Segundo flush simultáneo para el MISMO uidA es bloqueado (retorna 0)
      final flushA2Result = await queue.flush((op) async {
        aCalls++;
      }, uid: uidA);
      expect(flushA2Result, equals(0));

      // Mientras uidA está en flush, uidB puede ejecutar su propio flush sin bloqueo
      int bCalls = 0;
      final flushBResult = await queue.flush((op) async {
        bCalls++;
      }, uid: uidB);
      expect(flushBResult, equals(1));
      expect(bCalls, equals(1));
      expect(await queue.loadQueue(uid: uidB), isEmpty);

      releaseA.complete();
      expect(await flushA1, equals(5));
      expect(aCalls, equals(5));
      expect(await queue.loadQueue(uid: uidA), isEmpty);
    });
  });
}
