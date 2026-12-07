import '../../../core/utils/legacy_verse_id_resolver.dart';
import '../../../core/utils/verse_identity.dart';

class UserHighlight {
  final int? id;
  final int perfilId;
  final int versiculoId;
  final String color; // '#FFEB3B', '#4CAF50', '#2196F3', '#E91E63', '#9C27B0'
  final DateTime fechaCreacion;
  final String? versiculoTexto;
  final String? referencia;

  // Campos de identidad canónica y referencia estructurada (Verbum 2.0 / C6)
  final String? canonicalKey;
  final String? editionCode;
  final int? schemaVersion;
  final int? libroId;
  final int? capitulo;
  final int? versiculo;

  const UserHighlight({
    this.id,
    this.perfilId = 1,
    required this.versiculoId,
    required this.color,
    required this.fechaCreacion,
    this.versiculoTexto,
    this.referencia,
    this.canonicalKey,
    this.editionCode,
    this.schemaVersion,
    this.libroId,
    this.capitulo,
    this.versiculo,
  });

  /// Construye un [UserHighlight] vinculado a una [VerseIdentity] explícita,
  /// conservando por defecto `versiculoId` con el ID legado para compatibilidad temporal.
  factory UserHighlight.withIdentity({
    int? id,
    int perfilId = 1,
    required VerseIdentity identity,
    int? versiculoId,
    required String color,
    required DateTime fechaCreacion,
    String? versiculoTexto,
    String? referencia,
  }) {
    return UserHighlight(
      id: id,
      perfilId: perfilId,
      versiculoId: versiculoId ?? identity.legacyNumericId,
      color: color,
      fechaCreacion: fechaCreacion,
      versiculoTexto: versiculoTexto,
      referencia: referencia,
      canonicalKey: identity.canonicalKey,
      editionCode: identity.editionCode,
      schemaVersion: identity.schemaVersion,
      libroId: identity.libroId,
      capitulo: identity.capitulo,
      versiculo: identity.versiculo,
    );
  }

  /// Devuelve la [VerseIdentity] si el registro cuenta con clave canónica o referencia
  /// estructurada completa con edición explícita. Nunca la deduce solo por `versiculoId`.
  VerseIdentity? get identity => _buildIdentityOrNull(
        canonicalKey: canonicalKey,
        editionCode: editionCode,
        schemaVersion: schemaVersion,
        libroId: libroId,
        capitulo: capitulo,
        versiculo: versiculo,
      );

  bool get hasStructuredReference =>
      libroId != null && capitulo != null && versiculo != null;

  /// Convierte este subrayado en un [LegacyVerseRecord] auditable para [LegacyVerseIdResolver].
  LegacyVerseRecord toLegacyVerseRecord({
    int? assumedSchemaVersion,
    String? assumedEditionCode,
    String? libroNombre,
  }) {
    return LegacyVerseRecord(
      versiculoId: versiculoId,
      canonicalKey: canonicalKey,
      editionCode: editionCode ?? assumedEditionCode,
      schemaVersion: schemaVersion ?? assumedSchemaVersion,
      libroId: libroId,
      capitulo: capitulo,
      versiculo: versiculo,
      libroNombre: libroNombre,
      referencia: referencia,
      textoSnapshot: versiculoTexto,
    );
  }

  /// Evalúa la identidad de este subrayado con [LegacyVerseIdResolver] sin mutar el objeto.
  VerseResolutionResult resolveIdentity(
    LegacyVerseIdResolver resolver, {
    int? assumedSchemaVersion,
    String? assumedEditionCode,
    String? libroNombre,
  }) {
    return resolver.resolve(
      toLegacyVerseRecord(
        assumedSchemaVersion: assumedSchemaVersion,
        assumedEditionCode: assumedEditionCode,
        libroNombre: libroNombre,
      ),
    );
  }

