import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:verbum/core/database/database_helper.dart';
import 'package:verbum/core/database/schema.dart';
import 'package:verbum/core/utils/verse_identity.dart';
import 'package:verbum/features/profile/models/saved_passage.dart';
import 'package:verbum/features/profile/models/user_annotation.dart';

const List<String> _v3IdentityColumns = [
  'canonical_key',
  'edition_code',
  'schema_version',
  'libro_id',
  'capitulo',
  'versiculo',
];

/// Esquema v2 previo a v3 (con remote_id/updated_at/deleted_at y sync_queue, sin columnas de identidad v3).
const List<String> _schemaV2Statements = [
  '''
  CREATE TABLE pasajes_guardados (
    id INTEGER PRIMARY KEY,
    remote_id TEXT,
    perfil_id INTEGER,
    titulo TEXT,
    referencia_inicio TEXT,
    referencia_fin TEXT,
    libro_id INTEGER,
    capitulo_inicio INTEGER,
    versiculo_inicio INTEGER,
    capitulo_fin INTEGER,
    versiculo_fin INTEGER,
    texto_snapshot TEXT,
    etiqueta TEXT,
    color TEXT,
    fecha_guardado DATETIME,
    updated_at DATETIME,
    deleted_at DATETIME
  );
  ''',
  '''
  CREATE TABLE subrayados (
    id INTEGER PRIMARY KEY,
    remote_id TEXT,
    perfil_id INTEGER,
    versiculo_id INTEGER,
    color TEXT,
    fecha_creacion DATETIME,
    updated_at DATETIME,
    deleted_at DATETIME
  );
  ''',
  '''
  CREATE TABLE notas (
    id INTEGER PRIMARY KEY,
    remote_id TEXT,
    perfil_id INTEGER,
    versiculo_id INTEGER,
    contenido TEXT,
    fecha_creacion DATETIME,
    fecha_modificacion DATETIME,
    deleted_at DATETIME
  );
  ''',
  '''
  CREATE TABLE sync_queue (
    id TEXT PRIMARY KEY,
    entity_type TEXT NOT NULL,
    entity_id TEXT NOT NULL,
    operation TEXT NOT NULL,
    payload TEXT NOT NULL,
    retry_count INTEGER DEFAULT 0,
    last_error TEXT,
    created_at DATETIME NOT NULL,
    updated_at DATETIME NOT NULL
  );
  ''',
];

/// Esquema original v1 (sin columnas remote_id/updated_at/deleted_at ni tabla sync_queue)
/// usado únicamente en un archivo temporal para validar la migración real v1 -> v2.
const List<String> _schemaV1Statements = [
  '''
  CREATE TABLE pasajes_guardados (
    id INTEGER PRIMARY KEY,
    perfil_id INTEGER,
    titulo TEXT,
    referencia_inicio TEXT,
    referencia_fin TEXT,
    libro_id INTEGER,
    capitulo_inicio INTEGER,
    versiculo_inicio INTEGER,
    capitulo_fin INTEGER,
    versiculo_fin INTEGER,
    texto_snapshot TEXT,
    etiqueta TEXT,
    color TEXT,
    fecha_guardado DATETIME
  );
  ''',
  '''
  CREATE TABLE subrayados (
    id INTEGER PRIMARY KEY,
    perfil_id INTEGER,
    versiculo_id INTEGER,
    color TEXT,
    fecha_creacion DATETIME
  );
  ''',
  '''
  CREATE TABLE notas (
    id INTEGER PRIMARY KEY,
    perfil_id INTEGER,
    versiculo_id INTEGER,
    contenido TEXT,
    fecha_creacion DATETIME,
    fecha_modificacion DATETIME
  );
  ''',
  '''
  CREATE TABLE historial_lectura (
    id INTEGER PRIMARY KEY,
    perfil_id INTEGER,
    libro_id INTEGER,
    capitulo INTEGER,
    versiculo_inicio INTEGER,
    versiculo_fin INTEGER,
    fecha DATETIME
  );
  ''',
];

