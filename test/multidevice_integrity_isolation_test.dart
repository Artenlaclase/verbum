import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:verbum/core/database/database_helper.dart';
import 'package:verbum/core/services/entitlement_service.dart';
import 'package:verbum/core/services/firestore_sync_service.dart';
import 'package:verbum/core/services/sync_queue_service.dart';
import 'package:verbum/core/utils/verse_identity.dart';
import 'package:verbum/features/profile/data/profile_repository.dart';
import 'package:verbum/features/profile/models/saved_passage.dart';

class _WebLikeDatabaseHelper implements DatabaseHelper {
  @override
  Future<Database?> get database async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

SavedPassage _passage(
  String remoteId, {
  int vStart = 1,
  int vEnd = 2,
  String titulo = 'Pasaje',
  DateTime? fecha,
}) {
  return SavedPassage(
    remoteId: remoteId,
    editionCode: 'RVR09',
    libroId: 19,
    capituloInicio: 23,
    versiculoInicio: vStart,
    capituloFin: 23,
    versiculoFin: vEnd,
    verseKeys: [for (int v = vStart; v <= vEnd; v++) 'RVR09:19:23:$v'],
    referenciaInicio: 'Sal 23:$vStart',
    referenciaFin: 'Sal 23:$vEnd',
    titulo: titulo,
    textoSnapshot: 'Texto de $remoteId',
    etiqueta: 'Estudio',
    fechaGuardado: fecha ?? DateTime.utc(2026, 12, 8, 23, 0),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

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

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    queue.resetTransientState();
  });

