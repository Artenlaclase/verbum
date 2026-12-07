import 'dart:convert';
import '../../../core/utils/legacy_verse_id_resolver.dart';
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

  /// Lista opcional de claves canónicas exactas que componen el pasaje
  /// (ej. `['RVR09:19:23:1', 'RVR09:19:23:2', 'RVR09:19:23:4']`).
  ///
  /// - `null`: registro histórico continuo (`[startIdentity .. endIdentity]`).
  /// - Lista vacía (`[]`): selección vacía inválida (nunca confundir con `null`).
  final List<String>? verseKeys;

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
    this.verseKeys,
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

  /// `true` si el registro proviene del formato histórico continuo sin `verseKeys`.
  bool get isHistoricalContinuousRange => verseKeys == null;

  /// `true` si `verseKeys` fue especificado explícitamente pero está vacío (inválido).
  bool get hasInvalidEmptySelection => verseKeys != null && verseKeys!.isEmpty;

  bool get isRange {
    if (verseKeys != null) {
      return verseKeys!.length > 1;
    }
    return canonicalEndKey != canonicalStartKey;
  }

  /// `true` cuando `verseKeys` contiene saltos entre versículos consecutivos.
  bool get isDiscontinuous {
    if (verseKeys == null || verseKeys!.length <= 1) return false;
    try {
      final parsed = verseKeys!.map(VerseIdentity.parseCanonicalKey).toList();
      for (int i = 1; i < parsed.length; i++) {
        final prev = parsed[i - 1];
        final curr = parsed[i];
        if (curr.capitulo == prev.capitulo && curr.versiculo != prev.versiculo + 1) {
          return true;
        }
        if (curr.capitulo != prev.capitulo) {
          return true;
        }
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  String get canonicalRangeKey =>
      isRange ? '$canonicalStartKey..$canonicalEndKey' : canonicalStartKey;

  /// Valida orden ascendente estricto, unicidad, edición, libro y (si se aporta [corpus])
  /// existencia real de cada clave en el corpus bíblico.
  ///
  /// Lanza [ArgumentError] si la lista es vacía o incumple alguna regla.
  static List<VerseIdentity> validateVerseKeys(
    Iterable<String> keys, {
    required String expectedEditionCode,
    required int expectedLibroId,
    BibleCorpusIndex? corpus,
  }) {
    final normalizedEdition = expectedEditionCode.trim().toUpperCase();
    final keyList = keys.toList();
    if (keyList.isEmpty) {
      throw ArgumentError('verseKeys no puede estar vacío.');
    }

    final seen = <String>{};
    final identities = <VerseIdentity>[];
    int? prevPos;

    for (final rawKey in keyList) {
      final identity = VerseIdentity.parseCanonicalKey(rawKey);
      if (identity.editionCode != normalizedEdition) {
        throw ArgumentError(
          'Edición inconsistente en verseKeys: esperado $normalizedEdition, '
          'recibido ${identity.editionCode} ($rawKey).',
        );
      }
      if (identity.libroId != expectedLibroId) {
        throw ArgumentError(
          'Libro inconsistente en verseKeys: esperado $expectedLibroId, '
          'recibido ${identity.libroId} ($rawKey).',
        );
      }
      if (!seen.add(identity.canonicalKey)) {
        throw ArgumentError(
          'Clave canónica duplicada en verseKeys: ${identity.canonicalKey}.',
        );
      }
      final pos = (identity.capitulo * 1000) + identity.versiculo;
      if (prevPos != null && pos <= prevPos) {
        throw ArgumentError(
          'verseKeys debe estar en orden ascendente estricto (falló en ${identity.canonicalKey}).',
        );
      }
      if (corpus != null && !corpus.containsIdentity(identity)) {
        throw ArgumentError(
          'El versículo ${identity.canonicalKey} no existe en el corpus ${corpus.editionCode}.',
        );
      }
      prevPos = pos;
      identities.add(identity);
    }

    return List<VerseIdentity>.unmodifiable(identities);
  }

  /// Verifica si la selección de este pasaje es válida (distinguiendo históricos `null`
  /// válidos de selecciones explícitamente vacías `[]` inválidas).
  bool isSelectionValid({BibleCorpusIndex? corpus}) {
    if (hasInvalidEmptySelection) return false;
    if (verseKeys == null) {
      final start = startIdentity;
      final end = endIdentity;
      final startPos = (start.capitulo * 1000) + start.versiculo;
      final endPos = (end.capitulo * 1000) + end.versiculo;
      if (endPos < startPos) return false;
      if (corpus != null) {
        return corpus.containsIdentity(start) && corpus.containsIdentity(end);
      }
      return true;
    }
    try {
      validateVerseKeys(
        verseKeys!,
        expectedEditionCode: editionCode,
        expectedLibroId: libroId,
        corpus: corpus,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Indica si un versículo ([target]) pertenece a la misma edición/libro y forma parte
  /// de este pasaje (pertenencia exacta si existen `verseKeys`; rango continuo si es histórico).
  bool containsIdentity(VerseIdentity target) {
    if (verseKeys != null) {
      if (verseKeys!.isEmpty) return false;
      return verseKeys!.contains(target.canonicalKey);
    }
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

  /// Extrae el prefijo de libro de `referenciaInicio` (ej. `'Sal'` de `'Sal 23:1'`).
  String _extractBookLabel({String? overrideLabel}) {
    if (overrideLabel != null && overrideLabel.trim().isNotEmpty) {
      return overrideLabel.trim();
    }
    final trimmed = referenciaInicio.trim();
    final match = RegExp(r'^(.*)\s+\d+:\d+').firstMatch(trimmed);
    if (match != null) {
      final label = match.group(1)?.trim();
      if (label != null && label.isNotEmpty) return label;
    }
    return 'Libro $libroId';
  }

  /// Formatea una lista ordenada de identidades en una referencia compacta
  /// admitiendo tramos discontinuos (ej. `Sal 23:1-2,4-6` o `Sal 23:4`).
  static String formatReferenceForIdentities(
    List<VerseIdentity> identities, {
    required String bookLabel,
  }) {
    if (identities.isEmpty) return bookLabel;
    if (identities.length == 1) {
      final only = identities.first;
      return '$bookLabel ${only.capitulo}:${only.versiculo}';
    }

    // Agrupar por capítulo preservando el orden ascendente
    final chapters = <int, List<int>>{};
    for (final id in identities) {
      chapters.putIfAbsent(id.capitulo, () => <int>[]).add(id.versiculo);
    }

    final chapterParts = <String>[];
    for (final entry in chapters.entries) {
      final verses = entry.value;
      final segments = <String>[];
      int segStart = verses.first;
      int segPrev = verses.first;

      for (int i = 1; i < verses.length; i++) {
        final curr = verses[i];
        if (curr == segPrev + 1) {
          segPrev = curr;
        } else {
          segments.add(segStart == segPrev ? '$segStart' : '$segStart-$segPrev');
          segStart = curr;
          segPrev = curr;
        }
      }
      segments.add(segStart == segPrev ? '$segStart' : '$segStart-$segPrev');
      chapterParts.add('${entry.key}:${segments.join(',')}');
    }

    return '$bookLabel ${chapterParts.join('; ')}';
  }

  /// Elimina un versículo individual por su clave canónica y devuelve el nuevo [SavedPassage]
  /// actualizado (conservando `remoteId`, `id` y todos los metadatos), o `null` si al quitarlo
  /// no quedan versículos en el pasaje.
  SavedPassage? removeVerse(
    String canonicalKey, {
    BibleCorpusIndex? corpus,
    Map<String, String>? verseTextsByKey,
    String? bookLabel,
    DateTime? now,
  }) {
    return removeVerses(
      [canonicalKey],
      corpus: corpus,
      verseTextsByKey: verseTextsByKey,
      bookLabel: bookLabel,
      now: now,
    );
  }

  /// Elimina uno o más versículos por clave canónica y recalcula referencia, extremos y
  /// `textoSnapshot`. Devuelve `null` si la selección resultante queda vacía (0 versículos).
  SavedPassage? removeVerses(
    Iterable<String> keysToRemove, {
    BibleCorpusIndex? corpus,
    Map<String, String>? verseTextsByKey,
    String? bookLabel,
    DateTime? now,
  }) {
    if (hasInvalidEmptySelection) {
      throw StateError('No se pueden quitar versículos de una selección vacía inválida.');
    }

    final removeSet = keysToRemove
        .map((k) => VerseIdentity.parseCanonicalKey(k).canonicalKey)
        .toSet();

    final List<VerseIdentity> currentIdentities;
    if (verseKeys != null) {
      currentIdentities = validateVerseKeys(
        verseKeys!,
        expectedEditionCode: editionCode,
        expectedLibroId: libroId,
        corpus: corpus,
      );
    } else {
      currentIdentities = _expandHistoricalContinuousIdentities(
        corpus: corpus,
        verseTextsByKey: verseTextsByKey,
      );
    }

    final remaining = currentIdentities
        .where((id) => !removeSet.contains(id.canonicalKey))
        .toList();

    if (remaining.isEmpty) {
      return null;
    }

    final remainingKeys = remaining.map((id) => id.canonicalKey).toList();
    // Revalidar resultado contra todas las invariantes (orden, unicidad, edición, libro, corpus)
    validateVerseKeys(
      remainingKeys,
      expectedEditionCode: editionCode,
      expectedLibroId: libroId,
      corpus: corpus,
    );

    final label = _extractBookLabel(overrideLabel: bookLabel);
    final first = remaining.first;
    final last = remaining.last;
    final isSingle = remaining.length == 1;

    final startRef = '$label ${first.capitulo}:${first.versiculo}';
    final endRef = isSingle ? null : '$label ${last.capitulo}:${last.versiculo}';

    final textParts = <String>[];
    for (final v in remaining) {
      final text = verseTextsByKey?[v.canonicalKey] ??
          corpus?.getVerseText(v.libroId, v.capitulo, v.versiculo);
      if (text == null) {
        throw ArgumentError(
          'Falta el texto del versículo ${v.canonicalKey} para recomponer textoSnapshot.',
        );
      }
      textParts.add(isSingle ? text : '${v.versiculo} $text');
    }

    return copyWith(
      referenciaInicio: startRef,
      referenciaFin: endRef,
      clearReferenciaFin: isSingle,
      capituloInicio: first.capitulo,
      versiculoInicio: first.versiculo,
      capituloFin: isSingle ? null : last.capitulo,
      versiculoFin: isSingle ? null : last.versiculo,
      clearEndCoordinates: isSingle,
      textoSnapshot: textParts.join(' '),
      canonicalStartKey: first.canonicalKey,
      canonicalEndKey: last.canonicalKey,
      verseKeys: List<String>.unmodifiable(remainingKeys),
      updatedAt: now ?? DateTime.now(),
    );
  }

  List<VerseIdentity> _expandHistoricalContinuousIdentities({
    BibleCorpusIndex? corpus,
    Map<String, String>? verseTextsByKey,
  }) {
    final start = startIdentity;
    final end = endIdentity;
    final startPos = (start.capitulo * 1000) + start.versiculo;
    final endPos = (end.capitulo * 1000) + end.versiculo;
    if (endPos < startPos) {
      throw StateError('Rango histórico inválido: $canonicalStartKey..$canonicalEndKey');
    }

    final expanded = <VerseIdentity>[];
    if (corpus != null) {
      for (int cap = start.capitulo; cap <= end.capitulo; cap++) {
        final vStart = cap == start.capitulo ? start.versiculo : 1;
        final vEnd = cap == end.capitulo ? end.versiculo : 200;
        for (int v = vStart; v <= vEnd; v++) {
          if (corpus.containsVerse(libroId, cap, v)) {
            expanded.add(
              VerseIdentity(
                editionCode: editionCode,
                libroId: libroId,
                capitulo: cap,
                versiculo: v,
                schemaVersion: schemaVersion,
              ),
            );
          }
        }
      }
    } else if (verseTextsByKey != null) {
      for (final rawKey in verseTextsByKey.keys) {
        final id = VerseIdentity.parseCanonicalKey(rawKey);
        if (id.editionCode == editionCode && id.libroId == libroId) {
          final pos = (id.capitulo * 1000) + id.versiculo;
          if (pos >= startPos && pos <= endPos) {
            expanded.add(id);
          }
        }
      }
      expanded.sort(
        (a, b) => ((a.capitulo * 1000) + a.versiculo)
            .compareTo((b.capitulo * 1000) + b.versiculo),
      );
    } else if (start.capitulo == end.capitulo) {
      for (int v = start.versiculo; v <= end.versiculo; v++) {
        expanded.add(
          VerseIdentity(
            editionCode: editionCode,
            libroId: libroId,
            capitulo: start.capitulo,
            versiculo: v,
            schemaVersion: schemaVersion,
          ),
        );
      }
    }

    if (expanded.isEmpty) {
      throw StateError(
        'No se pudo expandir el rango histórico $canonicalStartKey..$canonicalEndKey.',
      );
    }
    return expanded;
  }

  SavedPassage copyWith({
    int? id,
    String? remoteId,
    int? perfilId,
    String? titulo,
    String? referenciaInicio,
    String? referenciaFin,
    bool clearReferenciaFin = false,
    int? libroId,
    int? capituloInicio,
    int? versiculoInicio,
    int? capituloFin,
    int? versiculoFin,
    bool clearEndCoordinates = false,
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
    List<String>? verseKeys,
    bool clearVerseKeys = false,
  }) {
    return SavedPassage(
      id: id ?? this.id,
      remoteId: remoteId ?? this.remoteId,
      perfilId: perfilId ?? this.perfilId,
      titulo: titulo ?? this.titulo,
      referenciaInicio: referenciaInicio ?? this.referenciaInicio,
      referenciaFin:
          clearReferenciaFin ? null : (referenciaFin ?? this.referenciaFin),
      libroId: libroId ?? this.libroId,
      capituloInicio: capituloInicio ?? this.capituloInicio,
      versiculoInicio: versiculoInicio ?? this.versiculoInicio,
      capituloFin:
          clearEndCoordinates ? null : (capituloFin ?? this.capituloFin),
      versiculoFin:
          clearEndCoordinates ? null : (versiculoFin ?? this.versiculoFin),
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
      verseKeys: clearVerseKeys
          ? null
          : (verseKeys != null
              ? List<String>.unmodifiable(verseKeys)
              : this.verseKeys),
    );
  }

  String get referenciaCompleta {
    if (verseKeys != null && verseKeys!.isNotEmpty) {
      try {
        final identities = verseKeys!.map(VerseIdentity.parseCanonicalKey).toList();
        return formatReferenceForIdentities(
          identities,
          bookLabel: _extractBookLabel(),
        );
      } catch (_) {
        // Fallback seguro si alguna clave no es parseable
      }
    }
    if (referenciaFin != null &&
        referenciaFin!.isNotEmpty &&
        referenciaFin != referenciaInicio) {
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

  /// Serialización extendida con edición bíblica, versión de esquema, claves canónicas
  /// de inicio/fin y `verse_keys` (omitido en registros históricos `null`).
  Map<String, dynamic> toExtendedMap() {
    return {
      ...toMap(),
      'edition_code': startIdentity.editionCode,
      'schema_version': schemaVersion,
      'canonical_start_key': canonicalStartKey,
      'canonical_end_key': canonicalEndKey,
      if (verseKeys != null) 'verse_keys': List<String>.from(verseKeys!),
      if (notas != null) 'notas': notas,
    };
  }

  static List<String>? _parseVerseKeysFromMap(dynamic raw) {
    if (raw == null) return null;
    if (raw is List) {
      return List<String>.unmodifiable(raw.map((e) => e.toString()));
    }
    if (raw is String) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) return null;
      final decoded = jsonDecode(trimmed);
      if (decoded is List) {
        return List<String>.unmodifiable(decoded.map((e) => e.toString()));
      }
    }
    return null;
  }

  factory SavedPassage.fromMap(Map<String, dynamic> map) {
    final rawStartKey = map['canonical_start_key'] as String?;
    final rawEndKey = map['canonical_end_key'] as String?;
    final edition =
        (map['edition_code'] as String?) ?? VerseIdentity.defaultEditionCode;
    final version =
        (map['schema_version'] as int?) ?? VerseIdentity.currentSchemaVersion;
    final parsedVerseKeys = _parseVerseKeysFromMap(
      map.containsKey('verse_keys') ? map['verse_keys'] : map['verse_keys_json'],
    );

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
      verseKeys: parsedVerseKeys,
    );
  }
}
