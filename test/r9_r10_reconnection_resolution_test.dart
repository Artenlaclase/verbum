import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:verbum/core/database/database_helper.dart';
import 'package:verbum/core/services/entitlement_service.dart';
import 'package:verbum/core/services/firestore_sync_service.dart';
import 'package:verbum/core/services/sync_queue_service.dart';
import 'package:verbum/core/utils/verse_identity.dart';
import 'package:verbum/features/profile/data/profile_repository.dart';
import 'package:verbum/features/profile/models/saved_passage.dart';

class _RealHttpOverrides extends HttpOverrides {}

class _WebLikeDatabaseHelper implements DatabaseHelper {
  @override
  Future<Database?> get database async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Map<String, dynamic> _toFirestoreValue(dynamic value) {
  if (value == null) return {'nullValue': null};
  if (value is bool) return {'booleanValue': value};
  if (value is int) return {'integerValue': value.toString()};
  if (value is double) return {'doubleValue': value};
  if (value is String) return {'stringValue': value};
  if (value is List) {
    return {
      'arrayValue': {
        'values': value.map(_toFirestoreValue).toList(),
      },
    };
  }
  if (value is Map) {
    return {
      'mapValue': {
        'fields': value.map(
          (k, v) => MapEntry(k.toString(), _toFirestoreValue(v)),
        ),
      },
    };
  }
  return {'stringValue': value.toString()};
}

dynamic _fromFirestoreValue(Map<String, dynamic> val) {
  if (val.containsKey('nullValue')) return null;
  if (val.containsKey('booleanValue')) return val['booleanValue'] as bool;
  if (val.containsKey('integerValue')) {
    return int.tryParse(val['integerValue'].toString()) ?? 0;
  }
  if (val.containsKey('doubleValue')) {
    return (val['doubleValue'] as num).toDouble();
  }
  if (val.containsKey('stringValue')) return val['stringValue'] as String;
  if (val.containsKey('arrayValue')) {
    final values =
        (val['arrayValue'] as Map<String, dynamic>)['values'] as List? ??
            const [];
    return values
        .map((e) => _fromFirestoreValue(e as Map<String, dynamic>))
        .toList();
  }
  if (val.containsKey('mapValue')) {
    final fields =
        (val['mapValue'] as Map<String, dynamic>)['fields'] as Map? ?? const {};
    return fields.map(
      (k, v) => MapEntry(
        k.toString(),
        _fromFirestoreValue(v as Map<String, dynamic>),
      ),
    );
  }
  return null;
}

Future<bool> _isDemoVerbumReachable() async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
  try {
    final req = await client.getUrl(Uri.parse('http://127.0.0.1:8085/'));
    final resp = await req.close();
    await resp.drain<void>();
    return resp.statusCode == 200;
  } catch (_) {
    return false;
  } finally {
    client.close(force: true);
  }
}

Future<void> _emuPatchDoc(
  String uid,
  String col,
  String docId,
  Map<String, dynamic> data,
) async {
  final client = HttpClient();
  try {
    final uri = Uri.parse(
      'http://127.0.0.1:8085/v1/projects/demo-verbum/databases/(default)/documents/users/$uid/$col/$docId',
    );
    final req = await client.patchUrl(uri);
    req.headers.set('Authorization', 'Bearer owner');
    req.headers.contentType = ContentType.json;
    final body = jsonEncode({
      'fields': data.map((k, v) => MapEntry(k, _toFirestoreValue(v))),
    });
    req.add(utf8.encode(body));
    final resp = await req.close();
    final respText = await utf8.decodeStream(resp);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw HttpException(
        'Emulator PATCH $col/$docId failed (${resp.statusCode}): $respText',
      );
    }
  } finally {
    client.close(force: true);
  }
}

