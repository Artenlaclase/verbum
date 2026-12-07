import '../../../core/utils/verse_identity.dart';

class SavedPassage {
  final int? id;
  final String? remoteId;
  final int perfilId;
  final String? titulo;
  final String referenciaInicio;
  final String? referenciaFin;
  final int libroId;
  final int capituloInicio;
  final int versiculoInicio;
  final int? capituloFin;
  final int? versiculoFin;
  final String textoSnapshot;
  final String etiqueta; // Fe, Oración, Consuelo, Esperanza, Gratitud, Amor, etc.
  final String color; // Hex string e.g. '#6A2C8F', '#2E7D32', etc.
  final DateTime fechaGuardado;
  final DateTime? updatedAt;
  final String? notas;

  // Campos de identidad bíblica canónica y edición (Verbum 2.0 / C6)
  final String editionCode;
  final int schemaVersion;
  final String? _canonicalStartKey;
  final String? _canonicalEndKey;

  const SavedPassage({
    this.id,
    this.remoteId,
    this.perfilId = 1,
    this.titulo,
    required this.referenciaInicio,
    this.referenciaFin,
    required this.libroId,
    required this.capituloInicio,
    required this.versiculoInicio,
    this.capituloFin,
    this.versiculoFin,
    required this.textoSnapshot,
    this.etiqueta = 'Fe',
    this.color = '#C9A227',
    required this.fechaGuardado,
    this.updatedAt,
    this.notas,
    this.editionCode = VerseIdentity.defaultEditionCode,
    this.schemaVersion = VerseIdentity.currentSchemaVersion,
    String? canonicalStartKey,
    String? canonicalEndKey,
  })  : _canonicalStartKey = canonicalStartKey,
        _canonicalEndKey = canonicalEndKey;

  /// Identidad canónica del versículo inicial del pasaje.
  VerseIdentity get startIdentity => VerseIdentity(
        editionCode: editionCode,
        libroId: libroId,
        capitulo: capituloInicio,
        versiculo: versiculoInicio,
        schemaVersion: schemaVersion,
      );

  /// Identidad canónica del versículo final del pasaje (igual al inicial si es un solo versículo).
  VerseIdentity get endIdentity => VerseIdentity(
        editionCode: editionCode,
        libroId: libroId,
        capitulo: capituloFin ?? capituloInicio,
        versiculo: versiculoFin ?? versiculoInicio,
        schemaVersion: schemaVersion,
      );

  String get canonicalStartKey =>
      _canonicalStartKey ?? startIdentity.canonicalKey;

  String get canonicalEndKey => _canonicalEndKey ?? endIdentity.canonicalKey;

  bool get isRange => canonicalEndKey != canonicalStartKey;

  String get canonicalRangeKey =>
      isRange ? '$canonicalStartKey..$canonicalEndKey' : canonicalStartKey;

  /// Indica si un versículo ([target]) pertenece a la misma edición/libro y cae dentro
  /// del rango cubierto por este pasaje (incluyendo pasajes de varios versículos o capítulos).
  bool containsIdentity(VerseIdentity target) {
    final start = startIdentity;
    final end = endIdentity;
    if (target.editionCode != start.editionCode || target.libroId != start.libroId) {
      return false;
    }
    final targetPos = (target.capitulo * 1000) + target.versiculo;
    final startPos = (start.capitulo * 1000) + start.versiculo;
    final endPos = (end.capitulo * 1000) + end.versiculo;
    return targetPos >= startPos && targetPos <= endPos;
  }

