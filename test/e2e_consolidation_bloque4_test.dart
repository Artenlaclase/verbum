import 'dart:async';
import 'dart:convert';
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
import 'package:verbum/features/profile/models/saved_passage.dart';

class _RealHttpOverrides extends HttpOverrides {}

class _WebLikeDatabaseHelper implements DatabaseHelper {
  @override
  Future<Database?> get database async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Map<String, dynamic> _toFsVal(dynamic value) {
  if (value == null) return {'nullValue': null};
  if (value is bool) return {'booleanValue': value};
  if (value is int) return {'integerValue': value.toString()};
  if (value is double) return {'doubleValue': value};
  if (value is String) return {'stringValue': value};
  if (value is List) {
    return {'arrayValue': {'values': value.map(_toFsVal).toList()}};
  }
  if (value is Map) {
    return {
      'mapValue': {
        'fields': value.map((k, v) => MapEntry(k.toString(), _toFsVal(v))),
      },
    };
  }
  return {'stringValue': value.toString()};
}

dynamic _fromFsVal(Map<String, dynamic> val) {
  if (val.containsKey('nullValue')) return null;
  if (val.containsKey('booleanValue')) return val['booleanValue'] as bool;
  if (val.containsKey('integerValue')) {
    return int.tryParse(val['integerValue'].toString()) ?? 0;
  }
  if (val.containsKey('doubleValue')) return (val['doubleValue'] as num).toDouble();
  if (val.containsKey('stringValue')) return val['stringValue'] as String;
  if (val.containsKey('arrayValue')) {
    final values =
        (val['arrayValue'] as Map<String, dynamic>)['values'] as List? ?? const [];
    return values.map((e) => _fromFsVal(e as Map<String, dynamic>)).toList();
  }
  if (val.containsKey('mapValue')) {
    final fields =
        (val['mapValue'] as Map<String, dynamic>)['fields'] as Map? ?? const {};
    return fields.map(
      (k, v) => MapEntry(k.toString(), _fromFsVal(v as Map<String, dynamic>)),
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

Future<void> _emuPatch(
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
    req.add(utf8.encode(jsonEncode({
      'fields': data.map((k, v) => MapEntry(k, _toFsVal(v))),
    })));
    final resp = await req.close();
    await resp.drain<void>();
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw HttpException('PATCH $col/$docId failed (${resp.statusCode})');
    }
  } finally {
    client.close(force: true);
  }
}

Future<void> _emuDelete(String uid, String col, String docId) async {
  final client = HttpClient();
  try {
    final uri = Uri.parse(
      'http://127.0.0.1:8085/v1/projects/demo-verbum/databases/(default)/documents/users/$uid/$col/$docId',
    );
    final req = await client.deleteUrl(uri);
    req.headers.set('Authorization', 'Bearer owner');
    final resp = await req.close();
    await resp.drain<void>();
  } finally {
    client.close(force: true);
  }
}

Future<List<Map<String, dynamic>>> _emuList(String uid, String col) async {
  final client = HttpClient();
  try {
    final uri = Uri.parse(
      'http://127.0.0.1:8085/v1/projects/demo-verbum/databases/(default)/documents/users/$uid/$col?pageSize=200',
    );
    final req = await client.getUrl(uri);
    req.headers.set('Authorization', 'Bearer owner');
    final resp = await req.close();
    final text = await utf8.decodeStream(resp);
    final decoded = jsonDecode(text) as Map<String, dynamic>;
    final docs = decoded['documents'] as List? ?? const [];
    return docs.map((d) {
      final map = d as Map<String, dynamic>;
      final fields = map['fields'] as Map<String, dynamic>? ?? const {};
      final result = <String, dynamic>{};
      for (final entry in fields.entries) {
        result[entry.key] = _fromFsVal(entry.value as Map<String, dynamic>);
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
  final sal23v4 = VerseIdentity(
    editionCode: 'RVR09',
    libroId: 19,
    capitulo: 23,
    versiculo: 4,
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    queue.resetTransientState();
  });

  group('Bloque 4 - Consolidación E2E (reconexión sin reinicio, 2 clientes y docs incompatibles)', () {
    test(
      'E2E demo-verbum: reconexión automática en vivo SIN reinicio ni F5 sincroniza pasaje, nota y subrayado con cola vacía y 0 duplicados',
      () async {
        await HttpOverrides.runWithHttpOverrides(() async {
          if (!await _isDemoVerbumReachable()) {
            markTestSkipped('Firestore Emulator demo-verbum (8085) no disponible.');
            return;
          }

          final uid = 'uid_b4_live_reconnect_${DateTime.now().millisecondsSinceEpoch}';
          var blocked = false;
          final nowIso = DateTime.now().toUtc().toIso8601String();

          final sync = FirestoreSyncService.forTesting(
            uidProvider: () => uid,
            docWriter: (u, col, docId, data) async {
              if (blocked) throw TimeoutException('Offline live');
              await _emuPatch(u, col, docId, data);
            },
            collectionReader: (u, col) async {
              if (blocked) throw TimeoutException('Offline live');
              return _emuList(u, col);
            },
            docDeleter: (u, col, docId) async {
              if (blocked) throw TimeoutException('Offline live');
              await _emuDelete(u, col, docId);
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

          final authCtrl = StreamController<String?>.broadcast();
          final connCtrl = StreamController<bool>.broadcast();
          final liveFlushDone = Completer<void>();

          final coordinator = OfflineSyncCoordinator.forTesting(
            authUidStream: authCtrl.stream,
            connectivityStream: connCtrl.stream,
            debounceDuration: const Duration(milliseconds: 10),
            deferredRetryDelays: const [
              Duration(milliseconds: 25),
              Duration(milliseconds: 50),
            ],
            hasPendingEligible: (u) async {
              final ops = await queue.loadQueue(uid: u);
              return ops.any((o) => !o.isDeadLetter && !o.requiresManualReview);
            },
            onFlush: (_) async {
              final count = await sync.flushPendingOperations(respectCooldown: false);
              if (count > 0 && !liveFlushDone.isCompleted) {
                liveFlushDone.complete();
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
          authCtrl.add(uid);
          await Future<void>.delayed(const Duration(milliseconds: 30));

          // 1. Sembrar estado inicial online en demo-verbum
          const psgId = 'psg_b4_live';
          const noteId = 'note_b4_live';
          final basePassage = SavedPassage(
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
            textoSnapshot: 'Salmo 23',
            etiqueta: 'Fe',
            fechaGuardado: DateTime.utc(2026, 12, 8, 22, 0),
          );
          await _emuPatch(uid, 'passages', psgId, {
            ...basePassage.toExtendedMap(),
            'uid': uid,
            'remote_id': psgId,
            'deleted': false,
          });
          await _emuPatch(uid, 'notes', noteId, {
            'uid': uid,
            'remote_id': noteId,
            'perfil_id': 1,
            'versiculo_id': sal23v4.legacyNumericId,
            'canonical_key': sal23v4.canonicalKey,
            'edition_code': 'RVR09',
            'schema_version': 2,
            'libro_id': 19,
            'capitulo': 23,
            'versiculo': 4,
            'contenido': 'Nota base antes de corte',
            'fecha_creacion': nowIso,
            'fecha_modificacion': nowIso,
          });
          await _emuPatch(uid, 'highlights', sal23v1.remoteDocId('hl'), {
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
            'fecha_creacion': nowIso,
            'updated_at': nowIso,
          });

          // Hidratar en la misma sesión
          expect((await repo.getSavedPassages()).length, equals(1));
          expect((await repo.getAllNotes()).length, equals(1));
          expect((await repo.getHighlightsForChapter(19, 23)).length, equals(1));

          // 2. Cortar red y editar pasaje, nota y subrayado en vivo
          blocked = true;
          connCtrl.add(false);
          await repo.updateSavedPassage(
            basePassage.copyWith(
              verseKeys: const [
                'RVR09:19:23:1',
                'RVR09:19:23:2',
                'RVR09:19:23:4',
                'RVR09:19:23:6',
              ],
            ),
          );
          await repo.updateNote(
            remoteId: noteId,
            identity: sal23v4,
            contenido: 'Nota editada offline sin reinicio',
          );
          await repo.addHighlight(
            sal23v1.legacyNumericId,
            '#90CAF9',
            identity: sal23v1,
          );
          await Future<void>.delayed(const Duration(milliseconds: 50));

          // Acreditar que nada llegó aún a demo-verbum
          expect((await _emuList(uid, 'notes')).first['contenido'], equals('Nota base antes de corte'));
          expect((await _emuList(uid, 'highlights')).first['color'], equals('#F48FB1'));

          // 3. Reconectar EN VIVO (sin reiniciar repo ni coordinador)
          blocked = false;
          connCtrl.add(true);
          await liveFlushDone.future.timeout(const Duration(seconds: 3));
          await Future<void>.delayed(const Duration(milliseconds: 80));

          // 4. Cola vacía y los 3 documentos actualizados en demo-verbum sin duplicados
          expect(await queue.loadQueue(uid: uid), isEmpty);
          final pAfter = await _emuList(uid, 'passages');
          final nAfter = await _emuList(uid, 'notes');
          final hAfter = await _emuList(uid, 'highlights');
          expect(pAfter.length, equals(1));
          expect(
            pAfter.first['verse_keys'],
            equals([
              'RVR09:19:23:1',
              'RVR09:19:23:2',
              'RVR09:19:23:4',
              'RVR09:19:23:6',
            ]),
          );
          expect(nAfter.length, equals(1));
          expect(nAfter.first['contenido'], equals('Nota editada offline sin reinicio'));
          expect(hAfter.length, equals(1));
          expect(hAfter.first['color'], equals('#90CAF9'));
        }, _RealHttpOverrides());
      },
    );

    test(
      'Dos clientes independientes: no resurrección de nota/subrayado eliminados, borrado en frío y reconciliación con documentos incompatibles',
      () async {
        const uid = 'uid_b4_two_clients';
        final nowIso = DateTime.now().toUtc().toIso8601String();

        final remoteNotes = <String, Map<String, dynamic>>{
          'note_valid': {
            'uid': uid,
            'remote_id': 'note_valid',
            'perfil_id': 1,
            'versiculo_id': sal23v4.legacyNumericId,
            'canonical_key': sal23v4.canonicalKey,
            'edition_code': 'RVR09',
            'schema_version': 2,
            'libro_id': 19,
            'capitulo': 23,
            'versiculo': 4,
            'contenido': 'Nota válida compartida',
            'fecha_creacion': nowIso,
            'fecha_modificacion': nowIso,
          },
          'note_incompatible': {
            'uid': uid,
            'remote_id': 'note_incompatible',
            'versiculo_id': 'bad_type',
            'contenido': null,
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
          'hl_incompatible': {
            'uid': uid,
            'remote_id': 'hl_incompatible',
            'versiculo_id': 'bad_type',
            'color': null,
          },
        };

        FirestoreSyncService makeClientSync() => FirestoreSyncService.forTesting(
              uidProvider: () => uid,
              collectionReader: (_, col) async {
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
              docDeleter: (_, col, docId) async {
                if (col == 'notes') remoteNotes.remove(docId);
                if (col == 'highlights') remoteHighlights.remove(docId);
              },
              docWriter: (_, _, _, _) async {},
              queue: queue,
            );

        final syncA = makeClientSync();
        final syncB = makeClientSync();
        addTearDown(syncA.cancelCooldownTimers);
        addTearDown(syncB.cancelCooldownTimers);

        final clientA = ProfileRepository(
          dbHelper: _WebLikeDatabaseHelper(),
          isAuthenticatedOverride: true,
          uidOverride: uid,
          firestoreSyncService: syncA,
          entitlementProvider: () async => UserEntitlement.caminoAbierto(),
          entitlementTimeout: const Duration(milliseconds: 50),
        );
        final clientB = ProfileRepository(
          dbHelper: _WebLikeDatabaseHelper(),
          isAuthenticatedOverride: true,
          uidOverride: uid,
          firestoreSyncService: syncB,
          entitlementProvider: () async => UserEntitlement.caminoAbierto(),
          entitlementTimeout: const Duration(milliseconds: 50),
        );

        // 1. Cliente B hidrata: recibe los válidos y aísla los incompatibles sin borrarlos
        expect((await clientB.getAllNotes()).map((n) => n.remoteId).toList(), equals(['note_valid']));
        expect((await clientB.getHighlightsForChapter(19, 23)).length, equals(1));
        expect(remoteNotes.containsKey('note_incompatible'), isTrue);
        expect(remoteHighlights.containsKey('hl_incompatible'), isTrue);

        // 2. Cliente A elimina nota y subrayado válidos
        await clientA.deleteNote(remoteId: 'note_valid', identity: sal23v4);
        await clientA.removeHighlight(sal23v1);
        await syncA.flushPendingOperations(respectCooldown: false);
        await Future<void>.delayed(const Duration(milliseconds: 40));

        // 3. Cliente B refresca: no resucitan los eliminados y los incompatibles siguen intactos
        expect(await clientB.getAllNotes(), isEmpty);
        expect(await clientB.getHighlightsForChapter(19, 23), isEmpty);
        expect(remoteNotes.containsKey('note_incompatible'), isTrue);
        expect(remoteHighlights.containsKey('hl_incompatible'), isTrue);
      },
    );
  });
}