  /// Aplica el resultado de [LegacyVerseIdResolver] únicamente si fue `valid` o `unambiguous`.
  /// Si el resultado es `ambiguous` o `invalid`, retorna `this` sin asignar nada.
  UserHighlight applyResolution(VerseResolutionResult result) {
    final resolved = result.resolved;
    if (resolved == null ||
        (result.status != VerseResolutionStatus.valid &&
            result.status != VerseResolutionStatus.unambiguous)) {
      return this;
    }
    return UserHighlight(
      id: id,
      perfilId: perfilId,
      versiculoId: versiculoId,
      color: color,
      fechaCreacion: fechaCreacion,
      versiculoTexto: versiculoTexto,
      referencia: referencia,
      canonicalKey: resolved.canonicalKey,
      editionCode: resolved.editionCode,
      schemaVersion: resolved.schemaVersion,
      libroId: resolved.libroId,
      capitulo: resolved.capitulo,
      versiculo: resolved.versiculo,
    );
  }

  /// Contrato de persistencia existente (compatible con SQLite v2 actual).
  Map<String, dynamic> toMap() {
    return {
      if (id != null) 'id': id,
      'perfil_id': perfilId,
      'versiculo_id': versiculoId,
      'color': color,
      'fecha_creacion': fechaCreacion.toIso8601String(),
    };
  }

  /// Serialización extendida con clave canónica, edición, versión de esquema y referencia estructurada.
  Map<String, dynamic> toExtendedMap() {
    return {
      ...toMap(),
      if (canonicalKey != null) 'canonical_key': canonicalKey,
      if (editionCode != null) 'edition_code': editionCode,
      if (schemaVersion != null) 'schema_version': schemaVersion,
      if (libroId != null) 'libro_id': libroId,
      if (capitulo != null) 'capitulo': capitulo,
      if (versiculo != null) 'versiculo': versiculo,
      if (referencia != null) 'referencia': referencia,
      if (versiculoTexto != null) 'versiculo_texto': versiculoTexto,
    };
  }

  factory UserHighlight.fromMap(
    Map<String, dynamic> map, {
    String? versiculoTexto,
    String? referencia,
  }) {
    final parsed = _extractIdentityFieldsFromMap(map);
    return UserHighlight(
      id: map['id'] as int?,
      perfilId: map['perfil_id'] as int? ?? 1,
      versiculoId: map['versiculo_id'] as int,
      color: map['color'] as String? ?? '#FFEB3B',
      fechaCreacion: map['fecha_creacion'] != null
          ? DateTime.tryParse(map['fecha_creacion'] as String) ?? DateTime.now()
          : DateTime.now(),
      versiculoTexto: versiculoTexto ?? map['versiculo_texto'] as String?,
      referencia: referencia ?? map['referencia'] as String?,
      canonicalKey: parsed.canonicalKey,
      editionCode: parsed.editionCode,
      schemaVersion: parsed.schemaVersion,
      libroId: parsed.libroId,
      capitulo: parsed.capitulo,
      versiculo: parsed.versiculo,
    );
  }
}

class UserNote {
  final int? id;
  final String? remoteId;
  final int perfilId;
  final int versiculoId;
  final String contenido;
  final DateTime fechaCreacion;
  final DateTime fechaModificacion;
  final String? versiculoTexto;
  final String? referencia;

  // Campos de identidad canónica y referencia estructurada (Verbum 2.0 / C6)
  final String? canonicalKey;
  final String? editionCode;
  final int? schemaVersion;
  final int? libroId;
  final int? capitulo;
  final int? versiculo;

  const UserNote({
    this.id,
    this.remoteId,
    this.perfilId = 1,
    required this.versiculoId,
    required this.contenido,
    required this.fechaCreacion,
    required this.fechaModificacion,
    this.versiculoTexto,
    this.referencia,
    this.canonicalKey,
    this.editionCode,
    this.schemaVersion,
    this.libroId,
    this.capitulo,
    this.versiculo,
  });

  /// Construye un [UserNote] vinculado a una [VerseIdentity] explícita,
  /// conservando por defecto `versiculoId` con el ID legado para compatibilidad temporal.
  factory UserNote.withIdentity({
    int? id,
    String? remoteId,
    int perfilId = 1,
    required VerseIdentity identity,
    int? versiculoId,
    required String contenido,
    required DateTime fechaCreacion,
    required DateTime fechaModificacion,
    String? versiculoTexto,
    String? referencia,
  }) {
    return UserNote(
      id: id,
      remoteId: remoteId,
      perfilId: perfilId,
      versiculoId: versiculoId ?? identity.legacyNumericId,
      contenido: contenido,
      fechaCreacion: fechaCreacion,
      fechaModificacion: fechaModificacion,
      versiculoTexto: versiculoTexto,
      referencia: referencia,
      canonicalKey: identity.canonicalKey,
      editionCode: identity.editionCode,
      schemaVersion: identity.schemaVersion,
      libroId: identity.libroId,
      capitulo: identity.capitulo,
      versiculo: identity.versiculo,
    );
  }

