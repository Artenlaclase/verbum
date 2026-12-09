import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:verbum/core/database/database_helper.dart';
import 'package:verbum/core/services/entitlement_service.dart';
import 'package:verbum/core/services/firestore_sync_service.dart';
import 'package:verbum/core/services/sync_queue_service.dart';
import 'package:verbum/features/profile/data/profile_repository.dart';
import 'package:verbum/features/profile/models/saved_passage.dart';

class _WebLikeDatabaseHelper implements DatabaseHelper {
  @override
  Future<Database?> get database async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

SavedPassage _validPassage(
  String remoteId, {
  int versiculoInicio = 1,
  int versiculoFin = 2,
  String etiqueta = 'Estudio',
  String? titulo,
  DateTime? fechaGuardado,
}) {
  return SavedPassage(
    remoteId: remoteId,
    editionCode: 'RVR09',
    libroId: 19,
    capituloInicio: 23,
    versiculoInicio: versiculoInicio,
    capituloFin: 23,
    versiculoFin: versiculoFin,
    verseKeys: [
      for (int v = versiculoInicio; v <= versiculoFin; v++) 'RVR09:19:23:$v',
    ],
    referenciaInicio: 'Sal 23:$versiculoInicio',
    referenciaFin: 'Sal 23:$versiculoFin',
    titulo: titulo ?? 'Pasaje $remoteId',
    textoSnapshot: 'Texto válido de $remoteId',
    etiqueta: etiqueta,
    fechaGuardado: fechaGuardado ?? DateTime(2026, 12, 8, 22, 0),
  );
}

Map<String, dynamic> _incompatiblePassageDoc(String docId, String uid) {
  // Esquema incompatible (faltan referencia_inicio, capitulo_inicio, texto_snapshot)
  return {
    'uid': uid,
    'remote_id': docId,
    'edition_code': 'RVR09',
    'schema_version': 2,
    'libro_id': 19,
    'capitulo': 23,
    'versiculo_inicio': 1,
    'versiculo_fin': 6,
    'referencia': 'Salmos 23:1-6',
    'texto': 'Texto en campo incompatible',
    'etiqueta': 'Estudio',
    'deleted': false,
    'fecha_guardado': '2026-12-08T23:55:59.890Z',
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final queue = SyncQueueService.instance;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('R10 - Lectura resiliente de pasajes ante documentos incompatibles', () {
    test(
      'FirestoreSyncService.getSavedPassages aísla errores por documento, recupera los válidos, respeta tombstones y no altera ni borra los inválidos',
      () async {
        const uid = 'uid_r10_mixed';
        int remoteWrites = 0;
        int remoteDeletes = 0;

        final valid1 = _validPassage(
          'psg_valid_1',
          versiculoInicio: 1,
          versiculoFin: 2,
          fechaGuardado: DateTime(2026, 12, 8, 22, 10),
        );
        final valid2 = _validPassage(
          'psg_valid_2',
          versiculoInicio: 4,
          versiculoFin: 5,
          fechaGuardado: DateTime(2026, 12, 8, 22, 5),
        );
        final tombstoned = _validPassage(
          'psg_deleted_1',
          versiculoInicio: 3,
          versiculoFin: 3,
        );

        final remoteDocs = <Map<String, dynamic>>[
          _incompatiblePassageDoc('psg_bad_first', uid),
          {...valid1.toExtendedMap(), 'uid': uid, 'deleted': false},
          _incompatiblePassageDoc('psg_bad_middle', uid),
          {...tombstoned.toExtendedMap(), 'uid': uid, 'deleted': true},
          {...valid2.toExtendedMap(), 'uid': uid, 'deleted': false},
        ];

        final sync = FirestoreSyncService.forTesting(
          uidProvider: () => uid,
          collectionReader: (_, col) async =>
              col == 'passages' ? remoteDocs : const [],
          docWriter: (_, _, _, _) async {
            remoteWrites++;
          },
          docDeleter: (_, _, _) async {
            remoteDeletes++;
          },
          queue: queue,
        );

        final loaded = await sync.getSavedPassages();

        expect(
          loaded.map((p) => p.remoteId).toList(),
          equals(['psg_valid_1', 'psg_valid_2']),
        );
        // No se eliminó ni modificó ningún documento remoto
        expect(remoteWrites, equals(0));
        expect(remoteDeletes, equals(0));
        expect(remoteDocs.length, equals(5));
        // El tombstone remoto se registró localmente
        final localTombstones =
            await FirestoreSyncService.getDeletedPassageIdsForUid(uid);
        expect(localTombstones, contains('psg_deleted_1'));
      },
    );

    test(
      'Conserva caché local Web válida ante error de lectura remota, aísla entradas corruptas locales y respeta overlay + tombstones',
      () async {
        const uid = 'uid_r10_cache_overlay';
        var readerFails = false;

        final validCached = _validPassage(
          'psg_cached_ok',
          versiculoInicio: 1,
          versiculoFin: 2,
          titulo: 'Caché válida',
        );
        final tombstonedLocal = _validPassage(
          'psg_tombstoned',
          versiculoInicio: 3,
          versiculoFin: 4,
        );

        final sync = FirestoreSyncService.forTesting(
          uidProvider: () => uid,
          collectionReader: (_, col) async {
            if (readerFails) {
              throw Exception('Simulated remote read error');
            }
            if (col != 'passages') return const [];
            return [
              _incompatiblePassageDoc('psg_bad_only', uid),
            ];
          },
          docWriter: (_, _, _, _) async {},
          queue: queue,
        );

        final repo = ProfileRepository(
          dbHelper: _WebLikeDatabaseHelper(),
          isAuthenticatedOverride: true,
          uidOverride: uid,
          firestoreSyncService: sync,
          entitlementProvider: () async => UserEntitlement.caminoAbierto(),
          entitlementTimeout: const Duration(milliseconds: 50),
        );

        // Sembrar caché local Web con 1 pasaje válido + 1 entrada corrupta + 1 tombstoned
        final prefs = await SharedPreferences.getInstance();
        await prefs.setStringList(
          ProfileRepository.passagesPrefsKeyForUid(uid),
          [
            jsonEncode(_incompatiblePassageDoc('psg_corrupt_local', uid)),
            jsonEncode(validCached.toExtendedMap()),
            jsonEncode(tombstonedLocal.toExtendedMap()),
          ],
        );
        await FirestoreSyncService.markPassageDeletedLocallyForUid(
          uid,
          'psg_tombstoned',
        );

        // 1. Remoto solo devuelve documento incompatible -> cae a caché local sin borrarla
        final afterIncompatibleRemote = await repo.getSavedPassages();
        expect(
          afterIncompatibleRemote.map((p) => p.remoteId).toList(),
          equals(['psg_cached_ok']),
        );

        // 2. Remoto falla + existe operación pendiente en overlay -> conserva caché y aplica overlay
        readerFails = true;
        final pendingEdit = validCached.copyWith(titulo: 'Editado en cola');
        await queue.enqueue(
          uid: uid,
          entityType: 'passage',
          entityId: 'psg_cached_ok',
          canonicalKey: 'RVR09:19:23:1',
          operation: 'upsert',
          payload: {
            ...pendingEdit.toExtendedMap(),
            'uid': uid,
            'remote_id': 'psg_cached_ok',
            'deleted': false,
          },
        );

        final afterErrorWithOverlay = await repo.getSavedPassages();
        expect(afterErrorWithOverlay.length, equals(1));
        expect(afterErrorWithOverlay.first.remoteId, equals('psg_cached_ok'));
        expect(afterErrorWithOverlay.first.titulo, equals('Editado en cola'));
      },
    );

    test(
      'Los documentos incompatibles activos cuentan para la cuota gratuita (5) y no permiten eludir el límite',
      () async {
        const uid = 'uid_r10_quota_guard';

        // 3 válidos + 2 incompatibles activos = 5/5 en Firestore (más 1 tombstone que NO cuenta)
        final remoteDocs = <Map<String, dynamic>>[
          {..._validPassage('psg_v1').toExtendedMap(), 'uid': uid, 'deleted': false},
          {..._validPassage('psg_v2').toExtendedMap(), 'uid': uid, 'deleted': false},
          {..._validPassage('psg_v3').toExtendedMap(), 'uid': uid, 'deleted': false},
          _incompatiblePassageDoc('psg_bad_1', uid),
          _incompatiblePassageDoc('psg_bad_2', uid),
          {..._validPassage('psg_del').toExtendedMap(), 'uid': uid, 'deleted': true},
        ];

        final sync = FirestoreSyncService.forTesting(
          uidProvider: () => uid,
          collectionReader: (_, col) async =>
              col == 'passages' ? remoteDocs : const [],
          docWriter: (_, _, _, _) async {},
          queue: queue,
        );
        addTearDown(sync.cancelCooldownTimers);

        final repo = ProfileRepository(
          dbHelper: _WebLikeDatabaseHelper(),
          isAuthenticatedOverride: true,
          uidOverride: uid,
          firestoreSyncService: sync,
          entitlementProvider: () async => UserEntitlement.caminoAbierto(),
          entitlementTimeout: const Duration(milliseconds: 100),
        );

        // getSavedPassages devuelve solo los 3 válidos
        final visible = await repo.getSavedPassages();
        expect(visible.length, equals(3));

        // getActivePassagesCount cuenta los 5 activos (3 válidos + 2 incompatibles, excluye deleted=true)
        expect(await sync.getActivePassagesCount(), equals(5));

        // Intentar guardar un pasaje nuevo (6º activo) DEBE ser rechazado por cuota gratuita (5)
        await expectLater(
          repo.savePassage(_validPassage('psg_new_6th')),
          throwsA(isA<PlanLimitExceededException>()),
        );

        // Editar uno de los 3 válidos existentes SÍ está permitido
        final edited = visible.first.copyWith(titulo: 'Editado permitido');
        final editedId = await repo.updateSavedPassage(edited);
        expect(editedId, greaterThan(0));
      },
    );
  });
}
