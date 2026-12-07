import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'platform_init.dart';
import 'schema.dart';

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();
  static Database? _database;

  DatabaseHelper._init();

  /// Retorna la base de datos SQLite si está disponible en la plataforma activa.
  /// En Web o en caso de fallo, retorna null de forma segura sin bloquear la app.
  Future<Database?> get database async {
    if (kIsWeb) {
      return null;
    }

    try {
      if (_database != null) return _database!;
      _database = await _initDB(DatabaseSchema.databaseName);
      return _database!;
    } catch (e) {
      debugPrint('DatabaseHelper SQLite warning: $e');
      return null;
    }
  }

  Future<Database> _initDB(String filePath) async {
    initPlatformDatabase();

    String path;
    if (kIsWeb) {
      path = filePath;
    } else {
      final dbPath = await getDatabasesPath();
      path = p.join(dbPath, filePath);
    }

    return openAtPath(path);
  }

  /// Abre (y migra si corresponde) una base SQLite en una ruta explícita.
  /// Útil para pruebas aisladas con `sqflite_common_ffi` sin tocar bases reales.
  Future<Database> openAtPath(String fullPath) async {
    initPlatformDatabase();
    return await openDatabase(
      fullPath,
      version: DatabaseSchema.version,
      onCreate: _createDB,
      onUpgrade: _upgradeDB,
    );
  }

  Future<void> _createDB(Database db, int version) async {
    final batch = db.batch();
    for (final sql in DatabaseSchema.allCreateTableStatements) {
      batch.execute(sql);
    }
    await batch.commit(noResult: true);
  }

  Future<void> _upgradeDB(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      for (final sql in DatabaseSchema.migrationV1ToV2) {
        try {
          await db.execute(sql);
        } catch (e) {
          // Tolerante si la columna ya existía en una instalación previa
          debugPrint('DatabaseHelper migration v1->v2 notice: $e');
        }
      }
    }
    if (oldVersion < 3) {
      for (final sql in DatabaseSchema.migrationV2ToV3) {
        try {
          await db.execute(sql);
        } catch (e) {
          // Tolerante si la columna/índice ya existía en una instalación previa
          debugPrint('DatabaseHelper migration v2->v3 notice: $e');
        }
      }
    }
    if (oldVersion < 4) {
      // onUpgrade se ejecuta dentro de la transacción de openDatabase.
      // No se captura ni oculta ningún error SQL para garantizar rollback atómico.
      final cols = await db.rawQuery('PRAGMA table_info(pasajes_guardados)');
      final hasVerseKeysJson =
          cols.any((row) => row['name'] == 'verse_keys_json');
      if (!hasVerseKeysJson) {
        for (final sql in DatabaseSchema.migrationV3ToV4) {
          await db.execute(sql);
        }
      }
    }
  }

  Future<void> close() async {
    final db = _database;
    if (db != null) {
      await db.close();
      _database = null;
    }
  }
}