  /// Devuelve la [VerseIdentity] si el registro cuenta con clave canónica o referencia
  /// estructurada completa con edición explícita. Nunca la deduce solo por `versiculoId`.
  VerseIdentity? get identity => _buildIdentityOrNull(
        canonicalKey: canonicalKey,
        editionCode: editionCode,
        schemaVersion: schemaVersion,
        libroId: libroId,
        capitulo: capitulo,
        versiculo: versiculo,
      );

  bool get hasStructuredReference =>
      libroId != null && capitulo != null && versiculo != null;

  /// Convierte esta nota en un [LegacyVerseRecord] auditable para [LegacyVerseIdResolver].
  LegacyVerseRecord toLegacyVerseRecord({
    int? assumedSchemaVersion,
    String? assumedEditionCode,
    String? libroNombre,
  }) {
    return LegacyVerseRecord(
      versiculoId: versiculoId,
      canonicalKey: canonicalKey,
      editionCode: editionCode ?? assumedEditionCode,
      schemaVersion: schemaVersion ?? assumedSchemaVersion,
      libroId: libroId,
      capitulo: capitulo,
      versiculo: versiculo,
      libroNombre: libroNombre,
      referencia: referencia,
      textoSnapshot: versiculoTexto,
    );
  }

  /// Evalúa la identidad de esta nota con [LegacyVerseIdResolver] sin mutar el objeto.
  VerseResolutionResult resolveIdentity(
    LegacyVerseIdResolver resolver, {
    int? assumedSchemaVersion,
    String? assumedEditionCode,
    String? libroNombre,
  }) {
    return resolver.resolve(
      toLegacyVerseRecord(
        assumedSchemaVersion: assumedSchemaVersion,
        assumedEditionCode: assumedEditionCode,
        libroNombre: libroNombre,
      ),
    );
  }

  /// Aplica el resultado de [LegacyVerseIdResolver] únicamente si fue `valid` o `unambiguous`.
  /// Si el resultado es `ambiguous` o `invalid`, retorna `this` sin asignar nada.
  UserNote applyResolution(VerseResolutionResult result) {
    final resolved = result.resolved;
    if (resolved == null ||
        (result.status != VerseResolutionStatus.valid &&
            result.status != VerseResolutionStatus.unambiguous)) {
      return this;
    }
    return UserNote(
      id: id,
      remoteId: remoteId,
      perfilId: perfilId,
      versiculoId: versiculoId,
      contenido: contenido,
      fechaCreacion: fechaCreacion,
      fechaModificacion: fechaModificacion,
      versiculoTexto: versiculoTexto,
      referencia: referencia,
      canonicalKey: resolved.canonicalKey,
      editionCode: resolved.editionCode,
      schemaVersion: resolved.schemaVersion,
      libroId: resolved.libroId,
      capitulo: resolved.capitulo,
      versiculo: resolved.versiculo,
    );
  }

  /// Contrato de persistencia existente (compatible con SQLite v2 actual).
  Map<String, dynamic> toMap() {
    return {
      if (id != null) 'id': id,
      'perfil_id': perfilId,
      'versiculo_id': versiculoId,
      'contenido': contenido,
      'fecha_creacion': fechaCreacion.toIso8601String(),
      'fecha_modificacion': fechaModificacion.toIso8601String(),
    };
  }

  /// Serialización extendida con clave canónica, edición, versión de esquema y referencia estructurada.
  Map<String, dynamic> toExtendedMap() {
    return {
      ...toMap(),
      if (remoteId != null) 'remote_id': remoteId,
      if (canonicalKey != null) 'canonical_key': canonicalKey,
      if (editionCode != null) 'edition_code': editionCode,
      if (schemaVersion != null) 'schema_version': schemaVersion,
      if (libroId != null) 'libro_id': libroId,
      if (capitulo != null) 'capitulo': capitulo,
      if (versiculo != null) 'versiculo': versiculo,
      if (referencia != null) 'referencia': referencia,
      if (versiculoTexto != null) 'versiculo_texto': versiculoTexto,
    };
  }