  group('Bloque 2 (2.8.4E + 2.8.4F) - Integridad multidispositivo y aislamiento', () {
    test(
      '2.8.4E: Eliminación multidispositivo de nota, pasaje y subrayado se propaga a Dispositivo B sin resurrección',
      () async {
        const uid = 'uid_syn_multidevice_a';
        final nowIso = DateTime.now().toUtc().toIso8601String();

        // Almacén remoto compartido por Dispositivo A y Dispositivo B
        final remotePassages = <String, Map<String, dynamic>>{
          'psg_keep': {
            ..._passage('psg_keep', vStart: 1, vEnd: 2).toExtendedMap(),
            'uid': uid,
            'remote_id': 'psg_keep',
            'deleted': false,
          },
          'psg_del': {
            ..._passage('psg_del', vStart: 4, vEnd: 5).toExtendedMap(),
            'uid': uid,
            'remote_id': 'psg_del',
            'deleted': false,
          },
        };
        final remoteNotes = <String, Map<String, dynamic>>{
          'note_keep': {
            'uid': uid,
            'remote_id': 'note_keep',
            'perfil_id': 1,
            'versiculo_id': sal23v1.legacyNumericId,
            'canonical_key': sal23v1.canonicalKey,
            'edition_code': 'RVR09',
            'schema_version': 2,
            'libro_id': 19,
            'capitulo': 23,
            'versiculo': 1,
            'contenido': 'Nota conservada',
            'fecha_creacion': nowIso,
            'fecha_modificacion': nowIso,
          },
          'note_del': {
            'uid': uid,
            'remote_id': 'note_del',
            'perfil_id': 1,
            'versiculo_id': sal23v2.legacyNumericId,
            'canonical_key': sal23v2.canonicalKey,
            'edition_code': 'RVR09',
            'schema_version': 2,
            'libro_id': 19,
            'capitulo': 23,
            'versiculo': 2,
            'contenido': 'Nota eliminada en A',
            'fecha_creacion': nowIso,
            'fecha_modificacion': nowIso,
          },
        };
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

        FirestoreSyncService makeDeviceSync() => FirestoreSyncService.forTesting(
              uidProvider: () => uid,
              collectionReader: (_, col) async {
                if (col == 'passages') {
                  return remotePassages.values
                      .map((m) => Map<String, dynamic>.from(m))
                      .toList();
                }
                if (col == 'notes') {
                  return remoteNotes.values
                      .map((m) => Map<String, dynamic>.from(m))
                      .toList();
                }
                if (col == 'highlights') {
                  return remoteHighlights.values
                      .map((m) => Map<String, dynamic>.from(m))
                      .toList();
                }
                return const [];
              },
              docWriter: (_, col, docId, data) async {
                if (col == 'passages') {
                  remotePassages[docId] = Map<String, dynamic>.from(data);
                } else if (col == 'notes') {
                  remoteNotes[docId] = Map<String, dynamic>.from(data);
                } else if (col == 'highlights') {
                  remoteHighlights[docId] = Map<String, dynamic>.from(data);
                }
              },
              docDeleter: (_, col, docId) async {
                if (col == 'notes') remoteNotes.remove(docId);
                if (col == 'highlights') remoteHighlights.remove(docId);
              },
              queue: queue,
            );

        final syncB = makeDeviceSync();
        addTearDown(syncB.cancelCooldownTimers);
        final repoB = ProfileRepository(
          dbHelper: _WebLikeDatabaseHelper(),
          isAuthenticatedOverride: true,
          uidOverride: uid,
          firestoreSyncService: syncB,
          entitlementProvider: () async => UserEntitlement.caminoAbierto(),
          entitlementTimeout: const Duration(milliseconds: 50),
        );

        // 1. Dispositivo B hidrata los 2 pasajes, 2 notas y 2 subrayados
        expect((await repoB.getSavedPassages()).length, equals(2));
        expect((await repoB.getAllNotes()).length, equals(2));
        expect((await repoB.getHighlightsForChapter(19, 23)).length, equals(2));

        // 2. Dispositivo A elimina 1 pasaje (soft-delete), 1 nota y 1 subrayado en remoto
        remotePassages['psg_del'] = {
          'uid': uid,
          'remote_id': 'psg_del',
          'deleted': true,
          'deleted_at': DateTime.now().toUtc().toIso8601String(),
        };
        remoteNotes.remove('note_del');
        remoteHighlights.remove(sal23v2.remoteDocId('hl'));

        // 3. Dispositivo B refresca -> eliminaciones propagadas y tombstone consolidado
        final passagesB = await repoB.getSavedPassages();
        final notesB = await repoB.getAllNotes();
        final highlightsB = await repoB.getHighlightsForChapter(19, 23);

        expect(passagesB.map((p) => p.remoteId).toList(), equals(['psg_keep']));
        expect(notesB.map((n) => n.remoteId).toList(), equals(['note_keep']));
        expect(
          highlightsB.map((h) => h.canonicalKey).toList(),
          equals([sal23v1.canonicalKey]),
        );

        // 4. Intento tardío en Dispositivo B de reescribir el pasaje eliminado NO lo resucita
        final blockedResurrection = await syncB.enqueueAndSyncPassageUpsert(
          _passage('psg_del', vStart: 4, vEnd: 5, titulo: 'Intento resurrección'),
        );
        expect(blockedResurrection, isEmpty);
        expect(remotePassages['psg_del']!['deleted'], isTrue);
      },
    );

    test(
      '2.8.4E: Escrituras antiguas (stale upsert) no pisan ediciones más recientes ni eliminaciones en notas y subrayados',
      () async {
        const uid = 'uid_syn_stale_writes';
        final t1 = DateTime.utc(2026, 12, 8, 20, 0, 0).toIso8601String();
        final t2 = DateTime.utc(2026, 12, 8, 20, 5, 0).toIso8601String();
        final t3 = DateTime.utc(2026, 12, 8, 20, 10, 0).toIso8601String();

        // Nota: primero llega t2 (más nueva), luego llega t1 (escritura antigua) -> conserva t2
        await queue.enqueue(
          uid: uid,
          entityType: 'note',
          entityId: 'note_conflict_1',
          canonicalKey: sal23v1.canonicalKey,
          operation: 'upsert',
          payload: {
            'uid': uid,
            'remote_id': 'note_conflict_1',
            'contenido': 'Versión reciente t2',
            'fecha_modificacion': t2,
          },
        );
        await queue.enqueue(
          uid: uid,
          entityType: 'note',
          entityId: 'note_conflict_1',
          canonicalKey: sal23v1.canonicalKey,
          operation: 'upsert',
          payload: {
            'uid': uid,
            'remote_id': 'note_conflict_1',
            'contenido': 'Escritura antigua t1',
            'fecha_modificacion': t1,
          },
        );

        // Subrayado: delete en t2, intento antiguo upsert en t1 (descartado), recreación legítima en t3 (aceptada)
        final hlId = sal23v2.remoteDocId('hl');
        await queue.enqueue(
          uid: uid,
          entityType: 'highlight',
          entityId: hlId,
          canonicalKey: sal23v2.canonicalKey,
          operation: 'delete',
          payload: {'uid': uid, 'remote_id': hlId, 'deleted_at': t2},
        );
        await queue.enqueue(
          uid: uid,
          entityType: 'highlight',
          entityId: hlId,
          canonicalKey: sal23v2.canonicalKey,
          operation: 'upsert',
          payload: {
            'uid': uid,
            'remote_id': hlId,
            'color': '#FFF59D',
            'updated_at': t1,
          },
        );

        var ops = await queue.loadQueue(uid: uid);
        final noteOp = ops.firstWhere((o) => o.entityId == 'note_conflict_1');
        final hlOpAfterStale = ops.firstWhere((o) => o.entityId == hlId);
        expect(noteOp.payload['contenido'], equals('Versión reciente t2'));
        expect(hlOpAfterStale.operation, equals('delete'));

        // Recreación legítima con timestamp estrictamente posterior t3 > t2
        await queue.enqueue(
          uid: uid,
          entityType: 'highlight',
          entityId: hlId,
          canonicalKey: sal23v2.canonicalKey,
          operation: 'upsert',
          payload: {
            'uid': uid,
            'remote_id': hlId,
            'color': '#A5D6A7',
            'updated_at': t3,
          },
        );
        ops = await queue.loadQueue(uid: uid);
        final hlOpAfterRecreate = ops.firstWhere((o) => o.entityId == hlId);
        expect(hlOpAfterRecreate.operation, equals('upsert'));
        expect(hlOpAfterRecreate.payload['color'], equals('#A5D6A7'));
      },
    );

    test(
      '2.8.4F: Cambio de cuenta (A -> logout -> B) aísla SQLite, SharedPreferences, colas, tombstones, SyncState y cancela temporizadores de A',
      () async {
        const uidA = 'uid_syn_iso_account_a';
        const uidB = 'uid_syn_iso_account_b';
        String? activeUid = uidA;

        final tempDir =
            await Directory.systemTemp.createTemp('verbum_iso_2_8_4f_');
        final dbPath = p.join(tempDir.path, 'iso_test.db');
        final db = await DatabaseHelper.instance.openAtPath(dbPath);
        addTearDown(() async {
          await db.close();
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        final writtenByUid = <String, List<String>>{};
        var failWrites = true;

        final sharedSync = FirestoreSyncService.forTesting(
          uidProvider: () => activeUid,
          docWriter: (u, _, docId, _) async {
            if (failWrites) {
              throw const SocketException('Simulated offline for A');
            }
            writtenByUid.putIfAbsent(u, () => []).add(docId);
          },
          collectionReader: (_, _) async => const [],
          queue: queue,
        );
        addTearDown(sharedSync.cancelCooldownTimers);

        final repoA = ProfileRepository(
          databaseOverride: db,
          isAuthenticatedOverride: true,
          uidOverride: uidA,
          firestoreSyncService: sharedSync,
          entitlementProvider: () async => UserEntitlement.caminoAbierto(),
          entitlementTimeout: const Duration(milliseconds: 50),
        );

        // 1. Usuario A guarda pasaje, nota y subrayado offline (activa cooldown + timer)
        await repoA.savePassage(_passage('psg_user_a', titulo: 'Solo de A'));
        await repoA.addNote(
          sal23v1.legacyNumericId,
          'Nota privada de A',
          identity: sal23v1,
        );
        await repoA.addHighlight(
          sal23v1.legacyNumericId,
          '#FFF59D',
          identity: sal23v1,
        );
        // Encolar una segunda operación dentro del cooldown para programar _cooldownFlushTimers[uidA]
        await sharedSync.enqueueAndSyncHighlightUpsert(
          {
            'versiculo_id': sal23v2.legacyNumericId,
            'color': '#90CAF9',
            'fecha_creacion': DateTime.now().toUtc().toIso8601String(),
          },
          identity: sal23v2,
          cooldown: const Duration(milliseconds: 60),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await FirestoreSyncService.markPassageDeletedLocallyForUid(
          uidA,
          'psg_tomb_a',
        );

        // 2. Usuario A cierra sesión y entra Usuario B (red vuelve online)
        await repoA.clearLocalUserData();
        activeUid = uidB;
        failWrites = false;

        // Verificar que SyncState reactivo quedó limpio al cerrar sesión
        expect(queue.state.value.pendingCount, equals(0));
        expect(queue.state.value.lastError, isNull);

        // Esperar más allá del cooldown de 60ms de A: el timer de A NO debe escribir nada
        await Future<void>.delayed(const Duration(milliseconds: 120));
        expect(writtenByUid[uidA], isNull);
        expect(writtenByUid[uidB], isNull);

        // 3. Usuario B no ve nada de A en SQLite ni en SharedPreferences ni en tombstones
        final repoB = ProfileRepository(
          databaseOverride: db,
          isAuthenticatedOverride: true,
          uidOverride: uidB,
          firestoreSyncService: sharedSync,
          entitlementProvider: () async => UserEntitlement.caminoAbierto(),
          entitlementTimeout: const Duration(milliseconds: 50),
        );
        expect(await repoB.getSavedPassages(), isEmpty);
        expect(await repoB.getAllNotes(), isEmpty);
        expect(await repoB.getHighlightsForChapter(19, 23), isEmpty);
        expect(
          await FirestoreSyncService.getDeletedPassageIdsForUid(uidB),
          isEmpty,
        );

        // 4. La cola y tombstones de Usuario A siguen preservados e intactos bajo su UID
        final queueA = await queue.loadQueue(uid: uidA);
        expect(queueA, isNotEmpty);
        expect(
          await FirestoreSyncService.getDeletedPassageIdsForUid(uidA),
          contains('psg_tomb_a'),
        );
        expect(await queue.loadQueue(uid: uidB), isEmpty);
      },
    );

    test(
      '2.8.4E cierre: Distingue colección remota vacía [] de fallo de lectura y reconcilia eliminación del último elemento en Web y SQLite preservando ambiguos',
      () async {
        const uid = 'uid_syn_empty_vs_error';
        final nowIso = DateTime.now().toUtc().toIso8601String();
        var simulateError = false;

        final tempDir =
            await Directory.systemTemp.createTemp('verbum_empty_vs_err_');
        final dbPath = p.join(tempDir.path, 'reconcile.db');
        final db = await DatabaseHelper.instance.openAtPath(dbPath);
        addTearDown(() async {
          await db.close();
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        final remotePassages = <String, Map<String, dynamic>>{
          'psg_last': {
            ..._passage('psg_last', vStart: 1, vEnd: 2).toExtendedMap(),
            'uid': uid,
            'remote_id': 'psg_last',
            'deleted': false,
          },
        };
        final remoteNotes = <String, Map<String, dynamic>>{
          'note_last': {
            'uid': uid,
            'remote_id': 'note_last',
            'perfil_id': 1,
            'versiculo_id': sal23v1.legacyNumericId,
            'canonical_key': sal23v1.canonicalKey,
            'edition_code': 'RVR09',
            'schema_version': 2,
            'libro_id': 19,
            'capitulo': 23,
            'versiculo': 1,
            'contenido': 'Última nota',
            'fecha_creacion': nowIso,
            'fecha_modificacion': nowIso,
          },
        };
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
        };

        final syncB = FirestoreSyncService.forTesting(
          uidProvider: () => uid,
          collectionReader: (_, col) async {
            if (simulateError) {
              throw const SocketException('Simulated offline read failure');
            }
            if (col == 'passages') {
              return remotePassages.values
                  .map((m) => Map<String, dynamic>.from(m))
                  .toList();
            }
            if (col == 'notes') {
              return remoteNotes.values
                  .map((m) => Map<String, dynamic>.from(m))
                  .toList();
            }
            if (col == 'highlights') {
              return remoteHighlights.values
                  .map((m) => Map<String, dynamic>.from(m))
                  .toList();
            }
            return const [];
          },
          docWriter: (_, _, _, _) async {},
          queue: queue,
        );
        addTearDown(syncB.cancelCooldownTimers);

        final repoB = ProfileRepository(
          databaseOverride: db,
          isAuthenticatedOverride: true,
          uidOverride: uid,
          firestoreSyncService: syncB,
          entitlementProvider: () async => UserEntitlement.caminoAbierto(),
          entitlementTimeout: const Duration(milliseconds: 50),
        );

        // Sembrar también en SQLite (incluyendo una nota histórica ambigua canonical_key NULL)
        await db.insert('notas', {
          'remote_id': 'note_last',
          'perfil_id': 1,
          'versiculo_id': sal23v1.legacyNumericId,
          'canonical_key': sal23v1.canonicalKey,
          'edition_code': 'RVR09',
          'schema_version': 2,
          'contenido': 'Última nota',
          'fecha_creacion': nowIso,
          'fecha_modificacion': nowIso,
        });
        await db.insert('notas', {
          'remote_id': 'note_ambig_hist',
          'perfil_id': 1,
          'versiculo_id': 2001001,
          'canonical_key': null,
          'edition_code': null,
          'schema_version': 1,
          'contenido': 'Histórica ambigua preservada',
          'fecha_creacion': nowIso,
          'fecha_modificacion': nowIso,
        });
        await db.insert('subrayados', {
          'remote_id': sal23v1.remoteDocId('hl'),
          'perfil_id': 1,
          'versiculo_id': sal23v1.legacyNumericId,
          'canonical_key': sal23v1.canonicalKey,
          'edition_code': 'RVR09',
          'schema_version': 2,
          'color': '#FFF59D',
          'fecha_creacion': nowIso,
        });

        // 1. Hidratar online en Dispositivo B
        expect((await repoB.getSavedPassages()).length, equals(1));
        expect((await repoB.getAllNotes()).length, equals(1));
        expect((await repoB.getHighlightsForChapter(19, 23)).length, equals(1));

        // 2. Fallo de lectura (offline) -> conserva caché intacta sin borrar nada
        simulateError = true;
        expect((await repoB.getSavedPassages()).length, equals(1));
        expect((await repoB.getAllNotes()).length, greaterThanOrEqualTo(1));
        expect((await repoB.getHighlightsForChapter(19, 23)).length, equals(1));

        // 3. Dispositivo A elimina el ÚLTIMO pasaje, ÚLTIMA nota y ÚLTIMO subrayado
        simulateError = false;
        remotePassages['psg_last'] = {
          'uid': uid,
          'remote_id': 'psg_last',
          'deleted': true,
          'deleted_at': DateTime.now().toUtc().toIso8601String(),
        };
        remoteNotes.clear();
        remoteHighlights.clear();

        // 4. Dispositivo B recibe colección vacía legítima -> 0 resurrección en Web y SQLite
        expect(await repoB.getSavedPassages(), isEmpty);
        expect(await repoB.getAllNotes(), isEmpty);
        expect(await repoB.getHighlightsForChapter(19, 23), isEmpty);

        // Verificar que SQLite eliminó las filas canónicas borradas pero preservó la histórica ambigua
        final remainingSqliteNotes = await db.query('notas');
        expect(remainingSqliteNotes.length, equals(1));
        expect(remainingSqliteNotes.first['remote_id'], equals('note_ambig_hist'));
        expect(await db.query('subrayados'), isEmpty);
      },
    );
  });
}
