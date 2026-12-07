import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:verbum/core/database/database_helper.dart';
import 'package:verbum/core/database/schema.dart';
import 'package:verbum/core/utils/verse_identity.dart';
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

  test('Migra base SQLite real v1 -> v3 preservando datos, registros ambiguos intactos, columnas v2/v3 y sync_queue sin duplicar al reabrir', () async {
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

    // 3. Verificar versión de esquema actualizada a v3
    expect(await v2Db.getVersion(), DatabaseSchema.version);
    expect(DatabaseSchema.version, 3);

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

    // 5. Verificar nuevas columnas agregadas por migrationV1ToV2 y migrationV2ToV3
    final passageCols = await _getColumns(v2Db, 'pasajes_guardados');
    expect(passageCols, containsAll(['remote_id', 'updated_at', 'deleted_at']));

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

  test('Instalación limpia v3 crea columnas de identidad canónica e índices en notas y subrayados', () async {
    final cleanPath = p.join(tempDir.path, 'verbum_v3_clean.db');
    final db = await DatabaseHelper.instance.openAtPath(cleanPath);

    expect(await db.getVersion(), 3);

    final highlightCols = await _getColumns(db, 'subrayados');
    expect(highlightCols, containsAll(['versiculo_id', 'remote_id', ..._v3IdentityColumns]));

    final noteCols = await _getColumns(db, 'notas');
    expect(noteCols, containsAll(['versiculo_id', 'remote_id', ..._v3IdentityColumns]));

    final indexes = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='index' AND name IN ('idx_subrayados_canonical_key', 'idx_notas_canonical_key')",
    );
    expect(indexes.length, 2);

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

  test('Migra base SQLite real v2 -> v3 conservando datos, sync_queue y registros ambiguos intactos', () async {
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

    // Ejecutar migración real v2 -> v3
    final v3Db = await DatabaseHelper.instance.openAtPath(v2Path);
    expect(await v3Db.getVersion(), 3);

    final highlightCols = await _getColumns(v3Db, 'subrayados');
    final noteCols = await _getColumns(v3Db, 'notas');
    expect(highlightCols, containsAll(_v3IdentityColumns));
    expect(noteCols, containsAll(_v3IdentityColumns));

    final highlights = await v3Db.query('subrayados', orderBy: 'id ASC');
    final notes = await v3Db.query('notas', orderBy: 'id ASC');
    final queue = await v3Db.query('sync_queue');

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

    await v3Db.close();

    // Reapertura idempotente sin duplicaciones
    final reopened = await DatabaseHelper.instance.openAtPath(v2Path);
    expect(await reopened.getVersion(), 3);
    expect((await reopened.query('subrayados')).length, 2);
    expect((await reopened.query('notas')).length, 1);
    expect((await reopened.query('sync_queue')).length, 1);
    await reopened.close();
  });
}
