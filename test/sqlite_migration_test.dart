import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:verbum/core/database/database_helper.dart';
import 'package:verbum/core/database/schema.dart';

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

  test('Migra base SQLite real v1 -> v2 preservando datos, agregando columnas y sync_queue sin duplicar al reabrir', () async {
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

    // 3. Verificar versión de esquema actualizada a v2
    expect(await v2Db.getVersion(), DatabaseSchema.version);
    expect(DatabaseSchema.version, 2);

    // 4. Verificar conservación exacta de todos los datos originales v1
    final passages = await v2Db.query('pasajes_guardados', orderBy: 'id ASC');
    final notes = await v2Db.query('notas', orderBy: 'id ASC');
    final highlights = await v2Db.query('subrayados', orderBy: 'id ASC');
    final history = await v2Db.query('historial_lectura', orderBy: 'id ASC');

    expect(passages.length, 2);
    expect(passages[0]['titulo'], 'El Buen Pastor');
    expect(passages[1]['referencia_inicio'], 'Jn 3:16');
    expect(notes.length, 2);
    expect(notes[0]['contenido'], contains('confianza en Dios'));
    expect(highlights.length, 2);
    expect(history.length, 3);

    // 5. Verificar nuevas columnas agregadas por migrationV1ToV2
    final passageCols = await _getColumns(v2Db, 'pasajes_guardados');
    expect(passageCols, containsAll(['remote_id', 'updated_at', 'deleted_at']));

    final highlightCols = await _getColumns(v2Db, 'subrayados');
    expect(highlightCols, containsAll(['remote_id', 'updated_at', 'deleted_at']));

    final noteCols = await _getColumns(v2Db, 'notas');
    expect(noteCols, containsAll(['remote_id', 'deleted_at']));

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
    expect(await reopenedDb.getVersion(), 2);
    expect((await reopenedDb.query('pasajes_guardados')).length, 2);
    expect((await reopenedDb.query('notas')).length, 2);
    expect((await reopenedDb.query('subrayados')).length, 2);
    expect((await reopenedDb.query('historial_lectura')).length, 3);
    expect((await reopenedDb.query('sync_queue')).length, 1);
    await reopenedDb.close();
  });
}