  SavedPassage copyWith({
    int? id,
    String? remoteId,
    int? perfilId,
    String? titulo,
    String? referenciaInicio,
    String? referenciaFin,
    int? libroId,
    int? capituloInicio,
    int? versiculoInicio,
    int? capituloFin,
    int? versiculoFin,
    String? textoSnapshot,
    String? etiqueta,
    String? color,
    DateTime? fechaGuardado,
    DateTime? updatedAt,
    String? notas,
    String? editionCode,
    int? schemaVersion,
    String? canonicalStartKey,
    String? canonicalEndKey,
  }) {
    return SavedPassage(
      id: id ?? this.id,
      remoteId: remoteId ?? this.remoteId,
      perfilId: perfilId ?? this.perfilId,
      titulo: titulo ?? this.titulo,
      referenciaInicio: referenciaInicio ?? this.referenciaInicio,
      referenciaFin: referenciaFin ?? this.referenciaFin,
      libroId: libroId ?? this.libroId,
      capituloInicio: capituloInicio ?? this.capituloInicio,
      versiculoInicio: versiculoInicio ?? this.versiculoInicio,
      capituloFin: capituloFin ?? this.capituloFin,
      versiculoFin: versiculoFin ?? this.versiculoFin,
      textoSnapshot: textoSnapshot ?? this.textoSnapshot,
      etiqueta: etiqueta ?? this.etiqueta,
      color: color ?? this.color,
      fechaGuardado: fechaGuardado ?? this.fechaGuardado,
      updatedAt: updatedAt ?? this.updatedAt,
      notas: notas ?? this.notas,
      editionCode: editionCode ?? this.editionCode,
      schemaVersion: schemaVersion ?? this.schemaVersion,
      canonicalStartKey: canonicalStartKey ?? _canonicalStartKey,
      canonicalEndKey: canonicalEndKey ?? _canonicalEndKey,
    );
  }

  String get referenciaCompleta {
    if (referenciaFin != null && referenciaFin!.isNotEmpty && referenciaFin != referenciaInicio) {
      return '$referenciaInicio - $referenciaFin';
    }
    return referenciaInicio;
  }

  /// Contrato de persistencia existente (compatible con la tabla SQLite `pasajes_guardados`).
  Map<String, dynamic> toMap() {
    return {
      if (id != null) 'id': id,
      if (remoteId != null) 'remote_id': remoteId,
      'perfil_id': perfilId,
      'titulo': titulo,
      'referencia_inicio': referenciaInicio,
      'referencia_fin': referenciaFin,
      'libro_id': libroId,
      'capitulo_inicio': capituloInicio,
      'versiculo_inicio': versiculoInicio,
      'capitulo_fin': capituloFin,
      'versiculo_fin': versiculoFin,
      'texto_snapshot': textoSnapshot,
      'etiqueta': etiqueta,
      'color': color,
      'fecha_guardado': fechaGuardado.toIso8601String(),
      if (updatedAt != null) 'updated_at': updatedAt!.toIso8601String(),
    };
  }

  /// Serialización extendida con edición bíblica, versión de esquema y claves canónicas de inicio/fin.
  Map<String, dynamic> toExtendedMap() {
    return {
      ...toMap(),
      'edition_code': startIdentity.editionCode,
      'schema_version': schemaVersion,
      'canonical_start_key': canonicalStartKey,
      'canonical_end_key': canonicalEndKey,
      if (notas != null) 'notas': notas,
    };
  }

  factory SavedPassage.fromMap(Map<String, dynamic> map) {
    final rawStartKey = map['canonical_start_key'] as String?;
    final rawEndKey = map['canonical_end_key'] as String?;
    final edition =
        (map['edition_code'] as String?) ?? VerseIdentity.defaultEditionCode;
    final version =
        (map['schema_version'] as int?) ?? VerseIdentity.currentSchemaVersion;

    return SavedPassage(
      id: map['id'] as int?,
      remoteId: map['remote_id'] as String?,
      perfilId: map['perfil_id'] as int? ?? 1,
      titulo: map['titulo'] as String?,
      referenciaInicio: map['referencia_inicio'] as String,
      referenciaFin: map['referencia_fin'] as String?,
      libroId: map['libro_id'] as int,
      capituloInicio: map['capitulo_inicio'] as int,
      versiculoInicio: map['versiculo_inicio'] as int,
      capituloFin: map['capitulo_fin'] as int?,
      versiculoFin: map['versiculo_fin'] as int?,
      textoSnapshot: map['texto_snapshot'] as String,
      etiqueta: map['etiqueta'] as String? ?? 'Fe',
      color: map['color'] as String? ?? '#C9A227',
      fechaGuardado: map['fecha_guardado'] != null
          ? DateTime.tryParse(map['fecha_guardado'] as String) ?? DateTime.now()
          : DateTime.now(),
      updatedAt: map['updated_at'] != null
          ? DateTime.tryParse(map['updated_at'] as String)
          : null,
      notas: map['notas'] as String?,
      editionCode: edition,
      schemaVersion: version,
      canonicalStartKey: rawStartKey,
      canonicalEndKey: rawEndKey,
    );
  }
}
