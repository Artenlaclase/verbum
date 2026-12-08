import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:verbum/core/database/database_helper.dart';
import 'package:verbum/core/services/firestore_sync_service.dart';
import 'package:verbum/core/services/offline_sync_coordinator.dart';
import 'package:verbum/core/services/sync_queue_service.dart';
import 'package:verbum/core/utils/legacy_verse_id_resolver.dart';
import 'package:verbum/core/utils/verse_identity.dart';
import 'package:verbum/features/profile/data/profile_repository.dart';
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late BibleCorpusIndex corpus;
  late LegacyVerseIdResolver resolver;
  late Directory tempDir;

  setUpAll(() {
    corpus = BibleCorpusIndex.fromDirectory(
      Directory('assets/bible/books'),
      editionCode: VerseIdentity.defaultEditionCode,
    );
    resolver = LegacyVerseIdResolver(corpus: corpus);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('verbum_e2e_r1_r5_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('Validación conjunta R1–R5 (E2E) en ProfileRepository, FirestoreSyncService y demo-verbum', () {
    test('Flujo integral offline -> concurrencia -> maxRetries/dead-letter -> reinicio -> reconexión en demo-verbum', () async {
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
        final stamp = DateTime.now().millisecondsSinceEpoch;
        final uidA = 'test_e2e_a_$stamp';
        final uidB = 'test_e2e_b_$stamp';
        final baseUrl =
            'http://127.0.0.1:8085/v1/projects/$projectId/databases/(default)/documents';
        final queue = SyncQueueService.instance;

        bool isOnline = false;
        Completer<void>? concurrentNoteEditStarted;
        Completer<void>? concurrentNoteEditGate;

        Future<void> emulatorWrite(
          String uid,
          String collection,
          String docId,
          Map<String, dynamic> payload,
        ) async {
          if (!isOnline) {
            throw const SocketException('Simulated offline network failure');
          }
          // Hook controlado para inyectar edición concurrente (R1) durante flush de la nota de uidA
          final started = concurrentNoteEditStarted;
          final gate = concurrentNoteEditGate;
          if (uid == uidA &&
              collection == 'notes' &&
              docId == 'note_e2e_sal101' &&
              started != null &&
              gate != null &&
              !started.isCompleted) {
            started.complete();
            await gate.future;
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

        Future<void> emulatorDelete(
          String uid,
          String collection,
          String docId,
        ) async {
          if (!isOnline) {
            throw const SocketException('Simulated offline delete failure');
          }
          final uri = Uri.parse('$baseUrl/users/$uid/$collection/$docId');
          final req = await httpClient.deleteUrl(uri);
          req.headers.set('Authorization', 'Bearer owner');
          final res = await req.close();
          await res.drain<void>();
        }

        Future<List<Map<String, dynamic>>> emulatorReadCollection(
          String uid,
          String collection,
        ) async {
          if (!isOnline) {
            throw const SocketException('Simulated offline read failure');
          }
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

        Future<void> forceCleanupDoc(
          String uid,
          String collection,
          String docId,
        ) async {
          try {
            final uri = Uri.parse('$baseUrl/users/$uid/$collection/$docId');
            final req = await httpClient.deleteUrl(uri);
            req.headers.set('Authorization', 'Bearer owner');
            final res = await req.close();
            await res.drain<void>();
          } catch (_) {}
        }

        final dbPathA = p.join(tempDir.path, 'e2e_uid_a.db');
        final dbPathB = p.join(tempDir.path, 'e2e_uid_b.db');
        var dbA = await DatabaseHelper.instance.openAtPath(dbPathA);
        final dbB = await DatabaseHelper.instance.openAtPath(dbPathB);

        FirestoreSyncService makeSync(String uid) => FirestoreSyncService.forTesting(
              uidProvider: () => uid,
              legacyResolver: resolver,
              docWriter: emulatorWrite,
              docDeleter: emulatorDelete,
              collectionReader: emulatorReadCollection,
              queue: queue,
            );

        final sal101v7 = VerseIdentity(
          editionCode: 'RVR09',
          libroId: 19,
          capitulo: 101,
          versiculo: 7,
        );
        final pr1v7 = VerseIdentity(
          editionCode: 'RVR09',
          libroId: 20,
          capitulo: 1,
          versiculo: 7,
        );
        final sal23v1 = VerseIdentity(
          editionCode: 'RVR09',
          libroId: 19,
          capitulo: 23,
          versiculo: 1,
        );

        const psgKeepId = 'psg_e2e_sal23_keep';
        const psgDelId = 'psg_e2e_del_a';
        const psgBId = 'psg_e2e_b_only';
        const noteKeepId = 'note_e2e_sal101';
        const noteDelId = 'note_e2e_pr1v7_del';
        const noteBId = 'note_e2e_b_only';
        final hlIdA = sal23v1.remoteDocId('hl');

        try {
          final syncA1 = makeSync(uidA);
          final repoA1 = ProfileRepository(
            databaseOverride: dbA,
            legacyResolver: resolver,
            isAuthenticatedOverride: true,
            uidOverride: uidA,
            firestoreSyncService: syncA1,
          );
          final syncB = makeSync(uidB);
          final repoB = ProfileRepository(
            databaseOverride: dbB,
            legacyResolver: resolver,
            isAuthenticatedOverride: true,
            uidOverride: uidB,
            firestoreSyncService: syncB,
          );

          // =================================================================
          // FASE 1: OPERACIONES OFFLINE (pasajes discontinuos, notas, subrayados, ambiguo y uidB)
          // =================================================================
          isOnline = false;

          final fullPsalm23 = SavedPassage(
            remoteId: psgKeepId,
            perfilId: 1,
            titulo: 'Salmo 23',
            referenciaInicio: 'Sal 23:1',
            referenciaFin: 'Sal 23:6',
            libroId: 19,
            capituloInicio: 23,
            versiculoInicio: 1,
            capituloFin: 23,
            versiculoFin: 6,
            textoSnapshot: [
              for (int v = 1; v <= 6; v++) '$v ${corpus.getVerseText(19, 23, v)}',
            ].join(' '),
            etiqueta: 'Paz',
            fechaGuardado: DateTime.utc(2026, 4, 20, 9, 0),
            updatedAt: DateTime.utc(2026, 4, 20, 9, 0),
            editionCode: 'RVR09',
            schemaVersion: 2,
            canonicalStartKey: 'RVR09:19:23:1',
            canonicalEndKey: 'RVR09:19:23:6',
          );
          final psgToDelete = SavedPassage(
            remoteId: psgDelId,
            perfilId: 1,
            titulo: 'Proverbios 1:7',
            referenciaInicio: 'Pr 1:7',
            libroId: 20,
            capituloInicio: 1,
            versiculoInicio: 7,
            capituloFin: 1,
            versiculoFin: 7,
            textoSnapshot: corpus.getVerseText(20, 1, 7) ?? '',
            etiqueta: 'Estudio',
            fechaGuardado: DateTime.utc(2026, 4, 20, 9, 1),
            updatedAt: DateTime.utc(2026, 4, 20, 9, 1),
            editionCode: 'RVR09',
            schemaVersion: 2,
            canonicalStartKey: pr1v7.canonicalKey,
            canonicalEndKey: pr1v7.canonicalKey,
          );

          // 1a. Pasaje discontinuo: crear 23:1-6 -> quitar v3 -> 23:1-2,4-6; crear y eliminar psgToDelete
          await repoA1.savePassage(fullPsalm23);
          final discont = fullPsalm23.removeVerse('RVR09:19:23:3', corpus: corpus)!;
          await repoA1.updateSavedPassage(discont);
          await repoA1.savePassage(psgToDelete);
          // Esperar breve microtask para que los unawaited de savePassage encolen antes del delete
          await Future<void>.delayed(const Duration(milliseconds: 30));
          await repoA1.deleteSavedPassage(0, remoteId: psgDelId);

          // 1b. Notas offline: crear 2 notas, editar 1 y eliminar la otra + intento tardío R4
          final t1 = DateTime.utc(2026, 4, 20, 9, 5, 0).toIso8601String();
          final t2 = DateTime.utc(2026, 4, 20, 9, 6, 0).toIso8601String();
          final t3 = DateTime.utc(2026, 4, 20, 9, 7, 0).toIso8601String();

          await syncA1.addNote(
            {
              'remote_id': noteKeepId,
              'contenido': 'Nota Salmos 101:7 v1',
              'fecha_creacion': t1,
              'fecha_modificacion': t1,
            },
            identity: sal101v7,
          );
          await syncA1.addNote(
            {
              'remote_id': noteDelId,
              'contenido': 'Nota Proverbios 1:7 a eliminar',
              'fecha_creacion': t1,
              'fecha_modificacion': t1,
            },
            identity: pr1v7,
          );
          await syncA1.deleteNote(remoteId: noteDelId, identity: pr1v7);
          // Intento tardío de resurrección de la nota eliminada (R4 debe bloquearlo)
          await queue.enqueue(
            uid: uidA,
            entityType: 'note',
            entityId: noteDelId,
            canonicalKey: pr1v7.canonicalKey,
            operation: 'upsert',
            payload: {'contenido': 'Resurrección bloqueada', 'fecha_modificacion': t3},
          );

          // 1c. Subrayado offline: crear -> eliminar -> intento obsoleto (bloqueado) -> recreación legítima
          await queue.enqueue(
            uid: uidA,
            entityType: 'highlight',
            entityId: hlIdA,
            canonicalKey: sal23v1.canonicalKey,
            operation: 'delete',
            payload: {'deleted_at': t2},
          );
          await queue.enqueue(
            uid: uidA,
            entityType: 'highlight',
            entityId: hlIdA,
            canonicalKey: sal23v1.canonicalKey,
            operation: 'upsert',
            payload: {'color': '#FFEB3B', 'updated_at': t1},
          );
          await queue.enqueue(
            uid: uidA,
            entityType: 'highlight',
            entityId: hlIdA,
            canonicalKey: sal23v1.canonicalKey,
            operation: 'upsert',
            payload: {'color': '#4CAF50', 'updated_at': t3},
          );

          // 1d. Registro histórico ambiguo (2001007 sin canonical_key) -> debe conservarse intacto
          await queue.enqueue(
            uid: uidA,
            entityType: 'note',
            entityId: 'note_e2e_ambiguous_2001007',
            operation: 'upsert',
            payload: {'versiculo_id': 2001007, 'contenido': 'Histórica ambigua'},
          );

          // 1e. Datos independientes de uidB (aislamiento por UID)
          await repoB.savePassage(
            SavedPassage(
              remoteId: psgBId,
              perfilId: 1,
              titulo: 'Pasaje B',
              referenciaInicio: 'Sal 23:1',
              libroId: 19,
              capituloInicio: 23,
              versiculoInicio: 1,
              capituloFin: 23,
              versiculoFin: 1,
              textoSnapshot: corpus.getVerseText(19, 23, 1) ?? '',
              etiqueta: 'Favoritos',
              fechaGuardado: DateTime.utc(2026, 4, 20, 9, 2),
              updatedAt: DateTime.utc(2026, 4, 20, 9, 2),
              editionCode: 'RVR09',
              schemaVersion: 2,
              canonicalStartKey: sal23v1.canonicalKey,
              canonicalEndKey: sal23v1.canonicalKey,
            ),
          );
          await syncB.addNote(
            {
              'remote_id': noteBId,
              'contenido': 'Nota exclusiva de B',
              'fecha_creacion': t1,
              'fecha_modificacion': t1,
            },
            identity: sal23v1,
          );
          await Future<void>.delayed(const Duration(milliseconds: 30));

          // =================================================================
          // FASE 2: FALLO DE RED NO BLOQUEA LECTURAS LOCALES (punto 6)
          // =================================================================
          final offlinePassagesA = await repoA1.getSavedPassages();
          expect(offlinePassagesA.length, equals(1));
          expect(offlinePassagesA.first.remoteId, equals(psgKeepId));
          expect(
            offlinePassagesA.first.referenciaCompleta,
            equals('Sal 23:1-2,4-6'),
          );

          // =================================================================
          // FASE 3: MAXRETRIES -> DEAD-LETTER (R5 + corte temprano R8) + REINICIO DE APP
          // =================================================================
          for (int i = 0; i < SyncQueueService.maxRetries; i++) {
            await syncA1.flushPendingOperations(respectCooldown: false);
          }

          final deadQueueA = await queue.loadQueue(uid: uidA);
          final deadTransients = deadQueueA
              .where((o) => o.isDeadLetter && o.failureCategory == 'transient')
              .toList();
          final protectedPending = deadQueueA
              .where((o) => !o.isDeadLetter && !o.requiresManualReview)
              .toList();
          final ambiguousOps =
              deadQueueA.where((o) => o.requiresManualReview).toList();
          // Con corte temprano ante SocketException (R8), la primera operación agota
          // maxRetries y pasa a dead-letter mientras las 4 restantes conservan retryCount == 0.
          expect(deadTransients.length, equals(1));
          expect(protectedPending.length, equals(4));
          expect(protectedPending.every((o) => o.retryCount == 0), isTrue);
          expect(ambiguousOps.length, equals(1));
          expect(ambiguousOps.first.retryCount, equals(0));

          // Simular reinicio completo (cerrar y reabrir SQLite + nuevas instancias)
          await dbA.close();
          dbA = await DatabaseHelper.instance.openAtPath(dbPathA);
          final syncA2 = makeSync(uidA);
          final repoA2 = ProfileRepository(
            databaseOverride: dbA,
            legacyResolver: resolver,
            isAuthenticatedOverride: true,
            uidOverride: uidA,
            firestoreSyncService: syncA2,
          );

          // Tras reinicio aún offline: pasaje eliminado NO reaparece (R2) y lectura local responde
          final afterRestartOffline = await repoA2.getSavedPassages();
          expect(afterRestartOffline.length, equals(1));
          expect(afterRestartOffline.first.remoteId, equals(psgKeepId));

          // =================================================================
          // FASE 4: RECONEXIÓN AUTOMÁTICA (R3) + CONCURRENCIA (R1) EN demo-verbum
          // =================================================================
          isOnline = true;
          concurrentNoteEditStarted = Completer<void>();
          concurrentNoteEditGate = Completer<void>();

          final authCtrl = StreamController<String?>.broadcast();
          final connCtrl = StreamController<bool>.broadcast();
          final firstWaveDone = Completer<int>();

          final coordinator = OfflineSyncCoordinator.forTesting(
            authUidStream: authCtrl.stream,
            connectivityStream: connCtrl.stream,
            debounceDuration: const Duration(milliseconds: 15),
            onFlush: (_) async {
              final normal = await syncA2.flushPendingOperations();
              final recovered = await syncA2.recoverDeadLetterOperations(
                respectCooldown: false,
              );
              final total = normal + recovered;
              if (total > 0 && !firstWaveDone.isCompleted) {
                firstWaveDone.complete(total);
              }
              return total;
            },
          );
          coordinator.start();

          try {
            // Disparar login + reconexión automática
            authCtrl.add(uidA);

            // Esperar a que la nota noteKeepId esté en medio de su escritura de red
            await concurrentNoteEditStarted.future
                .timeout(const Duration(seconds: 5));

            // Inyectar edición concurrente (R1) sobre la misma nota mientras el flush está en vuelo
            final t4 = DateTime.utc(2026, 4, 20, 9, 10, 0).toIso8601String();
            await queue.enqueue(
              uid: uidA,
              entityType: 'note',
              entityId: noteKeepId,
              canonicalKey: sal101v7.canonicalKey,
              operation: 'upsert',
              payload: {
                'versiculo_id': sal101v7.legacyNumericId,
                'contenido': 'Nota Salmos 101:7 v2 concurrente',
                'fecha_creacion': t1,
                'fecha_modificacion': t4,
              },
            );

            // Liberar la escritura en vuelo
            concurrentNoteEditGate.complete();

            final firstWaveSynced =
                await firstWaveDone.future.timeout(const Duration(seconds: 5));
            expect(firstWaveSynced, greaterThanOrEqualTo(5));

            // Si quedó la edición concurrente (rev nueva) aún en cola, sincronizarla en segundo ciclo
            final pendingAfterWave1 = await queue.loadQueue(uid: uidA);
            if (pendingAfterWave1.any((o) => o.entityId == noteKeepId)) {
              final secondWaveSynced = await syncA2.flushPendingOperations();
              expect(secondWaveSynced, equals(1));
            }

            // Lectura de notas (R3) confirma la edición concurrente ya persistida en demo-verbum
            final notesReadA = await syncA2.getNotes();
            expect(notesReadA.length, equals(1));
            expect(
              notesReadA.first.contenido,
              equals('Nota Salmos 101:7 v2 concurrente'),
            );

            // Vaciar también uidB independientemente
            final syncedB = await syncB.flushPendingOperations();
            expect(syncedB, equals(2));

            // =================================================================
            // FASE 5: VERIFICACIÓN FINAL REAL EN demo-verbum
            // =================================================================
            // Cola de uidA: solo permanece el registro histórico ambiguo (0 pérdidas)
            final finalQueueA = await queue.loadQueue(uid: uidA);
            expect(finalQueueA.length, equals(1));
            expect(finalQueueA.first.entityId, equals('note_e2e_ambiguous_2001007'));
            expect(finalQueueA.first.requiresManualReview, isTrue);

            // Cola de uidB: completamente vacía
            expect(await queue.loadQueue(uid: uidB), isEmpty);

            // Pasajes remotos de uidA: 1 pasaje discontinuo activo + 1 tombstone con uid y deleted: true
            final remotePassagesA = await emulatorReadCollection(uidA, 'passages');
            expect(remotePassagesA.length, equals(2));
            final remoteKeep = remotePassagesA
                .firstWhere((d) => d['remote_id'] == psgKeepId);
            final remoteDel = remotePassagesA
                .firstWhere((d) => d['remote_id'] == psgDelId);
            expect(remoteKeep['deleted'], isFalse);
            expect(
              remoteKeep['verse_keys'],
              equals([
                'RVR09:19:23:1',
                'RVR09:19:23:2',
                'RVR09:19:23:4',
                'RVR09:19:23:5',
                'RVR09:19:23:6',
              ]),
            );
            expect(remoteDel['deleted'], isTrue);
            expect(remoteDel['uid'], equals(uidA));

            // Notas remotas de uidA: solo noteKeepId con edición concurrente; noteDelId NO existe
            final remoteNotesA = await emulatorReadCollection(uidA, 'notes');
            expect(remoteNotesA.length, equals(1));
            expect(remoteNotesA.first['remote_id'], equals(noteKeepId));
            expect(
              remoteNotesA.first['contenido'],
              equals('Nota Salmos 101:7 v2 concurrente'),
            );

            // Subrayados remotos de uidA: recreación legítima en verde (#4CAF50)
            final remoteHlA = await emulatorReadCollection(uidA, 'highlights');
            expect(remoteHlA.length, equals(1));
            expect(remoteHlA.first['remote_id'], equals(hlIdA));
            expect(remoteHlA.first['color'], equals('#4CAF50'));

            // Aislamiento uidB: 1 pasaje y 1 nota exclusivos, 0 mezcla con uidA
            final remotePassagesB = await emulatorReadCollection(uidB, 'passages');
            final remoteNotesB = await emulatorReadCollection(uidB, 'notes');
            expect(remotePassagesB.map((d) => d['remote_id']).toList(), equals([psgBId]));
            expect(remoteNotesB.map((d) => d['remote_id']).toList(), equals([noteBId]));
          } finally {
            await coordinator.stop();
            await authCtrl.close();
            await connCtrl.close();
          }
        } finally {
          await dbA.close();
          await dbB.close();
          await FirestoreSyncService.clearTombstonesForUid(uidA);
          await FirestoreSyncService.clearTombstonesForUid(uidB);
          await queue.clear(uid: uidA);
          await queue.clear(uid: uidB);
          await forceCleanupDoc(uidA, 'passages', psgKeepId);
          await forceCleanupDoc(uidA, 'passages', psgDelId);
          await forceCleanupDoc(uidA, 'notes', noteKeepId);
          await forceCleanupDoc(uidA, 'notes', noteDelId);
          await forceCleanupDoc(uidA, 'highlights', hlIdA);
          await forceCleanupDoc(uidB, 'passages', psgBId);
          await forceCleanupDoc(uidB, 'notes', noteBId);
          httpClient.close(force: true);
        }
      }, _RealHttpOverrides());
    });
  });
}
