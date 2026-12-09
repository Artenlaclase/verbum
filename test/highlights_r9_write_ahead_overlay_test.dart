import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:verbum/core/database/database_helper.dart';
import 'package:verbum/core/services/entitlement_service.dart';
import 'package:verbum/core/services/firestore_sync_service.dart';
import 'package:verbum/core/services/offline_sync_coordinator.dart';
import 'package:verbum/core/services/sync_queue_service.dart';
import 'package:verbum/core/utils/verse_identity.dart';
import 'package:verbum/features/profile/data/profile_repository.dart';

class _WebLikeDatabaseHelper implements DatabaseHelper {
  @override
  Future<Database?> get database async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ProfileRepository _buildRepo({
  required String uid,
  required FirestoreSyncService sync,
  Future<UserEntitlement> Function()? entitlementProvider,
  Duration entitlementTimeout = const Duration(milliseconds: 50),
}) {
  return ProfileRepository(
    dbHelper: _WebLikeDatabaseHelper(),
    isAuthenticatedOverride: true,
    uidOverride: uid,
    firestoreSyncService: sync,
    entitlementProvider:
        entitlementProvider ?? () async => UserEntitlement.caminoAbierto(),
    entitlementTimeout: entitlementTimeout,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final queue = SyncQueueService.instance;

  final sal23v1 = VerseIdentity(
    editionCode: 'RVR09',
    libroId: 19,
    capitulo: 23,
    versiculo: 1,
  );
  final sal23v2 = VerseIdentity(
    editionCode: 'RVR09',
    libroId: 19,
    capitulo: 23,
    versiculo: 2,
  );
  final sal23v4 = VerseIdentity(
    editionCode: 'RVR09',
    libroId: 19,
    capitulo: 23,
    versiculo: 4,
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('R9 - Subrayados: write-ahead durable, overlay, límites y cooldown', () {
    test(
      'Cierre inmediato antes de timeout: creación, cambio de color y eliminación encolan durablemente y actualizan sin esperar Firestore',
      () async {
        const uid = 'uid_r9_hl_immediate_close';
        final hangWrite = Completer<void>();
        final hangRead = Completer<List<Map<String, dynamic>>>();
        final hangDelete = Completer<void>();
        final hangEntitlement = Completer<UserEntitlement>();

        final sync = FirestoreSyncService.forTesting(
          uidProvider: () => uid,
          docWriter: (_, _, _, _) => hangWrite.future,
          collectionReader: (_, _) => hangRead.future,
          docDeleter: (_, _, _) => hangDelete.future,
          queue: queue,
        );
        addTearDown(sync.cancelCooldownTimers);

        final repo = _buildRepo(
          uid: uid,
          sync: sync,
          entitlementProvider: () => hangEntitlement.future,
          entitlementTimeout: const Duration(milliseconds: 50),
        );

        final sw = Stopwatch()..start();
        // 1. Crear dos subrayados con Firestore y entitlement colgados
        await repo.addHighlight(
          sal23v1.legacyNumericId,
          '#FFF59D',
          identity: sal23v1,
        );
        await repo.addHighlight(
          sal23v2.legacyNumericId,
          '#90CAF9',
          identity: sal23v2,
        );
        // 2. Cambiar color de Salmos 23:1 (debe deduplicar e incrementar revision)
        await repo.addHighlight(
          sal23v1.legacyNumericId,
          '#F48FB1',
          identity: sal23v1,
        );
        // 3. Eliminar Salmos 23:2
        await repo.removeHighlight(sal23v2);
        sw.stop();

        expect(sw.elapsedMilliseconds, lessThan(2000));

        // 4. Antes de cualquier timeout remoto (cierre inmediato), la cola durable
        //    conserva remote_id determinista, canonical_key, uid y revisiones
        final pending = await queue.loadQueue(uid: uid);
        final hlOps =
            pending.where((op) => op.entityType == 'highlight').toList();
        expect(hlOps.length, equals(2));

        final upsertOp = hlOps.firstWhere(
          (op) => op.entityId == sal23v1.remoteDocId('hl'),
        );
        expect(upsertOp.operation, equals('upsert'));
        expect(upsertOp.canonicalKey, equals(sal23v1.canonicalKey));
        expect(upsertOp.payload['uid'], equals(uid));
        expect(upsertOp.payload['color'], equals('#F48FB1'));
        expect(upsertOp.revision, greaterThanOrEqualTo(2));

        final deleteOp = hlOps.firstWhere(
          (op) => op.entityId == sal23v2.remoteDocId('hl'),
        );
        expect(deleteOp.operation, equals('delete'));
        expect(deleteOp.canonicalKey, equals(sal23v2.canonicalKey));
        expect(deleteOp.payload['uid'], equals(uid));

        // 5. Lectura reactiva inmediata sin esperar a Firestore
        final swRead = Stopwatch()..start();
        final visible = await repo.getHighlightsForChapter(19, 23);
        swRead.stop();
        expect(swRead.elapsedMilliseconds, lessThan(500));
        expect(visible.length, equals(1));
        expect(visible.first.canonicalKey, equals(sal23v1.canonicalKey));
        expect(visible.first.color, equals('#F48FB1'));
      },
    );

    test(
      'Cambiar de color en límite 10/10 no consume otra anotación tras hidratar caché local Web',
      () async {
        const uid = 'uid_r9_hl_color_limit';
        final nowIso = DateTime.now().toUtc().toIso8601String();

        // 9 notas + 1 subrayado remoto = 10/10 (caché Web inicialmente vacía)
        final remoteNotes = List.generate(
          9,
          (i) => <String, dynamic>{
            'uid': uid,
            'remote_id': 'note_limit_$i',
            'versiculo_id': 19001001 + i,
            'canonical_key': 'RVR09:19:1:${i + 1}',
            'edition_code': 'RVR09',
            'schema_version': 2,
            'libro_id': 19,
            'capitulo': 1,
            'versiculo': i + 1,
            'contenido': 'Nota $i',
            'fecha_creacion': nowIso,
            'fecha_modificacion': nowIso,
          },
        );
        final remoteHighlights = <Map<String, dynamic>>[
          {
            'uid': uid,
            'remote_id': sal23v1.remoteDocId('hl'),
            'perfil_id': 1,
            'versiculo_id': sal23v1.legacyNumericId,
            'canonical_key': sal23v1.canonicalKey,
            'edition_code': 'RVR09',
            'schema_version': 2,
            'libro_id': 19,
            'capitulo': 23,
            'versiculo': 1,
            'color': '#FFF59D',
            'fecha_creacion': nowIso,
            'updated_at': nowIso,
          },
        ];

        final sync = FirestoreSyncService.forTesting(
          uidProvider: () => uid,
          collectionReader: (_, col) async {
            if (col == 'notes') return remoteNotes;
            if (col == 'highlights') return remoteHighlights;
            return const [];
          },
          docWriter: (_, _, _, _) async {
            throw TimeoutException('Offline');
          },
          queue: queue,
        );
        addTearDown(sync.cancelCooldownTimers);

        final repo = _buildRepo(uid: uid, sync: sync);

        // 1. Leer capítulo hidrata la caché local Web de subrayados
        final initial = await repo.getHighlightsForChapter(19, 23);
        expect(initial.length, equals(1));
        expect(initial.first.color, equals('#FFF59D'));

        // 2. Cambiar color de Salmos 23:1 en 10/10 DEBE permitirse sin consumir otra anotación
        await repo.addHighlight(
          sal23v1.legacyNumericId,
          '#A5D6A7',
          identity: sal23v1,
        );
        final afterColorChange = await repo.getHighlightsForChapter(19, 23);
        expect(afterColorChange.length, equals(1));
        expect(afterColorChange.first.color, equals('#A5D6A7'));

        // 3. Crear un subrayado NUEVO en Salmos 23:4 SÍ debe ser rechazado por límite 10/10
        await expectLater(
          repo.addHighlight(
            sal23v4.legacyNumericId,
            '#90CAF9',
            identity: sal23v4,
          ),
          throwsA(isA<PlanLimitExceededException>()),
        );
      },
    );

    test(
      'Eliminación, recreación offline y reconexión vía OfflineSyncCoordinator R8 sin duplicados',
      () async {
        const uid = 'uid_r9_hl_recreate_reconnect';
        var isOnline = true;
        final nowIso = DateTime.now().toUtc().toIso8601String();

        final remoteHighlights = <String, Map<String, dynamic>>{
          sal23v1.remoteDocId('hl'): {
            'uid': uid,
            'remote_id': sal23v1.remoteDocId('hl'),
            'perfil_id': 1,
            'versiculo_id': sal23v1.legacyNumericId,
            'canonical_key': sal23v1.canonicalKey,
            'edition_code': 'RVR09',
            'schema_version': 2,
            'libro_id': 19,
            'capitulo': 23,
            'versiculo': 1,
            'color': '#FFF59D',
            'fecha_creacion': nowIso,
            'updated_at': nowIso,
          },
          sal23v2.remoteDocId('hl'): {
            'uid': uid,
            'remote_id': sal23v2.remoteDocId('hl'),
            'perfil_id': 1,
            'versiculo_id': sal23v2.legacyNumericId,
            'canonical_key': sal23v2.canonicalKey,
            'edition_code': 'RVR09',
            'schema_version': 2,
            'libro_id': 19,
            'capitulo': 23,
            'versiculo': 2,
            'color': '#90CAF9',
            'fecha_creacion': nowIso,
            'updated_at': nowIso,
          },
        };

        FirestoreSyncService buildSync() => FirestoreSyncService.forTesting(
              uidProvider: () => uid,
              collectionReader: (_, col) async {
                if (!isOnline) throw TimeoutException('Offline');
                if (col != 'highlights') return const [];
                return remoteHighlights.values
                    .map((m) => Map<String, dynamic>.from(m))
                    .toList();
              },
              docWriter: (_, col, docId, data) async {
                if (!isOnline) throw TimeoutException('Offline');
                if (col == 'highlights') {
                  remoteHighlights[docId] = Map<String, dynamic>.from(data);
                }
              },
              docDeleter: (_, col, docId) async {
                if (!isOnline) throw TimeoutException('Offline');
                if (col == 'highlights') {
                  remoteHighlights.remove(docId);
                }
              },
              queue: queue,
            );

        // Sesión 1: hidratar online
        final sync1 = buildSync();
        addTearDown(sync1.cancelCooldownTimers);
        final repo1 = _buildRepo(uid: uid, sync: sync1);
        expect((await repo1.getHighlightsForChapter(19, 23)).length, equals(2));

        // Pasar a offline: eliminar Salmos 23:2; eliminar y recrear Salmos 23:1 en verde
        isOnline = false;
        await repo1.removeHighlight(sal23v2);
        await repo1.removeHighlight(sal23v1);
        await Future<void>.delayed(const Duration(milliseconds: 15));
        await repo1.addHighlight(
          sal23v1.legacyNumericId,
          '#A5D6A7',
          identity: sal23v1,
        );

        // Overlay local refleja de inmediato solo Salmos 23:1 en verde
        final offlineVisible = await repo1.getHighlightsForChapter(19, 23);
        expect(offlineVisible.length, equals(1));
        expect(offlineVisible.first.canonicalKey, equals(sal23v1.canonicalKey));
        expect(offlineVisible.first.color, equals('#A5D6A7'));

        // Sesión 2 (reinicio) + reconexión vía OfflineSyncCoordinator R8
        isOnline = true;
        final sync2 = buildSync();
        addTearDown(sync2.cancelCooldownTimers);
        final repo2 = _buildRepo(uid: uid, sync: sync2);
        final authCtrl = StreamController<String?>.broadcast();
        final connCtrl = StreamController<bool>.broadcast();
        final flushDone = Completer<void>();

        final coordinator = OfflineSyncCoordinator.forTesting(
          authUidStream: authCtrl.stream,
          connectivityStream: connCtrl.stream,
          debounceDuration: const Duration(milliseconds: 10),
          deferredRetryDelays: const [
            Duration(milliseconds: 20),
            Duration(milliseconds: 40),
          ],
          hasPendingEligible: (u) async {
            final ops = await queue.loadQueue(uid: u);
            return ops.any((o) => !o.isDeadLetter && !o.requiresManualReview);
          },
          onFlush: (_) async {
            final count = await sync2.flushPendingOperations();
            if (!flushDone.isCompleted) flushDone.complete();
            return count;
          },
        );
        coordinator.start();
        addTearDown(() async {
          await coordinator.stop();
          await authCtrl.close();
          await connCtrl.close();
        });

        authCtrl.add(uid);
        connCtrl.add(true);
        await flushDone.future.timeout(const Duration(seconds: 2));
        await Future<void>.delayed(const Duration(milliseconds: 50));

        // Cola vacía, sin duplicados y estado remoto exacto
        expect(await queue.loadQueue(uid: uid), isEmpty);
        expect(remoteHighlights.length, equals(1));
        expect(
          remoteHighlights[sal23v1.remoteDocId('hl')]!['color'],
          equals('#A5D6A7'),
        );
        expect(remoteHighlights.containsKey(sal23v2.remoteDocId('hl')), isFalse);

        // Persistencia tras recarga
        final afterReload = await repo2.getHighlightsForChapter(19, 23);
        expect(afterReload.length, equals(1));
        expect(afterReload.first.canonicalKey, equals(sal23v1.canonicalKey));
        expect(afterReload.first.color, equals('#A5D6A7'));
      },
    );

    test(
      'El cooldown nunca deja operaciones pendientes indefinidamente si la red se recupera silenciosamente',
      () async {
        const uid = 'uid_r9_hl_cooldown_drain';
        var failNetwork = true;
        final remoteHighlights = <String, Map<String, dynamic>>{};

        final sync = FirestoreSyncService.forTesting(
          uidProvider: () => uid,
          docWriter: (_, col, docId, data) async {
            if (failNetwork) {
              throw const SocketException('Transient micro-outage');
            }
            if (col == 'highlights') {
              remoteHighlights[docId] = Map<String, dynamic>.from(data);
            }
          },
          queue: queue,
        );
        addTearDown(sync.cancelCooldownTimers);

        const shortCooldown = Duration(milliseconds: 80);

        // 1. Primera operación falla y activa el cooldown
        await sync.enqueueAndSyncHighlightUpsert(
          {
            'versiculo_id': sal23v1.legacyNumericId,
            'color': '#FFF59D',
            'fecha_creacion': DateTime.now().toUtc().toIso8601String(),
          },
          identity: sal23v1,
          cooldown: shortCooldown,
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(remoteHighlights, isEmpty);

        // 2. La red vuelve silenciosamente (sin evento online) y llega una segunda
        //    operación dentro de la ventana de cooldown -> programa drenaje post-cooldown
        failNetwork = false;
        await sync.enqueueAndSyncHighlightUpsert(
          {
            'versiculo_id': sal23v2.legacyNumericId,
            'color': '#90CAF9',
            'fecha_creacion': DateTime.now().toUtc().toIso8601String(),
          },
          identity: sal23v2,
          cooldown: shortCooldown,
        );

        // 3. Esperar a que venza el cooldown y drene automáticamente ambas operaciones
        await Future<void>.delayed(const Duration(milliseconds: 160));

        expect(await queue.loadQueue(uid: uid), isEmpty);
        expect(remoteHighlights.length, equals(2));
        expect(
          remoteHighlights[sal23v1.remoteDocId('hl')]!['color'],
          equals('#FFF59D'),
        );
        expect(
          remoteHighlights[sal23v2.remoteDocId('hl')]!['color'],
          equals('#90CAF9'),
        );
      },
    );
  });
}
