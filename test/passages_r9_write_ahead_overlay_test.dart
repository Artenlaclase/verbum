import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:verbum/core/database/database_helper.dart';
import 'package:verbum/core/services/entitlement_service.dart';
import 'package:verbum/core/services/firestore_sync_service.dart';
import 'package:verbum/core/services/offline_sync_coordinator.dart';
import 'package:verbum/core/services/sync_queue_service.dart';
import 'package:verbum/features/profile/data/profile_repository.dart';
import 'package:verbum/features/profile/models/saved_passage.dart';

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

SavedPassage _psalm23Range({
  String? remoteId,
  List<String>? verseKeys,
  String titulo = 'Buen Pastor',
  String etiqueta = 'Estudio',
  DateTime? fechaGuardado,
}) {
  return SavedPassage(
    remoteId: remoteId,
    editionCode: 'RVR09',
    libroId: 19,
    capituloInicio: 23,
    versiculoInicio: 1,
    capituloFin: 23,
    versiculoFin: 6,
    verseKeys: verseKeys ??
        const [
          'RVR09:19:23:1',
          'RVR09:19:23:2',
          'RVR09:19:23:3',
          'RVR09:19:23:4',
          'RVR09:19:23:5',
          'RVR09:19:23:6',
        ],
    referenciaInicio: 'Salmos 23:1-6',
    titulo: titulo,
    textoSnapshot: 'Jehová es mi pastor; nada me faltará.',
    etiqueta: etiqueta,
    fechaGuardado: fechaGuardado ?? DateTime(2026, 12, 8, 20, 0),
  );
}

