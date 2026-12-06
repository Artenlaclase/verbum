/// Utilidad centralizada e inmutable para la identificación unívoca de versículos bíblicos
/// en Verbum 2.0 (preparada para arquitectura multiversión y detección de IDs legados ambiguos).
///
/// Esquema v2:
/// - ID numérico: `libroId * 1000000 + capitulo * 1000 + versiculo` (0 colisiones en 66/73 libros;
///   soporta hasta 999 capítulos por libro y 999 versículos por capítulo).
/// - Clave canónica: `<EDICION>:<libroId>:<capitulo>:<versiculo>` (ej. `RVR09:19:101:1`).
class VerseIdentity {
  /// Versión actual del esquema de identificación bíblica.
  static const int currentSchemaVersion = 2;

  /// Código de la edición bíblica inicial (Reina-Valera 1909, dominio público).
  static const String defaultEditionCode = 'RVR09';

  /// Rango de colisión de la fórmula legada v1 (`libroId * 100000 + cap * 1000 + v`):
  /// Salmos (libro 19, caps. 101–131) colisiona con Proverbios (libro 20, caps. 1–31).
  static const int _legacyAmbiguousMin = 2001001;
  static const int _legacyAmbiguousMax = 2031999;

  /// Rango de desborde de Salmos caps. 132–150 en la fórmula legada v1 (invade prefijo 20).
  static const int _legacyPsalmsOverflowMin = 2032001;
  static const int _legacyPsalmsOverflowMax = 2050999;

  final String editionCode;
  final int libroId;
  final int capitulo;
  final int versiculo;
  final int schemaVersion;

  VerseIdentity({
    required String editionCode,
    required this.libroId,
    required this.capitulo,
    required this.versiculo,
    this.schemaVersion = currentSchemaVersion,
  }) : editionCode = _normalizeEdition(editionCode) {
    if (libroId < 1 || libroId > 999) {
      throw ArgumentError.value(libroId, 'libroId', 'Debe estar entre 1 y 999');
    }
    if (capitulo < 1 || capitulo > 999) {
      throw ArgumentError.value(capitulo, 'capitulo', 'Debe estar entre 1 y 999');
    }
    if (versiculo < 1 || versiculo > 999) {
      throw ArgumentError.value(versiculo, 'versiculo', 'Debe estar entre 1 y 999');
    }
    if (schemaVersion < 1) {
      throw ArgumentError.value(schemaVersion, 'schemaVersion', 'Debe ser >= 1');
    }
  }

  static String _normalizeEdition(String raw) {
    final clean = raw.trim().toUpperCase();
    if (clean.isEmpty) {
      throw ArgumentError.value(
        raw,
        'editionCode',
        'El código de edición bíblica es obligatorio (ej. RVR09).',
      );
    }
    if (!RegExp(r'^[A-Z0-9_-]{2,20}$').hasMatch(clean)) {
      throw ArgumentError.value(
        raw,
        'editionCode',
        'Código de edición inválido; use solo letras, dígitos, "_" o "-".',
      );
    }
    return clean;
  }

  /// ID numérico v2 libre de colisiones: `libroId * 1000000 + capitulo * 1000 + versiculo`.
  int get numericId => (libroId * 1000000) + (capitulo * 1000) + versiculo;

  /// ID numérico histórico v1 (`libroId * 100000 + capitulo * 1000 + versiculo`),
  /// expuesto exclusivamente para diagnóstico y compatibilidad con datos históricos.
  int get legacyNumericId => (libroId * 100000) + (capitulo * 1000) + versiculo;

  /// Clave canónica multiversión: `RVR09:libroId:capitulo:versiculo`.
  String get canonicalKey => '$editionCode:$libroId:$capitulo:$versiculo';

  /// Identificador de documento seguro para colecciones remotas (ej. `hl_RVR09_19_101_1`).
  String remoteDocId(String prefix) =>
      '${prefix}_${editionCode}_${libroId}_${capitulo}_$versiculo';

