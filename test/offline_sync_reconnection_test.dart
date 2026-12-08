import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:verbum/core/services/firestore_sync_service.dart';
import 'package:verbum/core/services/offline_sync_coordinator.dart';
import 'package:verbum/core/services/sync_queue_service.dart';
import 'package:verbum/core/utils/verse_identity.dart';

class _RealHttpOverrides extends HttpOverrides {}

Map<String, dynamic> _encodeFirestoreValue(dynamic v) {
  if (v is int) return {'integerValue': v.toString()};
  if (v is bool) return {'booleanValue': v};
  return {'stringValue': v.toString()};
}

dynamic _decodeFirestoreValue(Map<String, dynamic> m) {
  if (m.containsKey('integerValue')) {
    return int.parse(m['integerValue'].toString());
  }
  if (m.containsKey('booleanValue')) {
    return m['booleanValue'] as bool;
  }
  if (m.containsKey('stringValue')) {
    return m['stringValue'] as String;
  }
  return null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('R3 - OfflineSyncCoordinator: login, reconexión, anti-duplicación y logout', () {
    test('Dispara flush al iniciar sesión y al recuperar conectividad sin duplicar', () async {
      final authCtrl = StreamController<String?>.broadcast();
      final connCtrl = StreamController<bool>.broadcast();
      final flushedUids = <String>[];
      Completer<void>? slowFlushGate;

      var now = DateTime.utc(2026, 4, 10, 12, 0, 0);
      final coordinator = OfflineSyncCoordinator.forTesting(
        authUidStream: authCtrl.stream,
        connectivityStream: connCtrl.stream,
        debounceDuration: const Duration(milliseconds: 15),
        cooldownDuration: const Duration(seconds: 5),
        clock: () => now,
        onFlush: (uid) async {
          flushedUids.add(uid);
          final gate = slowFlushGate;
          if (gate != null && !gate.isCompleted) {
            await gate.future;
          }
          return 1;
        },
      );

      coordinator.start();
      addTearDown(() async {
        await coordinator.stop();
        await authCtrl.close();
        await connCtrl.close();
      });

      // Sin sesión, un evento online no dispara nada
      connCtrl.add(true);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(flushedUids, isEmpty);

      // 1. Iniciar sesión con uid_a -> dispara 1 flush
      authCtrl.add('uid_a');
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(flushedUids, equals(['uid_a']));

      // 2. Ráfaga rápida de eventos online mientras hay un flush en vuelo -> 1 solo flush
      slowFlushGate = Completer<void>();
      connCtrl.add(false);
      connCtrl.add(true);
      connCtrl.add(true);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(flushedUids, equals(['uid_a', 'uid_a']));

      // Otro evento online mientras el flush sigue en curso NO lanza duplicado en paralelo
      connCtrl.add(true);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(flushedUids, equals(['uid_a', 'uid_a']));

      // R8: al liberar el flush en curso, el evento online recibido durante el vuelo
      // dispara automáticamente la resincronización pendiente (3er flush).
      slowFlushGate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(flushedUids, equals(['uid_a', 'uid_a', 'uid_a']));

      // 3. App resumed dentro de la ventana de cooldown NO crea bucle
      now = now.add(const Duration(seconds: 2));
      coordinator.notifyAppResumed();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(flushedUids, equals(['uid_a', 'uid_a', 'uid_a']));

      // 4. App resumed tras superar el cooldown sí vuelve a sincronizar
      now = now.add(const Duration(seconds: 6));
      coordinator.notifyAppResumed();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(flushedUids, equals(['uid_a', 'uid_a', 'uid_a', 'uid_a']));
    });

    test('Respeta UID activo y cancela nuevas sincronizaciones al cerrar sesión o cambiar cuenta', () async {
      final authCtrl = StreamController<String?>.broadcast();
      final connCtrl = StreamController<bool>.broadcast();
      final flushedUids = <String>[];

      final coordinator = OfflineSyncCoordinator.forTesting(
        authUidStream: authCtrl.stream,
        connectivityStream: connCtrl.stream,
        debounceDuration: const Duration(milliseconds: 35),
        onFlush: (uid) async {
          flushedUids.add(uid);
          return 1;
        },
      );

      coordinator.start();
      addTearDown(() async {
        await coordinator.stop();
        await authCtrl.close();
        await connCtrl.close();
      });

      // Login uid_a seguido inmediatamente de logout antes del debounce -> cancelado
      authCtrl.add('uid_a');
      await Future<void>.delayed(const Duration(milliseconds: 5));
      authCtrl.add(null);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(flushedUids, isEmpty);
      expect(coordinator.activeUid, isNull);

      // Reconexión con sesión cerrada no dispara nada
      connCtrl.add(true);
      coordinator.notifyAppResumed();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(flushedUids, isEmpty);

      // Cambio rápido de uid_a a uid_b -> solo sincroniza uid_b
      authCtrl.add('uid_a');
      await Future<void>.delayed(const Duration(milliseconds: 5));
      authCtrl.add('uid_b');
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(flushedUids, equals(['uid_b']));
    });
  });

  group('R3 - Sincronización automática en lecturas de notas y subrayados (sin Relicario)', () {
    test('Leer notas o subrayados vacía operaciones pendientes sin depender de getSavedPassages y sin bucles offline', () async {
      const uid = 'uid_r3_reads';
      final remoteStore = <String, Map<String, dynamic>>{};
      bool isOnline = false;

      final sync = FirestoreSyncService.forTesting(
        uidProvider: () => uid,
        docWriter: (reqUid, col, docId, payload) async {
          if (!isOnline) {
            throw const SocketException('Offline write');
          }
          remoteStore['$reqUid/$col/$docId'] = Map<String, dynamic>.from(payload);
        },
        collectionReader: (reqUid, col) async {
          if (!isOnline) {
            throw const SocketException('Offline read');
          }
          final prefix = '$reqUid/$col/';
          return remoteStore.entries
              .where((e) => e.key.startsWith(prefix))
              .map((e) => Map<String, dynamic>.from(e.value))
              .toList();
        },
        queue: SyncQueueService.instance,
      );

      final sal101 = VerseIdentity(
        editionCode: 'RVR09',
        libroId: 19,
        capitulo: 101,
        versiculo: 1,
      );
      final pr1v7 = VerseIdentity(
        editionCode: 'RVR09',
        libroId: 20,
        capitulo: 1,
        versiculo: 7,
      );

      // 1. Crear subrayado y nota offline -> se encolan
      await sync.addHighlight(
        {
          'color': 'gold',
          'fecha_creacion': '2026-04-10T10:00:00.000Z',
        },
        identity: sal101,
      );
      await sync.addNote(
        {
          'contenido': 'Nota creada offline en Proverbios 1:7',
          'fecha_creacion': '2026-04-10T10:01:00.000Z',
        },
        identity: pr1v7,
      );

      final queuedBefore = await SyncQueueService.instance.loadQueue(uid: uid);
      expect(queuedBefore.length, equals(2));

      // 2. Varias lecturas seguidas mientras sigue offline NO crean bucle de reintentos
      await sync.getHighlights(libroId: 19, capitulo: 101);
      await sync.getNotes();
      await sync.getNotesByCanonicalKey(pr1v7.canonicalKey);
      await sync.getHighlightByCanonicalKey(sal101.canonicalKey);

      final afterOfflineReads =
          await SyncQueueService.instance.loadQueue(uid: uid);
      expect(afterOfflineReads.length, equals(2));
      // Gracias al cooldown y al corte temprano ante SocketException (R8),
      // solo la primera operación consumió 1 reintento y la segunda quedó en 0.
      expect(afterOfflineReads[0].retryCount, equals(1));
      expect(afterOfflineReads[1].retryCount, equals(0));
      for (final op in afterOfflineReads) {
        expect(op.isDeadLetter, isFalse);
      }

      // 3. Recuperar conectividad: una lectura con nueva instancia (o tras cooldown) vacía la cola
      isOnline = true;
      final syncAfterReconnect = FirestoreSyncService.forTesting(
        uidProvider: () => uid,
        docWriter: (reqUid, col, docId, payload) async {
          remoteStore['$reqUid/$col/$docId'] = Map<String, dynamic>.from(payload);
        },
        collectionReader: (reqUid, col) async {
          final prefix = '$reqUid/$col/';
          return remoteStore.entries
              .where((e) => e.key.startsWith(prefix))
              .map((e) => Map<String, dynamic>.from(e.value))
              .toList();
        },
        queue: SyncQueueService.instance,
      );

      // Leer notas (sin abrir Relicario / getSavedPassages) vacía tanto nota como subrayado
      final notes = await syncAfterReconnect.getNotes();
      expect(notes.length, equals(1));
      expect(notes.first.contenido, equals('Nota creada offline en Proverbios 1:7'));

      final pendingAfter = await SyncQueueService.instance.loadQueue(uid: uid);
      expect(pendingAfter, isEmpty);

      // Y el subrayado también quedó disponible al leer el capítulo
      final highlights =
          await syncAfterReconnect.getHighlights(libroId: 19, capitulo: 101);
      expect(highlights.length, equals(1));
      expect(highlights.first.canonicalKey, equals(sal101.canonicalKey));
    });
  });

  group('Integración Emulator demo-verbum (R3) - Reconexión automática y vaciamiento', () {
    test('Vacía nota y subrayado pendientes en demo-verbum al disparar evento online', () async {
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
        final testUid =
            'test_r3_reconn_${DateTime.now().millisecondsSinceEpoch}';
        final baseUrl =
            'http://127.0.0.1:8085/v1/projects/$projectId/databases/(default)/documents';
        bool isOnline = false;

        Future<void> emulatorWrite(
          String uid,
          String collection,
          String docId,
          Map<String, dynamic> payload,
        ) async {
          if (!isOnline) {
            throw const SocketException('Simulated offline before reconnect');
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

        Future<List<Map<String, dynamic>>> emulatorRead(
          String uid,
          String collection,
        ) async {
          final uri = Uri.parse('$baseUrl/users/$uid/$collection');
          final req = await httpClient.getUrl(uri);
          req.headers.set('Authorization', 'Bearer owner');
          final res = await req.close();
          final body = await utf8.decodeStream(res);
          if (res.statusCode == 404) return [];
          final decoded = jsonDecode(body) as Map<String, dynamic>;
          final docs = (decoded['documents'] as List<dynamic>?) ?? const [];
          return docs.map((raw) {
            final doc = raw as Map<String, dynamic>;
            final fields =
                (doc['fields'] as Map<String, dynamic>?) ?? const {};
            final out = <String, dynamic>{};
            fields.forEach((k, v) {
              out[k] = _decodeFirestoreValue(v as Map<String, dynamic>);
            });
            return out;
          }).toList();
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

        final sync = FirestoreSyncService.forTesting(
          uidProvider: () => testUid,
          docWriter: emulatorWrite,
          collectionReader: emulatorRead,
          queue: SyncQueueService.instance,
        );

        final identity = VerseIdentity(
          editionCode: 'RVR09',
          libroId: 19,
          capitulo: 23,
          versiculo: 1,
        );

        // 1. Escrituras offline -> se encolan en SyncQueueService
        final hlId = await sync.addHighlight(
          {
            'color': 'blue',
            'fecha_creacion': '2026-04-10T12:00:00.000Z',
          },
          identity: identity,
        );
        final noteId = await sync.addNote(
          {
            'contenido': 'Nota R3 reconexión demo-verbum',
            'fecha_creacion': '2026-04-10T12:00:01.000Z',
          },
          identity: identity,
        );

        expect(
          (await SyncQueueService.instance.loadQueue(uid: testUid)).length,
          equals(2),
        );

        // 2. Coordinador escucha auth y conectividad
        final authCtrl = StreamController<String?>.broadcast();
        final connCtrl = StreamController<bool>.broadcast();
        final flushedDone = Completer<int>();

        final coordinator = OfflineSyncCoordinator.forTesting(
          authUidStream: authCtrl.stream,
          connectivityStream: connCtrl.stream,
          debounceDuration: const Duration(milliseconds: 15),
          onFlush: (_) async {
            final count = await sync.flushPendingOperations();
            if (count > 0 && !flushedDone.isCompleted) {
              flushedDone.complete(count);
            }
            return count;
          },
        );
        coordinator.start();

        try {
          // Sesión activa mientras aún está offline
          authCtrl.add(testUid);
          await Future<void>.delayed(const Duration(milliseconds: 40));
          expect(flushedDone.isCompleted, isFalse);

          // 3. Recuperar conectividad -> el coordinador vacía la cola contra demo-verbum
          isOnline = true;
          connCtrl.add(true);

          final syncedCount =
              await flushedDone.future.timeout(const Duration(seconds: 5));
          expect(syncedCount, equals(2));

          // Cola completamente vacía
          expect(
            await SyncQueueService.instance.loadQueue(uid: testUid),
            isEmpty,
          );

          // Verificar documentos reales persistidos en demo-verbum
          final remoteNotes = await emulatorRead(testUid, 'notes');
          final remoteHighlights = await emulatorRead(testUid, 'highlights');
          expect(remoteNotes.map((d) => d['remote_id']), contains(noteId));
          expect(remoteHighlights.map((d) => d['remote_id']), contains(hlId));
        } finally {
          await coordinator.stop();
          await authCtrl.close();
          await connCtrl.close();
          await emulatorDeleteDoc('notes', noteId);
          await emulatorDeleteDoc('highlights', hlId);
          httpClient.close(force: true);
        }
      }, _RealHttpOverrides());
    });
  });
}
