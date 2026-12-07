import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:verbum/core/database/database_helper.dart';
import 'package:verbum/core/services/firestore_sync_service.dart';
import 'package:verbum/core/services/sync_queue_service.dart';
import 'package:verbum/features/profile/data/profile_repository.dart';
import 'package:verbum/features/profile/models/saved_passage.dart';

SavedPassage _samplePassage({
  required String remoteId,
  required int libroId,
  required String refInicio,
  String? refFin,
  required int cap,
  required int vStart,
  required int vEnd,
  required String texto,
}) {
  return SavedPassage(
    remoteId: remoteId,
    perfilId: 1,
    referenciaInicio: refInicio,
    referenciaFin: refFin,
    libroId: libroId,
    capituloInicio: cap,
    versiculoInicio: vStart,
    capituloFin: cap,
    versiculoFin: vEnd,
    textoSnapshot: texto,
    etiqueta: 'Favoritos',
    fechaGuardado: DateTime.utc(2026, 4, 1, 10, 0),
    updatedAt: DateTime.utc(2026, 4, 1, 10, 0),
    editionCode: 'RVR09',
    schemaVersion: 2,
    canonicalStartKey: 'RVR09:$libroId:$cap:$vStart',
    canonicalEndKey: 'RVR09:$libroId:$cap:$vEnd',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('verbum_r2_tombstones_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('R2 - Unificación, migración e idempotencia de tombstones de pasajes', () {
    test('Unifica claves, migra por unión sin perder datos, es idempotente y aísla por UID', () async {
      const uidA = 'uid_r2_alpha';
      const uidB = 'uid_r2_beta';

      // Ambas clases apuntan exactamente a la misma clave canónica v2
      expect(
        ProfileRepository.deletedPassagesPrefsKeyForUid(uidA),
        equals(FirestoreSyncService.deletedPassagesPrefsKeyForUid(uidA)),
      );
      expect(
        ProfileRepository.deletedPassagesPrefsKeyForUid(uidA),
        equals('verbum_deleted_passages_v2_$uidA'),
      );

      // Estado histórico con ambas claves coexistiendo para uidA y otra para uidB
      SharedPreferences.setMockInitialValues({
        FirestoreSyncService.legacyDeletedPassagesPrefsKeyForUid(uidA): [
          'psg_legacy_1',
          'psg_shared',
          '  ',
        ],
        FirestoreSyncService.deletedPassagesPrefsKeyForUid(uidA): [
          'psg_v2_1',
          'psg_shared',
        ],
        FirestoreSyncService.legacyDeletedPassagesPrefsKeyForUid(uidB): [
          'psg_b_only',
        ],
      });

      // Primera lectura: une ambas claves de uidA y elimina su clave legacy
      final mergedFirst =
          await FirestoreSyncService.getDeletedPassageIdsForUid(uidA);
      expect(
        mergedFirst,
        equals({'psg_legacy_1', 'psg_shared', 'psg_v2_1'}),
      );

      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getStringList(
          FirestoreSyncService.legacyDeletedPassagesPrefsKeyForUid(uidA),
        ),
        isNull,
      );
      expect(
        prefs.getStringList(
          FirestoreSyncService.deletedPassagesPrefsKeyForUid(uidA),
        ),
        equals(['psg_legacy_1', 'psg_shared', 'psg_v2_1']),
      );

      // Idempotencia: segunda lectura mantiene el conjunto exacto
      final mergedSecond =
          await FirestoreSyncService.getDeletedPassageIdsForUid(uidA);
      expect(mergedSecond, equals(mergedFirst));

      // Marcar otro pasaje en uidA conserva los migrados
      await FirestoreSyncService.markPassageDeletedLocallyForUid(
        uidA,
        'psg_new_2',
      );
      expect(
        await FirestoreSyncService.getDeletedPassageIdsForUid(uidA),
        equals({'psg_legacy_1', 'psg_new_2', 'psg_shared', 'psg_v2_1'}),
      );

      // Aislamiento estricto: uidB no fue tocado por uidA y migra independientemente
      expect(
        prefs.getStringList(
          FirestoreSyncService.legacyDeletedPassagesPrefsKeyForUid(uidB),
        ),
        equals(['psg_b_only']),
      );
      final mergedB =
          await FirestoreSyncService.getDeletedPassageIdsForUid(uidB);
      expect(mergedB, equals({'psg_b_only'}));
      expect(
        await FirestoreSyncService.getDeletedPassageIdsForUid(uidA),
        isNot(contains('psg_b_only')),
      );
    });

    test('Pasaje eliminado remotamente no reaparece tras reinicio y lectura offline (Web y SQLite)', () async {
      const uid = 'uid_r2_offline';
      final psgDeleted = _samplePassage(
        remoteId: 'psg_sal23_remote_del',
        libroId: 19,
        refInicio: 'Sal 23:1',
        refFin: 'Sal 23:6',
        cap: 23,
        vStart: 1,
        vEnd: 6,
        texto: 'Jehová es mi pastor.',
      );
      final psgAlive = _samplePassage(
        remoteId: 'psg_pr1_alive',
        libroId: 20,
        refInicio: 'Pr 1:7',
        cap: 1,
        vStart: 7,
        vEnd: 7,
        texto: 'El principio de la sabiduría es el temor de Jehová.',
      );

      // Caché local Web y SQLite con ambos pasajes presentes antes de sincronizar
      SharedPreferences.setMockInitialValues({
        ProfileRepository.passagesPrefsKeyForUid(uid): [
          jsonEncode(psgDeleted.toExtendedMap()),
          jsonEncode(psgAlive.toExtendedMap()),
        ],
      });
      final dbPath = p.join(tempDir.path, 'verbum_r2_offline.db');
      final db = await DatabaseHelper.instance.openAtPath(dbPath);
      addTearDown(() async => db.close());
      await db.insert('pasajes_guardados', psgDeleted.toMap());
      await db.insert('pasajes_guardados', psgAlive.toMap());

      // Fase 1 (online): otro dispositivo eliminó psg_sal23_remote_del (deleted: true)
      final onlineSync = FirestoreSyncService.forTesting(
        uidProvider: () => uid,
        collectionReader: (reqUid, collection) async {
          if (collection == 'passages') {
            return [
              {
                'remote_id': 'psg_sal23_remote_del',
                'deleted': true,
                'deleted_at': '2026-04-02T12:00:00.000Z',
              },
            ];
          }
          return [];
        },
        queue: SyncQueueService.instance,
      );
      final onlineRepo = ProfileRepository(
        databaseOverride: db,
        isAuthenticatedOverride: true,
        uidOverride: uid,
        firestoreSyncService: onlineSync,
      );

      // Al leer online, Firestore registra el tombstone en la clave unificada y
      // el fallback local filtra inmediatamente psg_sal23_remote_del
      final onlineResult = await onlineRepo.getSavedPassages();
      expect(
        onlineResult.map((p) => p.remoteId).toList(),
        equals(['psg_pr1_alive']),
      );

      // Fase 2 (reinicio + offline): nueva instancia sin conexión
      final offlineSync = FirestoreSyncService.forTesting(
        uidProvider: () => uid,
        collectionReader: (reqUid, collection) async =>
            throw const SocketException('Simulated offline mode'),
        queue: SyncQueueService.instance,
      );
      final restartedOfflineRepoSqlite = ProfileRepository(
        databaseOverride: db,
        isAuthenticatedOverride: true,
        uidOverride: uid,
        firestoreSyncService: offlineSync,
      );
      final offlineSqliteResult =
          await restartedOfflineRepoSqlite.getSavedPassages();
      expect(
        offlineSqliteResult.map((p) => p.remoteId).toList(),
        equals(['psg_pr1_alive']),
      );

      // También en respaldo Web (SharedPreferences sin SQLite)
      final restartedOfflineRepoWeb = ProfileRepository(
        isAuthenticatedOverride: true,
        uidOverride: uid,
        firestoreSyncService: offlineSync,
      );
      final offlineWebResult = await restartedOfflineRepoWeb.getSavedPassages();
      expect(
        offlineWebResult.map((p) => p.remoteId).toList(),
        equals(['psg_pr1_alive']),
      );
    });

    test('clearLocalUserData limpia caché visible sin perder tombstones ni operaciones pendientes', () async {
      const uidA = 'uid_r2_logout_a';
      const uidB = 'uid_r2_logout_b';
      final psgA = _samplePassage(
        remoteId: 'psg_a_visible',
        libroId: 19,
        refInicio: 'Sal 101:1',
        cap: 101,
        vStart: 1,
        vEnd: 1,
        texto: 'Misericordia y juicio cantaré.',
      );

      SharedPreferences.setMockInitialValues({
        'verbum_profile': '{"nombre":"Usuario A"}',
        'verbum_saved_passages': [jsonEncode(psgA.toExtendedMap())],
        ProfileRepository.passagesPrefsKeyForUid(uidA): [
          jsonEncode(psgA.toExtendedMap()),
        ],
        ProfileRepository.notesPrefsKeyForUid(uidA): ['{"nota":"A"}'],
        ProfileRepository.highlightsPrefsKeyForUid(uidA): ['{"color":"gold"}'],
        // Tombstones en ambas claves históricas para comprobar migración + preservación
        FirestoreSyncService.legacyDeletedPassagesPrefsKeyForUid(uidA): [
          'psg_a_deleted_legacy',
        ],
        FirestoreSyncService.deletedPassagesPrefsKeyForUid(uidA): [
          'psg_a_deleted_v2',
        ],
        // Datos de uidB que no deben alterarse
        ProfileRepository.passagesPrefsKeyForUid(uidB): [
          jsonEncode(psgA.copyWith(remoteId: 'psg_b_visible').toExtendedMap()),
        ],
        FirestoreSyncService.deletedPassagesPrefsKeyForUid(uidB): [
          'psg_b_deleted',
        ],
      });

      final queue = SyncQueueService.instance;
      await queue.enqueue(
        uid: uidA,
        entityType: 'passage',
        entityId: 'psg_a_pending_delete',
        operation: 'delete',
        payload: {'remote_id': 'psg_a_pending_delete', 'deleted': true},
      );

      final dbPath = p.join(tempDir.path, 'verbum_r2_logout.db');
      final db = await DatabaseHelper.instance.openAtPath(dbPath);
      addTearDown(() async => db.close());
      await db.insert('pasajes_guardados', psgA.toMap());

      final repoA = ProfileRepository(
        databaseOverride: db,
        isAuthenticatedOverride: true,
        uidOverride: uidA,
      );

      await repoA.clearLocalUserData();

      final prefs = await SharedPreferences.getInstance();
      // Caché visible de sesión quedó limpia
      expect(prefs.getString('verbum_profile'), isNull);
      expect(prefs.getStringList('verbum_saved_passages'), isNull);
      expect(
        prefs.getStringList(ProfileRepository.passagesPrefsKeyForUid(uidA)),
        isNull,
      );
      expect(
        prefs.getStringList(ProfileRepository.notesPrefsKeyForUid(uidA)),
        isNull,
      );
      expect(
        prefs.getStringList(ProfileRepository.highlightsPrefsKeyForUid(uidA)),
        isNull,
      );
      final sqliteRows = await db.query('pasajes_guardados');
      expect(sqliteRows, isEmpty);

      // Tombstones de uidA fueron preservados y unificados (sin perder legacy ni v2)
      expect(
        await FirestoreSyncService.getDeletedPassageIdsForUid(uidA),
        equals({'psg_a_deleted_legacy', 'psg_a_deleted_v2'}),
      );
      expect(
        prefs.getStringList(
          FirestoreSyncService.legacyDeletedPassagesPrefsKeyForUid(uidA),
        ),
        isNull,
      );

      // Operaciones pendientes de uidA en SyncQueueService siguen intactas
      final pendingA = await queue.loadQueue(uid: uidA);
      expect(pendingA.length, equals(1));
      expect(pendingA.first.entityId, equals('psg_a_pending_delete'));
      expect(pendingA.first.operation, equals('delete'));

      // Datos y tombstones de uidB siguen intactos
      expect(
        prefs.getStringList(ProfileRepository.passagesPrefsKeyForUid(uidB)),
        isNotEmpty,
      );
      expect(
        await FirestoreSyncService.getDeletedPassageIdsForUid(uidB),
        equals({'psg_b_deleted'}),
      );
    });
  });
}