  /// Construye un [VerseIdentity] a partir de una clave canónica (`EDICION:libro:cap:vers`).
  factory VerseIdentity.parseCanonicalKey(String key) {
    final parts = key.trim().split(':');
    if (parts.length != 4) {
      throw FormatException('Clave canónica inválida (esperado EDICION:libro:cap:vers): $key');
    }
    final libro = int.tryParse(parts[1]);
    final cap = int.tryParse(parts[2]);
    final vers = int.tryParse(parts[3]);
    if (libro == null || cap == null || vers == null) {
      throw FormatException('Componentes numéricos inválidos en clave canónica: $key');
    }
    return VerseIdentity(
      editionCode: parts[0],
      libroId: libro,
      capitulo: cap,
      versiculo: vers,
    );
  }

  /// Decodifica un ID numérico del esquema v2 (`libroId * 1000000 + cap * 1000 + v`).
  factory VerseIdentity.fromNumericId(
    int id, {
    required String editionCode,
  }) {
    final libro = id ~/ 1000000;
    final rem = id % 1000000;
    final cap = rem ~/ 1000;
    final vers = rem % 1000;
    return VerseIdentity(
      editionCode: editionCode,
      libroId: libro,
      capitulo: cap,
      versiculo: vers,
      schemaVersion: currentSchemaVersion,
    );
  }

  /// Indica si un identificador numérico histórico v1 (`libroId * 100000 + cap * 1000 + v`)
  /// es ambiguo por colisión entre Salmos (caps. 101–131) y Proverbios (caps. 1–31).
  static bool isLegacyIdAmbiguous(int legacyId) {
    if (legacyId < _legacyAmbiguousMin || legacyId > _legacyAmbiguousMax) {
      return false;
    }
    final v = legacyId % 1000;
    return v >= 1;
  }

  /// Indica si un identificador histórico v1 corresponde al desborde de Salmos 132–150
  /// (no colisiona con Proverbios porque Proverbios llega al cap. 31, pero invade el prefijo 20).
  static bool isLegacyIdPsalmsOverflow(int legacyId) {
    if (legacyId < _legacyPsalmsOverflowMin || legacyId > _legacyPsalmsOverflowMax) {
      return false;
    }
    final v = legacyId % 1000;
    return v >= 1;
  }

  /// Devuelve las identidades candidatas para un ID histórico v1 sin metadatos explícitos.
  /// - Si es ambiguo (Salmos 101–131 vs Proverbios 1–31), devuelve ambos candidatos.
  /// - Si cae en el desborde de Salmos 132–150, lo resuelve unívocamente a Salmos.
  /// - En el resto de casos devuelve la identidad única correspondiente.
  static List<VerseIdentity> decodeLegacyCandidates(
    int legacyId, {
    String editionCode = defaultEditionCode,
  }) {
    final v = legacyId % 1000;
    if (v < 1) return const [];

    if (isLegacyIdAmbiguous(legacyId)) {
      final provCap = (legacyId % 100000) ~/ 1000;
      return [
        VerseIdentity(
          editionCode: editionCode,
          libroId: 19,
          capitulo: 100 + provCap,
          versiculo: v,
          schemaVersion: 1,
        ),
        VerseIdentity(
          editionCode: editionCode,
          libroId: 20,
          capitulo: provCap,
          versiculo: v,
          schemaVersion: 1,
        ),
      ];
    }

    if (isLegacyIdPsalmsOverflow(legacyId)) {
      final capOffset = (legacyId % 100000) ~/ 1000;
      return [
        VerseIdentity(
          editionCode: editionCode,
          libroId: 19,
          capitulo: 100 + capOffset,
          versiculo: v,
          schemaVersion: 1,
        ),
      ];
    }

    final libro = legacyId ~/ 100000;
    final cap = (legacyId % 100000) ~/ 1000;
    if (libro < 1 || cap < 1) return const [];
    return [
      VerseIdentity(
        editionCode: editionCode,
        libroId: libro,
        capitulo: cap,
        versiculo: v,
        schemaVersion: 1,
      ),
    ];
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is VerseIdentity &&
          editionCode == other.editionCode &&
          libroId == other.libroId &&
          capitulo == other.capitulo &&
          versiculo == other.versiculo &&
          schemaVersion == other.schemaVersion;

  @override
  int get hashCode =>
      Object.hash(editionCode, libroId, capitulo, versiculo, schemaVersion);

  @override
  String toString() => canonicalKey;
}