  factory UserNote.fromMap(
    Map<String, dynamic> map, {
    String? versiculoTexto,
    String? referencia,
  }) {
    final parsed = _extractIdentityFieldsFromMap(map);
    return UserNote(
      id: map['id'] as int?,
      remoteId: map['remote_id'] as String?,
      perfilId: map['perfil_id'] as int? ?? 1,
      versiculoId: map['versiculo_id'] as int,
      contenido: map['contenido'] as String,
      fechaCreacion: map['fecha_creacion'] != null
          ? DateTime.tryParse(map['fecha_creacion'] as String) ?? DateTime.now()
          : DateTime.now(),
      fechaModificacion: map['fecha_modificacion'] != null
          ? DateTime.tryParse(map['fecha_modificacion'] as String) ?? DateTime.now()
          : DateTime.now(),
      versiculoTexto: versiculoTexto ?? map['versiculo_texto'] as String?,
      referencia: referencia ?? map['referencia'] as String?,
      canonicalKey: parsed.canonicalKey,
      editionCode: parsed.editionCode,
      schemaVersion: parsed.schemaVersion,
      libroId: parsed.libroId,
      capitulo: parsed.capitulo,
      versiculo: parsed.versiculo,
    );
  }
}

VerseIdentity? _buildIdentityOrNull({
  required String? canonicalKey,
  required String? editionCode,
  required int? schemaVersion,
  required int? libroId,
  required int? capitulo,
  required int? versiculo,
}) {
  if (canonicalKey != null && canonicalKey.trim().isNotEmpty) {
    try {
      return VerseIdentity.parseCanonicalKey(canonicalKey);
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    }
  }
  if (editionCode != null &&
      libroId != null &&
      capitulo != null &&
      versiculo != null) {
    try {
      return VerseIdentity(
        editionCode: editionCode,
        libroId: libroId,
        capitulo: capitulo,
        versiculo: versiculo,
        schemaVersion: schemaVersion ?? VerseIdentity.currentSchemaVersion,
      );
    } on ArgumentError {
      return null;
    }
  }
  return null;
}

class _ParsedIdentityFields {
  final String? canonicalKey;
  final String? editionCode;
  final int? schemaVersion;
  final int? libroId;
  final int? capitulo;
  final int? versiculo;

  const _ParsedIdentityFields({
    this.canonicalKey,
    this.editionCode,
    this.schemaVersion,
    this.libroId,
    this.capitulo,
    this.versiculo,
  });
}

_ParsedIdentityFields _extractIdentityFieldsFromMap(Map<String, dynamic> map) {
  final rawKey = map['canonical_key'] as String?;
  String? canonicalKey = (rawKey != null && rawKey.trim().isNotEmpty) ? rawKey.trim() : null;
  String? editionCode = map['edition_code'] as String?;
  int? schemaVersion = map['schema_version'] as int?;
  int? libroId = map['libro_id'] as int?;
  int? capitulo = map['capitulo'] as int?;
  int? versiculo = map['versiculo'] as int?;

  // Si trae canonical_key válida, completar campos estructurados faltantes sin sobrescribir explícitos
  if (canonicalKey != null) {
    try {
      final parsed = VerseIdentity.parseCanonicalKey(canonicalKey);
      canonicalKey = parsed.canonicalKey;
      editionCode ??= parsed.editionCode;
      schemaVersion ??= parsed.schemaVersion;
      libroId ??= parsed.libroId;
      capitulo ??= parsed.capitulo;
      versiculo ??= parsed.versiculo;
    } catch (_) {
      // Conservar el valor crudo para que LegacyVerseIdResolver pueda clasificarlo como invalid
    }
  }

  return _ParsedIdentityFields(
    canonicalKey: canonicalKey,
    editionCode: editionCode,
    schemaVersion: schemaVersion,
    libroId: libroId,
    capitulo: capitulo,
    versiculo: versiculo,
  );
}