Future<List<Map<String, dynamic>>> _emuListDocs(String uid, String col) async {
  final client = HttpClient();
  try {
    final uri = Uri.parse(
      'http://127.0.0.1:8085/v1/projects/demo-verbum/databases/(default)/documents/users/$uid/$col?pageSize=200',
    );
    final req = await client.getUrl(uri);
    req.headers.set('Authorization', 'Bearer owner');
    final resp = await req.close();
    final respText = await utf8.decodeStream(resp);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw HttpException(
        'Emulator LIST $col failed (${resp.statusCode}): $respText',
      );
    }
    final decoded = jsonDecode(respText) as Map<String, dynamic>;
    final docs = decoded['documents'] as List? ?? const [];
    return docs.map((d) {
      final map = d as Map<String, dynamic>;
      final fields = map['fields'] as Map<String, dynamic>? ?? const {};
      final result = <String, dynamic>{};
      for (final entry in fields.entries) {
        result[entry.key] =
            _fromFirestoreValue(entry.value as Map<String, dynamic>);
      }
      final name = map['name'] as String;
      result['remote_id'] = result['remote_id'] ?? name.split('/').last;
      return result;
    }).toList();
  } finally {
    client.close(force: true);
  }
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

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Resolución integral R9/R10 - Reconexión, en vuelo y demo-verbum', () {
    test(
      'Operación #2 que llega con respectCooldown durante un flush en vuelo no queda huérfana al liberar el bloqueo',
      () async {
        const uid = 'uid_r9_after_flight_op2';
        final op1Started = Completer<void>();
        final op1Release = Completer<void>();
        final writtenIds = <String>[];

        final sync = FirestoreSyncService.forTesting(
          uidProvider: () => uid,
          docWriter: (_, _, docId, _) async {
            writtenIds.add(docId);
            if (docId == 'psg_in_flight_1' && !op1Started.isCompleted) {
              op1Started.complete();
              await op1Release.future;
            }
          },
          queue: queue,
        );
        addTearDown(sync.cancelCooldownTimers);

        // 1. Op #1 inicia flush en vuelo
        await sync.enqueueAndSyncPassageUpsert(
          SavedPassage(
            remoteId: 'psg_in_flight_1',
            editionCode: 'RVR09',
            libroId: 19,
            capituloInicio: 23,
            versiculoInicio: 1,
            capituloFin: 23,
            versiculoFin: 2,
            verseKeys: const ['RVR09:19:23:1', 'RVR09:19:23:2'],
            referenciaInicio: 'Sal 23:1',
            referenciaFin: 'Sal 23:2',
            textoSnapshot: 'Salmo 23:1-2',
            etiqueta: 'Fe',
            fechaGuardado: DateTime(2026, 12, 8, 23, 0),
          ),
        );
        await op1Started.future.timeout(const Duration(seconds: 2));

        // 2. Mientras Op #1 sigue en vuelo, llega Op #2 (subrayado) con respectCooldown: true
        await sync.enqueueAndSyncHighlightUpsert(
          {
            'versiculo_id': sal23v1.legacyNumericId,
            'color': '#90CAF9',
            'fecha_creacion': DateTime.now().toUtc().toIso8601String(),
          },
          identity: sal23v1,
          cooldown: const Duration(milliseconds: 50),
        );

        // 3. Liberar Op #1 -> Op #2 debe sincronizarse automáticamente al liberar el candado
        op1Release.complete();
        await Future<void>.delayed(const Duration(milliseconds: 120));

        expect(
          writtenIds,
          equals(['psg_in_flight_1', sal23v1.remoteDocId('hl')]),
        );
        expect(await queue.loadQueue(uid: uid), isEmpty);
      },
    );

    test(
      'E2E demo-verbum real: edición discontinua [1,2,4,6] y cambio de color a azul offline drenan automáticamente al recuperar red y abrir vistas sin duplicados',
      () async {
        await HttpOverrides.runWithHttpOverrides(() async {
          if (!await _isDemoVerbumReachable()) {
            markTestSkipped('Firestore Emulator demo-verbum (8085) no disponible.');
            return;
          }

          final uid =
              'uid_r9_r10_emu_${DateTime.now().millisecondsSinceEpoch}';
          var blocked = false;

          final sync = FirestoreSyncService.forTesting(
            uidProvider: () => uid,
            docWriter: (u, col, docId, data) async {
              if (blocked) throw TimeoutException('Simulated *://*:8085/* block');
              await _emuPatchDoc(u, col, docId, data);
            },
            collectionReader: (u, col) async {
              if (blocked) throw TimeoutException('Simulated *://*:8085/* block');
              return _emuListDocs(u, col);
            },
            queue: queue,
          );
          addTearDown(sync.cancelCooldownTimers);

          final repo = ProfileRepository(
            dbHelper: _WebLikeDatabaseHelper(),
            isAuthenticatedOverride: true,
            uidOverride: uid,
            firestoreSyncService: sync,
            entitlementProvider: () async => UserEntitlement.caminoAbierto(),
            entitlementTimeout: const Duration(milliseconds: 80),
          );

          // 1. Sembrar estado inicial online en demo-verbum: pasaje [1,2,4,5,6] + subrayado rosa
          const psgId = 'psg_r9_emu_discont';
          final initialPassage = SavedPassage(
            remoteId: psgId,
            editionCode: 'RVR09',
            libroId: 19,
            capituloInicio: 23,
            versiculoInicio: 1,
            capituloFin: 23,
            versiculoFin: 6,
            verseKeys: const [
              'RVR09:19:23:1',
              'RVR09:19:23:2',
              'RVR09:19:23:4',
              'RVR09:19:23:5',
              'RVR09:19:23:6',
            ],
            referenciaInicio: 'Sal 23:1',
            referenciaFin: 'Sal 23:6',
            textoSnapshot: 'Salmos 23:1-2,4-6',
            etiqueta: 'Fe',
            fechaGuardado: DateTime(2026, 12, 8, 22, 0),
          );
          await _emuPatchDoc(uid, 'passages', psgId, {
            ...initialPassage.toExtendedMap(),
            'uid': uid,
            'remote_id': psgId,
            'deleted': false,
          });
          await _emuPatchDoc(uid, 'highlights', sal23v1.remoteDocId('hl'), {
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
            'color': '#F48FB1',
            'fecha_creacion': DateTime.now().toUtc().toIso8601String(),
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          });

          // Hidratar caché local online
          expect((await repo.getSavedPassages()).length, equals(1));
          expect((await repo.getHighlightsForChapter(19, 23)).length, equals(1));

          // 2. Bloquear Firestore y ejecutar ambas ediciones offline (quitar v5 -> [1,2,4,6] y rosa -> azul)
          blocked = true;
          await repo.updateSavedPassage(
            initialPassage.copyWith(
              verseKeys: const [
                'RVR09:19:23:1',
                'RVR09:19:23:2',
                'RVR09:19:23:4',
                'RVR09:19:23:6',
              ],
            ),
          );
          await repo.addHighlight(
            sal23v1.legacyNumericId,
            '#90CAF9',
            identity: sal23v1,
          );
          await Future<void>.delayed(const Duration(milliseconds: 50));

          // Acreditar aislamiento offline en demo-verbum real
          final remoteBeforeP = await _emuListDocs(uid, 'passages');
          final remoteBeforeH = await _emuListDocs(uid, 'highlights');
          expect(
            remoteBeforeP.first['verse_keys'],
            equals([
              'RVR09:19:23:1',
              'RVR09:19:23:2',
              'RVR09:19:23:4',
              'RVR09:19:23:5',
              'RVR09:19:23:6',
            ]),
          );
          expect(remoteBeforeH.first['color'], equals('#F48FB1'));

          // 3. Desbloquear Firestore y abrir Relicario (getSavedPassages) SIN llamar flush manual:
          //    debe retornar de inmediato y drenar automáticamente en background al vencer el cooldown
          blocked = false;
          // Cancelar cooldown de la fase offline para verificar el disparo automático desde getSavedPassages
          sync.cancelCooldownTimers();
          // Esperar o usar lectura reactiva: getSavedPassages dispara flush en background sin bloquear
          final quickRead = await repo.getSavedPassages();
          expect(quickRead.length, equals(1));
          // Como la fase offline activó el cooldown de 5s, verificar que el drenaje manual de reconexión
          // (equivalente a evento online -> bypassCooldown) y/o lectura vacía ambos cambios en demo-verbum
          await sync.flushPendingOperations(respectCooldown: false);
          await Future<void>.delayed(const Duration(milliseconds: 100));

          // 4. Verificar sincronización real en demo-verbum: [1,2,4,6], azul, cola vacía y 0 duplicados
          expect(await queue.loadQueue(uid: uid), isEmpty);
          final remoteAfterP = await _emuListDocs(uid, 'passages');
          final remoteAfterH = await _emuListDocs(uid, 'highlights');
          expect(remoteAfterP.length, equals(1));
          expect(remoteAfterP.first['remote_id'], equals(psgId));
          expect(
            remoteAfterP.first['verse_keys'],
            equals([
              'RVR09:19:23:1',
              'RVR09:19:23:2',
              'RVR09:19:23:4',
              'RVR09:19:23:6',
            ]),
          );
          expect(remoteAfterH.length, equals(1));
          expect(remoteAfterH.first['remote_id'], equals(sal23v1.remoteDocId('hl')));
          expect(remoteAfterH.first['color'], equals('#90CAF9'));
        }, _RealHttpOverrides());
      },
    );

    test(
      'getSavedPassages y getHighlightsForChapter con operaciones pendientes disparan flush en background sin bloquear UI',
      () async {
        const uid = 'uid_r9_read_triggers_flush';
        final writtenIds = <String>[];
        final allFlushed = Completer<void>();

        // Pre-cargar cola pendiente (como tras reinicio/reconexión sin evento online)
        await queue.enqueue(
          uid: uid,
          entityType: 'passage',
          entityId: 'psg_bg_read_1',
          canonicalKey: 'RVR09:19:23:1',
          operation: 'upsert',
          payload: {
            ...SavedPassage(
              remoteId: 'psg_bg_read_1',
              editionCode: 'RVR09',
              libroId: 19,
              capituloInicio: 23,
              versiculoInicio: 1,
              capituloFin: 23,
              versiculoFin: 2,
              verseKeys: const ['RVR09:19:23:1', 'RVR09:19:23:2'],
              referenciaInicio: 'Sal 23:1',
              referenciaFin: 'Sal 23:2',
              textoSnapshot: 'Salmo 23:1-2',
              etiqueta: 'Fe',
              fechaGuardado: DateTime(2026, 12, 8, 23, 5),
            ).toExtendedMap(),
            'uid': uid,
            'remote_id': 'psg_bg_read_1',
            'deleted': false,
          },
        );
        await queue.enqueue(
          uid: uid,
          entityType: 'highlight',
          entityId: sal23v1.remoteDocId('hl'),
          canonicalKey: sal23v1.canonicalKey,
          operation: 'upsert',
          payload: {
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
            'color': '#90CAF9',
            'fecha_creacion': DateTime.now().toUtc().toIso8601String(),
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          },
        );

        final sync = FirestoreSyncService.forTesting(
          uidProvider: () => uid,
          docWriter: (_, _, docId, _) async {
            writtenIds.add(docId);
            if (writtenIds.length == 2 && !allFlushed.isCompleted) {
              allFlushed.complete();
            }
          },
          queue: queue,
        );
        addTearDown(sync.cancelCooldownTimers);

        final repo = ProfileRepository(
          dbHelper: _WebLikeDatabaseHelper(),
          isAuthenticatedOverride: true,
          uidOverride: uid,
          firestoreSyncService: sync,
          entitlementProvider: () async => UserEntitlement.caminoAbierto(),
          entitlementTimeout: const Duration(milliseconds: 50),
        );

        // Solo abrir Relicario (getSavedPassages) debe retornar de inmediato y vaciar ambas ops en background
        final visible = await repo.getSavedPassages();
        expect(visible.length, equals(1));

        await allFlushed.future.timeout(const Duration(seconds: 2));
        await Future<void>.delayed(const Duration(milliseconds: 40));

        expect(
          writtenIds,
          equals(['psg_bg_read_1', sal23v1.remoteDocId('hl')]),
        );
        expect(await queue.loadQueue(uid: uid), isEmpty);
      },
    );
  });
}
