import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:verbum/core/services/firestore_sync_service.dart';
import 'package:verbum/core/services/offline_sync_coordinator.dart';
import 'package:verbum/core/services/sync_queue_service.dart';
import 'package:verbum/core/utils/verse_identity.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final queue = SyncQueueService.instance;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('R8 - Resiliencia de reconexión, corte temprano y reintentos diferidos', () {
    test('Interrumpe el ciclo ante TimeoutException y SocketException sin consumir reintentos de operaciones restantes', () async {
      const uid = 'uid_r8_early_stop';
      for (int i = 1; i <= 4; i++) {
        await queue.enqueue(
          uid: uid,
          entityType: 'note',
          entityId: 'note_r8_$i',
          canonicalKey: 'RVR09:19:23:$i',
          operation: 'upsert',
          payload: {'contenido': 'Nota $i'},
        );
      }

      final executedOnTimeout = <String>[];
      await queue.flush((op) async {
        executedOnTimeout.add(op.entityId);
        throw TimeoutException('Simulated 10s timeout');
      }, uid: uid);

      // Solo se intentó la primera operación; las otras 3 conservan retryCount == 0
      expect(executedOnTimeout, equals(['note_r8_1']));
      var stateAfterTimeout = await queue.loadQueue(uid: uid);
      expect(stateAfterTimeout[0].retryCount, equals(1));
      expect(stateAfterTimeout[1].retryCount, equals(0));
      expect(stateAfterTimeout[2].retryCount, equals(0));
      expect(stateAfterTimeout[3].retryCount, equals(0));

      // Repetir con SocketException -> también interrumpe de inmediato
      final executedOnSocket = <String>[];
      await queue.flush((op) async {
        executedOnSocket.add(op.entityId);
        throw const SocketException('Simulated offline');
      }, uid: uid);

      expect(executedOnSocket, equals(['note_r8_1']));
      final stateAfterSocket = await queue.loadQueue(uid: uid);
      expect(stateAfterSocket[0].retryCount, equals(2));
      expect(stateAfterSocket[1].retryCount, equals(0));
      expect(stateAfterSocket[2].retryCount, equals(0));
      expect(stateAfterSocket[3].retryCount, equals(0));
    });

    test('Conserva evento online durante flush activo y resincroniza al liberar sin duplicar ni perder revisiones', () async {
      const uid = 'uid_r8_resync_inflight';
      final sal23v4 = VerseIdentity(
        editionCode: 'RVR09',
        libroId: 19,
        capitulo: 23,
        versiculo: 4,
      );

      await queue.enqueue(
        uid: uid,
        entityType: 'note',
        entityId: 'note_r8_live',
        canonicalKey: sal23v4.canonicalKey,
        operation: 'upsert',
        payload: {'contenido': 'Versión 1'},
      );

      final firstFlushStarted = Completer<void>();
      final firstFlushGate = Completer<void>();
      final secondFlushDone = Completer<void>();
      final written = <String>[];
      int flushCalls = 0;

      final sync = FirestoreSyncService.forTesting(
        uidProvider: () => uid,
        docWriter: (_, _, _, payload) async {
          final text = payload['contenido'] as String? ?? '';
          written.add(text);
          if (!firstFlushStarted.isCompleted) {
            firstFlushStarted.complete();
            await firstFlushGate.future;
          }
        },
        queue: queue,
      );

      final authCtrl = StreamController<String?>.broadcast();
      final connCtrl = StreamController<bool>.broadcast();
      final coordinator = OfflineSyncCoordinator.forTesting(
        authUidStream: authCtrl.stream,
        connectivityStream: connCtrl.stream,
        debounceDuration: const Duration(milliseconds: 10),
        deferredRetryDelays: const [
          Duration(milliseconds: 30),
          Duration(milliseconds: 60),
        ],
        hasPendingEligible: (u) async {
          final ops = await queue.loadQueue(uid: u);
          return ops.any((o) => !o.isDeadLetter && !o.requiresManualReview);
        },
        onFlush: (_) async {
          flushCalls++;
          final count = await sync.flushPendingOperations();
          if (flushCalls >= 2 && !secondFlushDone.isCompleted) {
            secondFlushDone.complete();
          }
          return count;
        },
      );
      coordinator.start();
      addTearDown(() async {
        await coordinator.stop();
        await authCtrl.close();
        await connCtrl.close();
      });

      // 1. Iniciar sesión dispara flush #1 (queda en vuelo en firstFlushGate)
      authCtrl.add(uid);
      await firstFlushStarted.future.timeout(const Duration(seconds: 2));
      expect(flushCalls, equals(1));

      // 2. Mientras flush #1 está activo, llega edición concurrente (rev 2) + evento online
      await queue.enqueue(
        uid: uid,
        entityType: 'note',
        entityId: 'note_r8_live',
        canonicalKey: sal23v4.canonicalKey,
        operation: 'upsert',
        payload: {'contenido': 'Versión 2 editada en vuelo'},
      );
      connCtrl.add(true);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      // No se ejecutó en paralelo
      expect(flushCalls, equals(1));

      // 3. Liberar flush #1 -> el evento online conservado dispara automáticamente flush #2
      firstFlushGate.complete();
      await secondFlushDone.future.timeout(const Duration(seconds: 2));
      await Future<void>.delayed(const Duration(milliseconds: 40));

      expect(flushCalls, equals(2));
      expect(written, equals(['Versión 1', 'Versión 2 editada en vuelo']));
      expect(await queue.loadQueue(uid: uid), isEmpty);
    });

    test('Ejecuta exactamente dos reintentos diferidos (3s y 8s por defecto), respeta dead-letter y evita ciclos infinitos', () async {
      // Verificar constantes de backoff por defecto exactas: 3s y 8s
      expect(
        OfflineSyncCoordinator.defaultDeferredRetryDelays,
        equals(const [Duration(seconds: 3), Duration(seconds: 8)]),
      );

      const uid = 'uid_r8_deferred_cap';
      final authCtrl = StreamController<String?>.broadcast();
      final connCtrl = StreamController<bool>.broadcast();
      int attempts = 0;
      bool hasEligible = true;

      final coordinator = OfflineSyncCoordinator.forTesting(
        authUidStream: authCtrl.stream,
        connectivityStream: connCtrl.stream,
        debounceDuration: const Duration(milliseconds: 10),
        deferredRetryDelays: const [
          Duration(milliseconds: 25),
          Duration(milliseconds: 50),
        ],
        hasPendingEligible: (_) async => hasEligible,
        onFlush: (_) async {
          attempts++;
          return 0; // Simula fallo persistente / backoff del SDK
        },
      );
      coordinator.start();
      addTearDown(() async {
        await coordinator.stop();
        await authCtrl.close();
        await connCtrl.close();
      });

      authCtrl.add(uid);
      // Esperar suficiente para 1 inicial + 2 reintentos diferidos + margen extra
      await Future<void>.delayed(const Duration(milliseconds: 220));
      // 1 intento inicial + exactamente 2 reintentos diferidos = 3 (cero ciclos infinitos)
      expect(attempts, equals(3));

      // Si solo quedan dead-letter (hasEligible == false), un nuevo online hace 1 pase y 0 reintentos diferidos
      hasEligible = false;
      attempts = 0;
      connCtrl.add(true);
      await Future<void>.delayed(const Duration(milliseconds: 160));
      expect(attempts, equals(1));
    });

    test('Cancela reintentos diferidos al desconectar, cerrar sesión o cambiar de UID (aislamiento estricto)', () async {
      final authCtrl = StreamController<String?>.broadcast();
      final connCtrl = StreamController<bool>.broadcast();
      final flushedUids = <String>[];

      final coordinator = OfflineSyncCoordinator.forTesting(
        authUidStream: authCtrl.stream,
        connectivityStream: connCtrl.stream,
        debounceDuration: const Duration(milliseconds: 10),
        deferredRetryDelays: const [
          Duration(milliseconds: 60),
          Duration(milliseconds: 120),
        ],
        hasPendingEligible: (_) async => true,
        onFlush: (uid) async {
          flushedUids.add(uid);
          return 0;
        },
      );
      coordinator.start();
      addTearDown(() async {
        await coordinator.stop();
        await authCtrl.close();
        await connCtrl.close();
      });

      // 1. Login uid_a -> flush inicial, luego offline antes de los 60ms cancela el reintento diferido
      authCtrl.add('uid_a');
      await Future<void>.delayed(const Duration(milliseconds: 25));
      expect(flushedUids, equals(['uid_a']));
      connCtrl.add(false);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(flushedUids, equals(['uid_a']));

      // 2. Online -> flush inicial, luego logout (null) cancela el reintento diferido
      connCtrl.add(true);
      await Future<void>.delayed(const Duration(milliseconds: 25));
      expect(flushedUids, equals(['uid_a', 'uid_a']));
      authCtrl.add(null);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(flushedUids, equals(['uid_a', 'uid_a']));

      // 3. Login uid_a y cambio rápido a uid_b -> cancela reintentos de uid_a y solo sincroniza uid_b
      flushedUids.clear();
      authCtrl.add('uid_a');
      await Future<void>.delayed(const Duration(milliseconds: 25));
      authCtrl.add('uid_b');
      await Future<void>.delayed(const Duration(milliseconds: 40));
      // Cancelar para cerrar limpio
      authCtrl.add(null);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(flushedUids, equals(['uid_a', 'uid_b']));
    });
  });
}