SavedPassage _prov3Passage({
  String? remoteId,
  String titulo = 'Confianza',
  String etiqueta = 'Favorito',
  DateTime? fechaGuardado,
}) {
  return SavedPassage(
    remoteId: remoteId,
    editionCode: 'RVR09',
    libroId: 20,
    capituloInicio: 3,
    versiculoInicio: 5,
    capituloFin: 3,
    versiculoFin: 6,
    verseKeys: const ['RVR09:20:3:5', 'RVR09:20:3:6'],
    referenciaInicio: 'Proverbios 3:5-6',
    titulo: titulo,
    textoSnapshot: 'Fíate de Jehová de todo tu corazón.',
    etiqueta: etiqueta,
    fechaGuardado: fechaGuardado ?? DateTime(2026, 12, 8, 19, 30),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final queue = SyncQueueService.instance;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('R9 - Pasajes guardados: write-ahead durable, overlay y reconexión', () {
    test(
      'Cierre inmediato antes de timeout: creación, edición discontinua y eliminación encolan durablemente y actualizan sin esperar Firestore',
      () async {
        const uid = 'uid_r9_immediate_close';
        final hangWrite = Completer<void>();
        final hangRead = Completer<List<Map<String, dynamic>>>();
        final hangEntitlement = Completer<UserEntitlement>();

        final sync = FirestoreSyncService.forTesting(
          uidProvider: () => uid,
          docWriter: (_, _, _, _) => hangWrite.future,
          collectionReader: (_, _) => hangRead.future,
          queue: queue,
        );

        final repo = _buildRepo(
          uid: uid,
          sync: sync,
          entitlementProvider: () => hangEntitlement.future,
          entitlementTimeout: const Duration(milliseconds: 50),
        );

        // 1. Crear pasaje 1 y pasaje 2 con Firestore y entitlement colgados
        final sw = Stopwatch()..start();
        await repo.savePassage(_psalm23Range(remoteId: 'psg_r9_sal23'));
        await repo.savePassage(_prov3Passage(remoteId: 'psg_r9_pr3'));

        // 2. Edición discontinua conservando remoteId (quitar Salmos 23:3)
        final discontinuous = _psalm23Range(
          remoteId: 'psg_r9_sal23',
          verseKeys: const [
            'RVR09:19:23:1',
            'RVR09:19:23:2',
            'RVR09:19:23:4',
            'RVR09:19:23:5',
            'RVR09:19:23:6',
          ],
          titulo: 'Buen Pastor (discontinuo offline)',
        );
        await repo.updateSavedPassage(discontinuous);

        // 3. Eliminación de pasaje 2
        await repo.deleteSavedPassage(0, remoteId: 'psg_r9_pr3');
        sw.stop();

        // Debe completar rápido (sin esperar timeout de 10s de Firestore)
        expect(sw.elapsedMilliseconds, lessThan(2000));

        // 4. Antes de cualquier timeout remoto (simulando cierre inmediato de app),
        //    la cola durable y el tombstone ya contienen el estado final exacto
        final pending = await queue.loadQueue(uid: uid);
        final passageOps =
            pending.where((op) => op.entityType == 'passage').toList();
        expect(passageOps.length, equals(2));

        final upsertOp =
            passageOps.firstWhere((op) => op.entityId == 'psg_r9_sal23');
        expect(upsertOp.operation, equals('upsert'));
        expect(
          upsertOp.payload['verse_keys'],
          equals([
            'RVR09:19:23:1',
            'RVR09:19:23:2',
            'RVR09:19:23:4',
            'RVR09:19:23:5',
            'RVR09:19:23:6',
          ]),
        );
        expect(upsertOp.payload['remote_id'], equals('psg_r9_sal23'));

        final deleteOp =
            passageOps.firstWhere((op) => op.entityId == 'psg_r9_pr3');
        expect(deleteOp.operation, equals('delete'));
        expect(deleteOp.payload['deleted'], isTrue);
        expect(deleteOp.payload['uid'], equals(uid));

        final tombstones =
            await FirestoreSyncService.getDeletedPassageIdsForUid(uid);
        expect(tombstones, contains('psg_r9_pr3'));

        // 5. Lectura reactiva inmediata sin esperar a Firestore
        final swRead = Stopwatch()..start();
        final visible = await repo.getSavedPassages();
        swRead.stop();
        expect(swRead.elapsedMilliseconds, lessThan(500));
        expect(visible.length, equals(1));
        expect(visible.first.remoteId, equals('psg_r9_sal23'));
        expect(visible.first.titulo, equals('Buen Pastor (discontinuo offline)'));
        expect(
          visible.first.verseKeys,
          equals([
            'RVR09:19:23:1',
            'RVR09:19:23:2',
            'RVR09:19:23:4',
            'RVR09:19:23:5',
            'RVR09:19:23:6',
          ]),
        );
      },
    );

    test(
      'Overlay de operaciones pendientes en getSavedPassages reconcilia creación, edición discontinua, eliminación y filtros',
      () async {
        const uid = 'uid_r9_overlay';

        // Snapshot remoto inicial (aún desactualizado)
        final staleRemote = <Map<String, dynamic>>[
          {
            ..._psalm23Range(
              remoteId: 'psg_ov_edit',
              titulo: 'Versión remota vieja',
              etiqueta: 'Estudio',
            ).toExtendedMap(),
            'uid': uid,
            'remote_id': 'psg_ov_edit',
            'deleted': false,
          },
          {
            ..._prov3Passage(
              remoteId: 'psg_ov_del',
              titulo: 'A eliminar',
              etiqueta: 'Favorito',
            ).toExtendedMap(),
            'uid': uid,
            'remote_id': 'psg_ov_del',
            'deleted': false,
          },
        ];

        final sync = FirestoreSyncService.forTesting(
          uidProvider: () => uid,
          collectionReader: (_, col) async =>
              col == 'passages' ? staleRemote : const [],
          docWriter: (_, _, _, _) async {
            throw TimeoutException('Firestore offline');
          },
          queue: queue,
        );

        final repo = _buildRepo(uid: uid, sync: sync);

        // Hidratar caché local Web desde remoto mientras aún no hay cola pendiente
        final initial = await repo.getSavedPassages();
        expect(initial.length, equals(2));

        // Encolar edición discontinua + cambio de etiqueta, creación nueva y eliminación
        await repo.updateSavedPassage(
          _psalm23Range(
            remoteId: 'psg_ov_edit',
            verseKeys: const ['RVR09:19:23:1', 'RVR09:19:23:4', 'RVR09:19:23:6'],
            titulo: 'Editado offline',
            etiqueta: 'Oración',
          ),
        );
        await repo.savePassage(
          SavedPassage(
            remoteId: 'psg_ov_new',
            editionCode: 'RVR09',
            libroId: 19,
            capituloInicio: 1,
            versiculoInicio: 1,
            capituloFin: 1,
            versiculoFin: 2,
            verseKeys: const ['RVR09:19:1:1', 'RVR09:19:1:2'],
            referenciaInicio: 'Salmos 1:1-2',
            titulo: 'Nuevo offline',
            textoSnapshot: 'Bienaventurado el varón.',
            etiqueta: 'Oración',
            fechaGuardado: DateTime(2026, 12, 8, 21, 0),
          ),
        );
        await repo.deleteSavedPassage(0, remoteId: 'psg_ov_del');

        // Reconciliación completa sin filtro
        final all = await repo.getSavedPassages();
        expect(
          all.map((p) => p.remoteId).toList(),
          equals(['psg_ov_new', 'psg_ov_edit']),
        );
        final edited = all.firstWhere((p) => p.remoteId == 'psg_ov_edit');
        expect(edited.titulo, equals('Editado offline'));
        expect(
          edited.verseKeys,
          equals(['RVR09:19:23:1', 'RVR09:19:23:4', 'RVR09:19:23:6']),
        );

        // Filtro por etiqueta refleja el cambio pendiente ('Oración' -> 2, 'Estudio' -> 0)
        final oracion = await repo.getSavedPassages(etiqueta: 'Oración');
        expect(oracion.length, equals(2));
        final estudio = await repo.getSavedPassages(etiqueta: 'Estudio');
        expect(estudio, isEmpty);
      },
    );

    test(
      'Reconexión vía OfflineSyncCoordinator R8 tras reinicio sincroniza edición discontinua y tombstone sin duplicados ni resurrecciones',
      () async {
        const uid = 'uid_r9_reconnect_r8';
        var isOnline = false;

        // Almacén remoto simulado (users/{uid}/passages/{docId})
        final remotePassages = <String, Map<String, dynamic>>{
          'psg_base_edit': {
            ..._psalm23Range(
              remoteId: 'psg_base_edit',
              titulo: 'Original remoto',
            ).toExtendedMap(),
            'uid': uid,
            'remote_id': 'psg_base_edit',
            'deleted': false,
          },
          'psg_base_del': {
            ..._prov3Passage(
              remoteId: 'psg_base_del',
              titulo: 'Para borrar offline',
            ).toExtendedMap(),
            'uid': uid,
            'remote_id': 'psg_base_del',
            'deleted': false,
          },
        };

        FirestoreSyncService buildSync() => FirestoreSyncService.forTesting(
              uidProvider: () => uid,
              collectionReader: (_, col) async {
                if (!isOnline) throw TimeoutException('Offline');
                if (col != 'passages') return const [];
                return remotePassages.values
                    .map((m) => Map<String, dynamic>.from(m))
                    .toList();
              },
              docWriter: (_, col, docId, data) async {
                if (!isOnline) throw TimeoutException('Offline');
                if (col == 'passages') {
                  remotePassages[docId] = Map<String, dynamic>.from(data);
                }
              },
              queue: queue,
            );

        // Sesión 1: hidratar online, luego pasar a offline
        isOnline = true;
        final sync1 = buildSync();
        final repo1 = _buildRepo(uid: uid, sync: sync1);
        expect((await repo1.getSavedPassages()).length, equals(2));

        // Cortar red y realizar creación + edición discontinua + eliminación
        isOnline = false;
        await repo1.savePassage(
          SavedPassage(
            remoteId: 'psg_created_offline',
            editionCode: 'RVR09',
            libroId: 19,
            capituloInicio: 23,
            versiculoInicio: 4,
            capituloFin: 23,
            versiculoFin: 5,
            verseKeys: const ['RVR09:19:23:4', 'RVR09:19:23:5'],
            referenciaInicio: 'Salmos 23:4-5',
            titulo: 'Creado offline R9',
            textoSnapshot: 'Aunque ande en valle de sombra de muerte.',
            etiqueta: 'Estudio',
            fechaGuardado: DateTime(2026, 12, 8, 21, 15),
          ),
        );
        await repo1.updateSavedPassage(
          _psalm23Range(
            remoteId: 'psg_base_edit',
            verseKeys: const [
              'RVR09:19:23:1',
              'RVR09:19:23:2',
              'RVR09:19:23:4',
              'RVR09:19:23:5',
              'RVR09:19:23:6',
            ],
            titulo: 'Editado discontinuo R9',
          ),
        );
        await repo1.deleteSavedPassage(0, remoteId: 'psg_base_del');

        // Confirmar que aún no llegó nada al remoto
        expect(remotePassages.containsKey('psg_created_offline'), isFalse);
        expect(
          remotePassages['psg_base_edit']!['titulo'],
          equals('Original remoto'),
        );
        expect(remotePassages['psg_base_del']!['deleted'], isFalse);

        // Sesión 2 (reinicio de app) + reconexión automática con OfflineSyncCoordinator R8
        isOnline = true;
        final sync2 = buildSync();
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

        // Cola vacía tras reconexión
        final remaining = await queue.loadQueue(uid: uid);
        expect(remaining, isEmpty);

        // Verificación remota: cero duplicados, edición discontinua exacta y tombstone
        expect(remotePassages.length, equals(3));
        expect(remotePassages['psg_created_offline']!['deleted'], isFalse);
        expect(
          remotePassages['psg_base_edit']!['remote_id'],
          equals('psg_base_edit'),
        );
        expect(
          remotePassages['psg_base_edit']!['titulo'],
          equals('Editado discontinuo R9'),
        );
        expect(
          remotePassages['psg_base_edit']!['verse_keys'],
          equals([
            'RVR09:19:23:1',
            'RVR09:19:23:2',
            'RVR09:19:23:4',
            'RVR09:19:23:5',
            'RVR09:19:23:6',
          ]),
        );
        expect(remotePassages['psg_base_del']!['deleted'], isTrue);
        expect(remotePassages['psg_base_del']!['uid'], equals(uid));

        // Lectura tras recarga: solo los 2 activos, sin resurrección ni versículo 3
        final afterReload = await repo2.getSavedPassages();
        expect(afterReload.length, equals(2));
        expect(
          afterReload.map((p) => p.remoteId).toSet(),
          equals({'psg_created_offline', 'psg_base_edit'}),
        );
        final reloadedEdit =
            afterReload.firstWhere((p) => p.remoteId == 'psg_base_edit');
        expect(reloadedEdit.verseKeys, isNot(contains('RVR09:19:23:3')));
      },
    );

    test(
      'Aislamiento por UID: cola y tombstones de pasajes de uidA no contaminan uidB',
      () async {
        const uidA = 'uid_r9_iso_a';
        const uidB = 'uid_r9_iso_b';

        final syncA = FirestoreSyncService.forTesting(
          uidProvider: () => uidA,
          docWriter: (_, _, _, _) async => throw TimeoutException('Offline'),
          collectionReader: (_, _) async => const [],
          queue: queue,
        );
        final syncB = FirestoreSyncService.forTesting(
          uidProvider: () => uidB,
          docWriter: (_, _, _, _) async => throw TimeoutException('Offline'),
          collectionReader: (_, _) async => const [],
          queue: queue,
        );

        final repoA = _buildRepo(uid: uidA, sync: syncA);
        final repoB = _buildRepo(uid: uidB, sync: syncB);

        await repoA.savePassage(_psalm23Range(remoteId: 'psg_only_a'));
        await repoB.savePassage(_prov3Passage(remoteId: 'psg_only_b'));
        await repoA.deleteSavedPassage(0, remoteId: 'psg_only_b');

        final listA = await repoA.getSavedPassages();
        final listB = await repoB.getSavedPassages();

        expect(listA.map((p) => p.remoteId).toList(), equals(['psg_only_a']));
        expect(listB.map((p) => p.remoteId).toList(), equals(['psg_only_b']));
      },
    );
  });
}
