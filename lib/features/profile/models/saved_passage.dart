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
  });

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
    );
  }

  String get referenciaCompleta {
    if (referenciaFin != null && referenciaFin!.isNotEmpty && referenciaFin != referenciaInicio) {
      return '$referenciaInicio - $referenciaFin';
    }
    return referenciaInicio;
  }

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

  factory SavedPassage.fromMap(Map<String, dynamic> map) {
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
    );
  }
}
