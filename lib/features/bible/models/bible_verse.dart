import '../../../core/utils/verse_identity.dart';

class BibleVerse {
  /// Identificador numérico legado conservado temporalmente para compatibilidad
  /// con repositorios existentes (subrayados, notas, lectores).
  final int id;
  final int libroId;
  final int capitulo;
  final int numero;
  final String texto;

  /// Código de edición bíblica (ej. `RVR09`) y versión del esquema de identificación.
  final String editionCode;
  final int schemaVersion;
  final String? _canonicalKey;

  // Metadatos auxiliares de unión (si vienen de join con libro)
  final String? libroNombre;
  final String? libroAbreviatura;

  const BibleVerse({
    required this.id,
    required this.libroId,
    required this.capitulo,
    required this.numero,
    required this.texto,
    this.editionCode = VerseIdentity.defaultEditionCode,
    this.schemaVersion = VerseIdentity.currentSchemaVersion,
    String? canonicalKey,
    this.libroNombre,
    this.libroAbreviatura,
  }) : _canonicalKey = canonicalKey;

  /// Construye un [BibleVerse] centralizando sus identificadores a través de [VerseIdentity],
  /// conservando temporalmente `id` con el ID legado para compatibilidad con repositorios actuales.
  factory BibleVerse.withIdentity({
    required VerseIdentity identity,
    required String texto,
    int? legacyId,
    String? libroNombre,
    String? libroAbreviatura,
  }) {
    return BibleVerse(
      id: legacyId ?? identity.legacyNumericId,
      libroId: identity.libroId,
      capitulo: identity.capitulo,
      numero: identity.versiculo,
      texto: texto,
      editionCode: identity.editionCode,
      schemaVersion: identity.schemaVersion,
      canonicalKey: identity.canonicalKey,
      libroNombre: libroNombre,
      libroAbreviatura: libroAbreviatura,
    );
  }

  /// Identidad bíblica centralizada e inmutable (`VerseIdentity`).
  VerseIdentity get identity => VerseIdentity(
        editionCode: editionCode,
        libroId: libroId,
        capitulo: capitulo,
        versiculo: numero,
        schemaVersion: schemaVersion,
      );

  /// Clave canónica multiversión (ej. `RVR09:19:101:1`).
  String get canonicalKey => _canonicalKey ?? identity.canonicalKey;

  /// ID numérico v2 libre de colisiones (`libroId * 1000000 + capitulo * 1000 + numero`).
  int get numericId => identity.numericId;

  /// ID numérico legado v1 (`libroId * 100000 + capitulo * 1000 + numero`).
  int get legacyId => identity.legacyNumericId;

  String get referencia => '${libroAbreviatura ?? libroNombre ?? "Libro $libroId"} $capitulo:$numero';

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'libro_id': libroId,
      'capitulo': capitulo,
      'numero': numero,
      'texto': texto,
    };
  }

  factory BibleVerse.fromMap(Map<String, dynamic> map) {
    final libroId = map['libro_id'] as int;
    final capitulo = map['capitulo'] as int;
    final numero = map['numero'] as int;
    final edition = (map['edition_code'] as String?) ?? VerseIdentity.defaultEditionCode;
    final version = (map['schema_version'] as int?) ?? VerseIdentity.currentSchemaVersion;
    final identity = VerseIdentity(
      editionCode: edition,
      libroId: libroId,
      capitulo: capitulo,
      versiculo: numero,
      schemaVersion: version,
    );
    return BibleVerse(
      id: map['id'] as int,
      libroId: libroId,
      capitulo: capitulo,
      numero: numero,
      texto: map['texto'] as String,
      editionCode: identity.editionCode,
      schemaVersion: identity.schemaVersion,
      canonicalKey: (map['canonical_key'] as String?) ?? identity.canonicalKey,
      libroNombre: map['libro_nombre'] as String?,
      libroAbreviatura: map['libro_abreviatura'] as String?,
    );
  }
}