Future<Set<String>> _getColumns(Database db, String table) async {
  final info = await db.rawQuery('PRAGMA table_info($table)');
  return info.map((row) => row['name'] as String).toSet();
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tempDir;
  late String dbPath;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('verbum_sqlite_mig_test_');
    dbPath = p.join(tempDir.path, 'verbum_v1_fixture.db');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('Migra base SQLite real v1 -> v4 preservando datos, registros ambiguos intactos, columnas v2/v3/v4 y sync_queue sin duplicar al reabrir', () async {
    // 1. Crear base v1 real con datos ficticios representativos de Verbum v1.1
    final v1Db = await openDatabase(
      dbPath,
      version: 1,
      onCreate: (db, version) async {
        for (final sql in _schemaV1Statements) {
          await db.execute(sql);
        }
      },
    );

    await v1Db.insert('pasajes_guardados', {
      'id': 1,
      'perfil_id': 1,
      'titulo': 'El Buen Pastor',
      'referencia_inicio': 'Sal 23:1',
      'libro_id': 19,
      'capitulo_inicio': 23,
      'versiculo_inicio': 1,
      'texto_snapshot': 'Jehová es mi pastor; nada me faltará.',
      'etiqueta': 'Paz',
      'color': '#2E7D32',
      'fecha_guardado': '2026-10-01T09:00:00.000Z',
    });
    await v1Db.insert('pasajes_guardados', {
      'id': 2,
      'perfil_id': 1,
      'titulo': 'Amor de Dios',
      'referencia_inicio': 'Jn 3:16',
      'libro_id': 43,
      'capitulo_inicio': 3,
      'versiculo_inicio': 16,
      'texto_snapshot': 'Porque de tal manera amó Dios al mundo...',
      'etiqueta': 'Amor',
      'color': '#C9A227',
      'fecha_guardado': '2026-10-02T10:30:00.000Z',
    });

    await v1Db.insert('notas', {
      'id': 1,
      'perfil_id': 1,
      'versiculo_id': 19023001,
      'contenido': 'Reflexión personal sobre la confianza en Dios.',
      'fecha_creacion': '2026-10-01T09:05:00.000Z',
      'fecha_modificacion': '2026-10-01T09:05:00.000Z',
    });
    await v1Db.insert('notas', {
      'id': 2,
      'perfil_id': 1,
      'versiculo_id': 43003016,
      'contenido': 'Versículo central del Evangelio.',
      'fecha_creacion': '2026-10-02T10:35:00.000Z',
      'fecha_modificacion': '2026-10-02T10:35:00.000Z',
    });
    // Registro histórico ambiguo (Salmos 101:1 vs Proverbios 1:1 -> 2001001)
    await v1Db.insert('notas', {
      'id': 3,
      'perfil_id': 1,
      'versiculo_id': 2001001,
      'contenido': 'Nota histórica ambigua que debe permanecer intacta.',
      'fecha_creacion': '2026-10-03T11:00:00.000Z',
      'fecha_modificacion': '2026-10-03T11:00:00.000Z',
    });

    await v1Db.insert('subrayados', {
      'id': 1,
      'perfil_id': 1,
      'versiculo_id': 19023001,
      'color': '#C9A227',
      'fecha_creacion': '2026-10-01T09:02:00.000Z',
    });
    await v1Db.insert('subrayados', {
      'id': 2,
      'perfil_id': 1,
      'versiculo_id': 43003016,
      'color': '#2E7D32',
      'fecha_creacion': '2026-10-02T10:31:00.000Z',
    });
    // Subrayado histórico ambiguo (2001001)
    await v1Db.insert('subrayados', {
      'id': 3,
      'perfil_id': 1,
      'versiculo_id': 2001001,
      'color': '#FFEB3B',
      'fecha_creacion': '2026-10-03T11:01:00.000Z',
    });

    await v1Db.insert('historial_lectura', {
      'id': 1,
      'perfil_id': 1,
      'libro_id': 1,
      'capitulo': 1,
      'fecha': '2026-10-01T08:00:00.000Z',
    });
    await v1Db.insert('historial_lectura', {
      'id': 2,
      'perfil_id': 1,
      'libro_id': 19,
      'capitulo': 23,
      'fecha': '2026-10-02T08:00:00.000Z',
    });
    await v1Db.insert('historial_lectura', {
      'id': 3,
      'perfil_id': 1,
      'libro_id': 43,
      'capitulo': 3,
      'fecha': '2026-10-03T08:00:00.000Z',
    });

    await v1Db.close();

    // 2. Ejecutar migración real mediante DatabaseHelper
    final v2Db = await DatabaseHelper.instance.openAtPath(dbPath);

    // 3. Verificar versión de esquema actualizada a v4
    expect(await v2Db.getVersion(), DatabaseSchema.version);
    expect(DatabaseSchema.version, 4);

    // 4. Verificar conservación exacta de todos los datos originales v1
    final passages = await v2Db.query('pasajes_guardados', orderBy: 'id ASC');
    final notes = await v2Db.query('notas', orderBy: 'id ASC');
    final highlights = await v2Db.query('subrayados', orderBy: 'id ASC');
    final history = await v2Db.query('historial_lectura', orderBy: 'id ASC');

    expect(passages.length, 2);
    expect(passages[0]['titulo'], 'El Buen Pastor');
    expect(passages[1]['referencia_inicio'], 'Jn 3:16');
    expect(notes.length, 3);
    expect(notes[0]['contenido'], contains('confianza en Dios'));
    expect(highlights.length, 3);
    expect(history.length, 3);

    // 4b. Verificar que registros ambiguos (2001001) permanecen intactos y sin conversión automática
    final ambiguousNote = notes[2];
    expect(ambiguousNote['versiculo_id'], 2001001);
    for (final col in _v3IdentityColumns) {
      expect(ambiguousNote[col], isNull, reason: 'Nota ambigua no debe autoasignar $col');
    }
    final parsedAmbiguousNote = UserNote.fromMap(ambiguousNote);
    expect(parsedAmbiguousNote.canonicalKey, isNull);
    expect(parsedAmbiguousNote.identity, isNull);

    final ambiguousHl = highlights[2];
    expect(ambiguousHl['versiculo_id'], 2001001);
    for (final col in _v3IdentityColumns) {
      expect(ambiguousHl[col], isNull, reason: 'Subrayado ambiguo no debe autoasignar $col');
    }
    final parsedAmbiguousHl = UserHighlight.fromMap(ambiguousHl);
    expect(parsedAmbiguousHl.canonicalKey, isNull);
    expect(parsedAmbiguousHl.identity, isNull);

    // 5. Verificar nuevas columnas agregadas por migrationV1ToV2, v2->v3 y v3->v4
    final passageCols = await _getColumns(v2Db, 'pasajes_guardados');
    expect(passageCols, containsAll(['remote_id', 'updated_at', 'deleted_at', 'verse_keys_json']));
    expect(passages[0]['verse_keys_json'], isNull);
    expect(passages[1]['verse_keys_json'], isNull);

    final highlightCols = await _getColumns(v2Db, 'subrayados');
    expect(highlightCols, containsAll(['remote_id', 'updated_at', 'deleted_at', ..._v3IdentityColumns]));

    final noteCols = await _getColumns(v2Db, 'notas');
    expect(noteCols, containsAll(['remote_id', 'deleted_at', ..._v3IdentityColumns]));

    // 6. Verificar existencia y operación CRUD de tabla sync_queue
    final tables = await v2Db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' AND name='sync_queue'",
    );
    expect(tables.length, 1);

    await v2Db.insert('sync_queue', {
      'id': 'op_mig_1',
      'entity_type': 'passage',
      'entity_id': 'psg_uuid_1',
      'operation': 'upsert',
      'payload': '{"titulo":"El Buen Pastor"}',
      'retry_count': 0,
      'created_at': '2026-11-07T12:00:00.000Z',
      'updated_at': '2026-11-07T12:00:00.000Z',
    });
    final queueRows = await v2Db.query('sync_queue');
    expect(queueRows.length, 1);
    expect(queueRows.first['entity_id'], 'psg_uuid_1');

    await v2Db.close();

    // 7. Reapertura de la base migrada: sin errores y sin duplicación de registros
    final reopenedDb = await DatabaseHelper.instance.openAtPath(dbPath);
    expect(await reopenedDb.getVersion(), DatabaseSchema.version);
    expect((await reopenedDb.query('pasajes_guardados')).length, 2);
    expect((await reopenedDb.query('notas')).length, 3);
    expect((await reopenedDb.query('subrayados')).length, 3);
    expect((await reopenedDb.query('historial_lectura')).length, 3);
    expect((await reopenedDb.query('sync_queue')).length, 1);
    await reopenedDb.close();
  });

  test('Instalación limpia v4 crea columnas de identidad canónica, verse_keys_json e índices', () async {
    final cleanPath = p.join(tempDir.path, 'verbum_v4_clean.db');
    final db = await DatabaseHelper.instance.openAtPath(cleanPath);

    expect(await db.getVersion(), 4);

    final passageCols = await _getColumns(db, 'pasajes_guardados');
    expect(passageCols, containsAll(['remote_id', 'updated_at', 'deleted_at', 'verse_keys_json']));

    final highlightCols = await _getColumns(db, 'subrayados');
    expect(highlightCols, containsAll(['versiculo_id', 'remote_id', ..._v3IdentityColumns]));

    final noteCols = await _getColumns(db, 'notas');
    expect(noteCols, containsAll(['versiculo_id', 'remote_id', ..._v3IdentityColumns]));

    final indexes = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='index' AND name IN "
      "('idx_pasajes_perfil', 'idx_pasajes_etiqueta', 'idx_subrayados_canonical_key', 'idx_notas_canonical_key')",
    );
    expect(indexes.length, 4);

    // Verificar persistencia de pasaje discontinuo (verse_keys_json) e histórico (NULL)
    await db.insert('pasajes_guardados', {
      'id': 1,
      'remote_id': 'psg_clean_discont',
      'perfil_id': 1,
      'titulo': 'Salmo 23 selecto',
      'referencia_inicio': 'Sal 23:1',
      'referencia_fin': 'Sal 23:6',
      'libro_id': 19,
      'capitulo_inicio': 23,
      'versiculo_inicio': 1,
      'capitulo_fin': 23,
      'versiculo_fin': 6,
      'texto_snapshot': '1 JEHOVÁ es mi pastor... 6 Ciertamente...',
      'etiqueta': 'Paz',
      'color': '#2E7D32',
      'fecha_guardado': '2026-12-07T12:00:00.000Z',
      'verse_keys_json': jsonEncode([
        'RVR09:19:23:1',
        'RVR09:19:23:2',
        'RVR09:19:23:4',
        'RVR09:19:23:5',
        'RVR09:19:23:6',
      ]),
    });
    final storedPassages = await db.query('pasajes_guardados', orderBy: 'id ASC');
    expect(storedPassages.length, 1);
    final parsedDiscont = SavedPassage.fromMap(storedPassages.first);
    expect(parsedDiscont.referenciaCompleta, 'Sal 23:1-2,4-6');
    expect(parsedDiscont.isDiscontinuous, isTrue);

    // Verificar inserción y lectura compatible con UserHighlight / UserNote (contrato histórico y extendido)
    final now = DateTime.utc(2026, 12, 6, 15, 0, 0);
    final psalmIdentity = VerseIdentity(editionCode: 'RVR09', libroId: 19, capitulo: 101, versiculo: 1);
    final provIdentity = VerseIdentity(editionCode: 'RVR09', libroId: 20, capitulo: 1, versiculo: 1);

    final hlPsalm = UserHighlight.withIdentity(
      id: 1,
      identity: psalmIdentity,
      color: '#FFEB3B',
      fechaCreacion: now,
    );
    final hlProv = UserHighlight.withIdentity(
      id: 2,
      identity: provIdentity,
      color: '#4CAF50',
      fechaCreacion: now,
    );

    await db.insert('subrayados', hlPsalm.toExtendedMap());
    await db.insert('subrayados', hlProv.toExtendedMap());

    // También debe aceptar el contrato toMap() histórico sin columnas v3
    final legacyNote = UserNote(
      id: 1,
      versiculoId: 2001001,
      contenido: 'Contrato toMap() histórico intacto',
      fechaCreacion: now,
      fechaModificacion: now,
    );
    await db.insert('notas', legacyNote.toMap());

    final storedHls = (await db.query('subrayados', orderBy: 'id ASC'))
        .map((m) => UserHighlight.fromMap(m))
        .toList();
    expect(storedHls.length, 2);
    expect(storedHls[0].canonicalKey, 'RVR09:19:101:1');
    expect(storedHls[1].canonicalKey, 'RVR09:20:1:1');
    expect(storedHls[0].versiculoId, 2001001);
    expect(storedHls[1].versiculoId, 2001001);

    final storedNotes = (await db.query('notas', orderBy: 'id ASC'))
        .map((m) => UserNote.fromMap(m))
        .toList();
    expect(storedNotes.length, 1);
    expect(storedNotes.first.versiculoId, 2001001);
    expect(storedNotes.first.canonicalKey, isNull);

    await db.close();
  });

  test('Migra base SQLite real v2 -> v4 conservando datos, sync_queue, registros ambiguos y verse_keys_json = NULL', () async {
    final v2Path = p.join(tempDir.path, 'verbum_v2_fixture.db');
    final v2Db = await openDatabase(
      v2Path,
      version: 2,
      onCreate: (db, version) async {
        for (final sql in _schemaV2Statements) {
          await db.execute(sql);
        }
      },
    );

    await v2Db.insert('pasajes_guardados', {
      'id': 1,
      'remote_id': 'psg_v2_sal23',
      'perfil_id': 1,
      'titulo': 'Salmo 23 v2',
      'referencia_inicio': 'Sal 23:1',
      'referencia_fin': 'Sal 23:6',
      'libro_id': 19,
      'capitulo_inicio': 23,
      'versiculo_inicio': 1,
      'capitulo_fin': 23,
      'versiculo_fin': 6,
      'texto_snapshot': 'JEHOVÁ es mi pastor...',
      'etiqueta': 'Paz',
      'color': '#2E7D32',
      'fecha_guardado': '2026-11-01T09:00:00.000Z',
      'updated_at': '2026-11-01T09:00:00.000Z',
    });

    await v2Db.insert('subrayados', {
      'id': 1,
      'remote_id': 'hl_v_101001',
      'perfil_id': 1,
      'versiculo_id': 101001,
      'color': '#FFEB3B',
      'fecha_creacion': '2026-11-01T10:00:00.000Z',
      'updated_at': '2026-11-01T10:00:00.000Z',
    });
    await v2Db.insert('subrayados', {
      'id': 2,
      'remote_id': 'hl_v_2001001',
      'perfil_id': 1,
      'versiculo_id': 2001001,
      'color': '#2196F3',
      'fecha_creacion': '2026-11-02T10:00:00.000Z',
      'updated_at': '2026-11-02T10:00:00.000Z',
    });
    await v2Db.insert('notas', {
      'id': 1,
      'remote_id': 'note_v2_ambig',
      'perfil_id': 1,
      'versiculo_id': 2001001,
      'contenido': 'Nota v2 en versículo ambiguo',
      'fecha_creacion': '2026-11-02T10:05:00.000Z',
      'fecha_modificacion': '2026-11-02T10:05:00.000Z',
    });
    await v2Db.insert('sync_queue', {
      'id': 'op_v2_1',
      'entity_type': 'note',
      'entity_id': 'note_v2_ambig',
      'operation': 'upsert',
      'payload': '{"versiculo_id":2001001}',
      'retry_count': 0,
      'created_at': '2026-11-02T10:05:00.000Z',
      'updated_at': '2026-11-02T10:05:00.000Z',
    });
    await v2Db.close();

    // Ejecutar migración real v2 -> v4
    final v4Db = await DatabaseHelper.instance.openAtPath(v2Path);
    expect(await v4Db.getVersion(), 4);

    final passageCols = await _getColumns(v4Db, 'pasajes_guardados');
    final highlightCols = await _getColumns(v4Db, 'subrayados');
    final noteCols = await _getColumns(v4Db, 'notas');
    expect(passageCols, contains('verse_keys_json'));
    expect(highlightCols, containsAll(_v3IdentityColumns));
    expect(noteCols, containsAll(_v3IdentityColumns));

    final passages = await v4Db.query('pasajes_guardados', orderBy: 'id ASC');
    final highlights = await v4Db.query('subrayados', orderBy: 'id ASC');
    final notes = await v4Db.query('notas', orderBy: 'id ASC');
    final queue = await v4Db.query('sync_queue');

    expect(passages.length, 1);
    expect(passages.first['remote_id'], 'psg_v2_sal23');
    expect(passages.first['verse_keys_json'], isNull);

    expect(highlights.length, 2);
    expect(highlights[0]['versiculo_id'], 101001);
    expect(highlights[0]['remote_id'], 'hl_v_101001');
    expect(highlights[1]['versiculo_id'], 2001001);
    for (final col in _v3IdentityColumns) {
      expect(highlights[0][col], isNull);
      expect(highlights[1][col], isNull);
    }

    expect(notes.length, 1);
    expect(notes[0]['versiculo_id'], 2001001);
    expect(notes[0]['remote_id'], 'note_v2_ambig');
    for (final col in _v3IdentityColumns) {
      expect(notes[0][col], isNull);
    }

    expect(queue.length, 1);
    expect(queue.first['id'], 'op_v2_1');

    await v4Db.close();

    // Reapertura idempotente sin duplicaciones
    final reopened = await DatabaseHelper.instance.openAtPath(v2Path);
    expect(await reopened.getVersion(), 4);
    expect((await reopened.query('pasajes_guardados')).length, 1);
    expect((await reopened.query('subrayados')).length, 2);
    expect((await reopened.query('notas')).length, 1);
    expect((await reopened.query('sync_queue')).length, 1);
    await reopened.close();
  });

  test('Migra base SQLite real v3 -> v4 conservando pasajes históricos con verse_keys_json = NULL, metadatos, índices y sync_queue', () async {
    final v3Path = p.join(tempDir.path, 'verbum_v3_fixture.db');
    final v3Db = await openDatabase(
      v3Path,
      version: 3,
      onCreate: (db, version) async {
        for (final sql in _schemaV2Statements) {
          await db.execute(sql);
        }
        await db.execute(DatabaseSchema.createIndexPasajesPerfil);
        await db.execute(DatabaseSchema.createIndexPasajesEtiqueta);
        for (final sql in DatabaseSchema.migrationV2ToV3) {
          await db.execute(sql);
        }
      },
    );

    await v3Db.insert('pasajes_guardados', {
      'id': 1,
      'remote_id': 'psg_v3_sal23',
      'perfil_id': 1,
      'titulo': 'Salmo 23 completo',
      'referencia_inicio': 'Sal 23:1',
      'referencia_fin': 'Sal 23:6',
      'libro_id': 19,
      'capitulo_inicio': 23,
      'versiculo_inicio': 1,
      'capitulo_fin': 23,
      'versiculo_fin': 6,
      'texto_snapshot': '1 JEHOVÁ es mi pastor...',
      'etiqueta': 'Paz',
      'color': '#2E7D32',
      'fecha_guardado': '2026-12-06T10:00:00.000Z',
      'updated_at': '2026-12-06T10:05:00.000Z',
    });
    await v3Db.insert('subrayados', {
      'id': 1,
      'remote_id': 'hl_RVR09_20_1_1',
      'perfil_id': 1,
      'versiculo_id': 2001001,
      'color': '#A5D6A7',
      'fecha_creacion': '2026-12-06T10:10:00.000Z',
      'canonical_key': 'RVR09:20:1:1',
      'edition_code': 'RVR09',
      'schema_version': 2,
      'libro_id': 20,
      'capitulo': 1,
      'versiculo': 1,
    });
    await v3Db.insert('notas', {
      'id': 1,
      'remote_id': 'note_v3_sal101_7',
      'perfil_id': 1,
      'versiculo_id': 2001007,
      'contenido': 'Nota v3 canónica',
      'fecha_creacion': '2026-12-06T10:15:00.000Z',
      'fecha_modificacion': '2026-12-06T10:15:00.000Z',
      'canonical_key': 'RVR09:19:101:7',
      'edition_code': 'RVR09',
      'schema_version': 2,
      'libro_id': 19,
      'capitulo': 101,
      'versiculo': 7,
    });
    await v3Db.insert('sync_queue', {
      'id': 'op_v3_1',
      'entity_type': 'passage',
      'entity_id': 'psg_v3_sal23',
      'operation': 'upsert',
      'payload': '{"remote_id":"psg_v3_sal23"}',
      'retry_count': 0,
      'created_at': '2026-12-06T10:05:00.000Z',
      'updated_at': '2026-12-06T10:05:00.000Z',
    });
    await v3Db.close();

    // Ejecutar migración real v3 -> v4
    final v4Db = await DatabaseHelper.instance.openAtPath(v3Path);
    expect(await v4Db.getVersion(), 4);

    final passageCols = await _getColumns(v4Db, 'pasajes_guardados');
    expect(passageCols, contains('verse_keys_json'));

    final passages = await v4Db.query('pasajes_guardados', orderBy: 'id ASC');
    expect(passages.length, 1);
    expect(passages.first['remote_id'], 'psg_v3_sal23');
    expect(passages.first['titulo'], 'Salmo 23 completo');
    expect(passages.first['etiqueta'], 'Paz');
    expect(passages.first['color'], '#2E7D32');
    expect(passages.first['updated_at'], '2026-12-06T10:05:00.000Z');
    expect(passages.first['verse_keys_json'], isNull);

    final parsedHistorical = SavedPassage.fromMap(passages.first);
    expect(parsedHistorical.isHistoricalContinuousRange, isTrue);
    expect(parsedHistorical.verseKeys, isNull);

    final indexes = await v4Db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='index' AND name IN "
      "('idx_pasajes_perfil', 'idx_pasajes_etiqueta', 'idx_subrayados_canonical_key', 'idx_notas_canonical_key')",
    );
    expect(indexes.length, 4);

    final highlights = await v4Db.query('subrayados');
    final notes = await v4Db.query('notas');
    final queue = await v4Db.query('sync_queue');
    expect(highlights.length, 1);
    expect(highlights.first['canonical_key'], 'RVR09:20:1:1');
    expect(notes.length, 1);
    expect(notes.first['canonical_key'], 'RVR09:19:101:7');
    expect(queue.length, 1);
    expect(queue.first['id'], 'op_v3_1');

    await v4Db.close();

    // Reapertura idempotente sin duplicaciones
    final reopened = await DatabaseHelper.instance.openAtPath(v3Path);
    expect(await reopened.getVersion(), 4);
    expect((await reopened.query('pasajes_guardados')).length, 1);
    expect((await reopened.query('subrayados')).length, 1);
    expect((await reopened.query('notas')).length, 1);
    expect((await reopened.query('sync_queue')).length, 1);
    await reopened.close();
  });
}
