import 'dart:convert';
import 'dart:io';

import '../../features/bible/data/bible_initial_data.dart';
import 'bible_reference_parser.dart';
import 'verse_identity.dart';

/// Clasificación segura del resultado de resolver un registro bíblico histórico.
enum VerseResolutionStatus {
  /// El registro ya utiliza esquema v2 válido, consistente y verificado contra el corpus.
  valid,

  /// Registro histórico/legado resuelto de forma unívoca a una sola [VerseIdentity] v2.
  unambiguous,

  /// Existen múltiples candidatos válidos o falta versión/edición explícita;
  /// jamás se asigna automáticamente (`resolved` es siempre `null`).
  ambiguous,

  /// Identificador o metadatos corruptos, inexistentes en el corpus o contradictorios.
  invalid,
}

/// Índice inmutable de versículos reales pertenecientes a una edición bíblica (ej. `RVR09`).
///
/// Permite validar si una tupla `(libroId, capitulo, versiculo)` existe realmente en el corpus
/// y opcionalmente contrastar el texto del versículo cuando el registro histórico aporta un snapshot.
class BibleCorpusIndex {
  final String editionCode;
  final Map<int, Map<int, Map<int, String>>> _verses;
  final int totalVerses;

  BibleCorpusIndex._({
    required this.editionCode,
    required Map<int, Map<int, Map<int, String>>> verses,
    required this.totalVerses,
  }) : _verses = verses;

  /// Construye un índice desde un mapa `{libroId: jsonDecodificado}` (compatible con Web y VM).
  factory BibleCorpusIndex.fromBookJsonMap(
    Map<int, Map<String, dynamic>> booksJson, {
    String editionCode = VerseIdentity.defaultEditionCode,
  }) {
    final normalizedEdition = VerseIdentity(
      editionCode: editionCode,
      libroId: 1,
      capitulo: 1,
      versiculo: 1,
    ).editionCode;

    final verses = <int, Map<int, Map<int, String>>>{};
    int count = 0;

    for (final bookEntry in booksJson.entries) {
      final libroId = bookEntry.key;
      final raw = bookEntry.value;
      final chaptersRaw = (raw['chapters'] as Map<String, dynamic>?) ?? raw;
      final chapterMap = <int, Map<int, String>>{};

      for (final capEntry in chaptersRaw.entries) {
        final cap = int.tryParse(capEntry.key);
        if (cap == null || cap < 1) continue;

        final versesObj = capEntry.value;
        final verseMap = <int, String>{};

        if (versesObj is List) {
          for (int i = 0; i < versesObj.length; i++) {
            verseMap[i + 1] = versesObj[i]?.toString() ?? '';
            count++;
          }
        } else if (versesObj is Map) {
          for (final vEntry in versesObj.entries) {
            final vNum = int.tryParse(vEntry.key.toString());
            if (vNum == null || vNum < 1) continue;
            verseMap[vNum] = vEntry.value?.toString() ?? '';
            count++;
          }
        }

        if (verseMap.isNotEmpty) {
          chapterMap[cap] = Map.unmodifiable(verseMap);
        }
      }

      if (chapterMap.isNotEmpty) {
        verses[libroId] = Map.unmodifiable(chapterMap);
      }
    }

    return BibleCorpusIndex._(
      editionCode: normalizedEdition,
      verses: Map.unmodifiable(verses),
      totalVerses: count,
    );
  }

  /// Carga el corpus real desde un directorio con archivos `1.json`..`66.json`
  /// (por ejemplo `assets/bible/books`).
  factory BibleCorpusIndex.fromDirectory(
    Directory directory, {
    String editionCode = VerseIdentity.defaultEditionCode,
    int bookCount = 66,
  }) {
    final booksJson = <int, Map<String, dynamic>>{};
    for (int libroId = 1; libroId <= bookCount; libroId++) {
      final file = File('${directory.path}${Platform.pathSeparator}$libroId.json');
      if (!file.existsSync()) {
        throw FileSystemException(
          'Falta archivo del corpus bíblico para libro $libroId',
          file.path,
        );
      }
      final decoded = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      booksJson[libroId] = decoded;
    }
    return BibleCorpusIndex.fromBookJsonMap(
      booksJson,
      editionCode: editionCode,
    );
  }

  /// Carga el corpus real de forma asíncrona mediante un cargador de assets
  /// (por ejemplo `rootBundle.loadString`), compatible con Flutter móvil, desktop y Web.
  static Future<BibleCorpusIndex> fromAssetLoader(
    Future<String> Function(String assetPath) loadString, {
    String editionCode = VerseIdentity.defaultEditionCode,
    String assetDirectory = 'assets/bible/books',
    int bookCount = 66,
  }) async {
    final booksJson = <int, Map<String, dynamic>>{};
    for (int libroId = 1; libroId <= bookCount; libroId++) {
      final raw = await loadString('$assetDirectory/$libroId.json');
      booksJson[libroId] = jsonDecode(raw) as Map<String, dynamic>;
    }
    return BibleCorpusIndex.fromBookJsonMap(
      booksJson,
      editionCode: editionCode,
    );
  }

  /// Verifica si `(libroId, capitulo, versiculo)` existe en este corpus.
  bool containsVerse(int libroId, int capitulo, int versiculo) {
    return _verses[libroId]?[capitulo]?.containsKey(versiculo) ?? false;
  }

  /// Verifica si [identity] pertenece a esta edición y existe en este corpus.
  bool containsIdentity(VerseIdentity identity) {
    if (identity.editionCode != editionCode) return false;
    return containsVerse(identity.libroId, identity.capitulo, identity.versiculo);
  }

  /// Devuelve el texto del versículo si existe en el corpus, o `null`.
  String? getVerseText(int libroId, int capitulo, int versiculo) {
    return _verses[libroId]?[capitulo]?[versiculo];
  }
}

/// Registro de entrada con los campos e indicios históricos disponibles
/// (notas, subrayados, pasajes guardados, documentos Firestore o registros migrados).
class LegacyVerseRecord {
  final int? versiculoId;
  final String? canonicalKey;
  final String? editionCode;
  final int? schemaVersion;
  final int? libroId;
  final int? capitulo;
  final int? versiculo;
  final String? libroNombre;
  final String? referencia;
  final String? textoSnapshot;

  const LegacyVerseRecord({
    this.versiculoId,
    this.canonicalKey,
    this.editionCode,
    this.schemaVersion,
    this.libroId,
    this.capitulo,
    this.versiculo,
    this.libroNombre,
    this.referencia,
    this.textoSnapshot,
  });

  /// Construye un registro v2 ya normalizado a partir de una [VerseIdentity] resuelta.
  factory LegacyVerseRecord.fromResolved(
    VerseIdentity identity, {
    String? libroNombre,
    String? referencia,
    String? textoSnapshot,
  }) {
    return LegacyVerseRecord(
      versiculoId: identity.numericId,
      canonicalKey: identity.canonicalKey,
      editionCode: identity.editionCode,
      schemaVersion: identity.schemaVersion,
      libroId: identity.libroId,
      capitulo: identity.capitulo,
      versiculo: identity.versiculo,
      libroNombre: libroNombre,
      referencia: referencia,
      textoSnapshot: textoSnapshot,
    );
  }
}

/// Resultado inmutable y auditable de la resolución de un [LegacyVerseRecord].
class VerseResolutionResult {
  final VerseResolutionStatus status;
  final VerseIdentity? resolved;
  final List<VerseIdentity> candidates;
  final String reason;
  final String? resolutionSource;

  const VerseResolutionResult._({
    required this.status,
    required this.resolved,
    required this.candidates,
    required this.reason,
    this.resolutionSource,
  });

  factory VerseResolutionResult.valid(
    VerseIdentity identity, {
    required String reason,
    required String resolutionSource,
  }) {
    return VerseResolutionResult._(
      status: VerseResolutionStatus.valid,
      resolved: identity,
      candidates: List.unmodifiable([identity]),
      reason: reason,
      resolutionSource: resolutionSource,
    );
  }

  factory VerseResolutionResult.unambiguous(
    VerseIdentity identity, {
    required String reason,
    required String resolutionSource,
  }) {
    return VerseResolutionResult._(
      status: VerseResolutionStatus.unambiguous,
      resolved: identity,
      candidates: List.unmodifiable([identity]),
      reason: reason,
      resolutionSource: resolutionSource,
    );
  }

  factory VerseResolutionResult.ambiguous({
    required List<VerseIdentity> candidates,
    required String reason,
  }) {
    return VerseResolutionResult._(
      status: VerseResolutionStatus.ambiguous,
      resolved: null,
      candidates: List.unmodifiable(candidates),
      reason: reason,
    );
  }

  factory VerseResolutionResult.invalid({
    required String reason,
  }) {
    return VerseResolutionResult._(
      status: VerseResolutionStatus.invalid,
      resolved: null,
      candidates: const [],
      reason: reason,
    );
  }

  bool get isResolved => resolved != null;

  /// Convierte un resultado resuelto en un [LegacyVerseRecord] v2 listo para re-evaluación idempotente.
  LegacyVerseRecord? toResolvedRecord({
    String? libroNombre,
    String? referencia,
    String? textoSnapshot,
  }) {
    final id = resolved;
    if (id == null) return null;
    return LegacyVerseRecord.fromResolved(
      id,
      libroNombre: libroNombre,
      referencia: referencia,
      textoSnapshot: textoSnapshot,
    );
  }
}

/// Resolvedor seguro de identificadores bíblicos históricos apoyado en [VerseIdentity]
/// y validado contra el corpus bíblico real ([BibleCorpusIndex]).
///
/// Garantías de seguridad:
/// - Nunca asigna automáticamente un registro ambiguo (`resolved == null`).
/// - Nunca deduce la versión de esquema (`schemaVersion`) ni la edición bíblica (`editionCode`)
///   únicamente a partir del valor numérico de `versiculoId`.
/// - Valida todos los candidatos contra el corpus real cargado.
/// - Es idempotente: re-resolver un registro ya resuelto devuelve [VerseResolutionStatus.valid]
///   con la misma [VerseIdentity].
class LegacyVerseIdResolver {
  final Map<String, BibleCorpusIndex> _corporaByEdition;
  static final Map<String, int> _bookAliasToId = _buildBookAliasIndex();

  LegacyVerseIdResolver({
    required BibleCorpusIndex corpus,
    List<BibleCorpusIndex> additionalCorpora = const [],
  }) : _corporaByEdition = {
          corpus.editionCode: corpus,
          for (final extra in additionalCorpora) extra.editionCode: extra,
        };

  /// Resuelve y clasifica un [LegacyVerseRecord] sin mutar datos ni forzar ambigüedades.
  VerseResolutionResult resolve(LegacyVerseRecord record) {
    // 1. Validar schemaVersion si fue provisto explícitamente.
    if (record.schemaVersion != null &&
        record.schemaVersion != 1 &&
        record.schemaVersion != VerseIdentity.currentSchemaVersion) {
      return VerseResolutionResult.invalid(
        reason: 'schemaVersion no soportado: ${record.schemaVersion}',
      );
    }

    // 2. Validar editionCode si fue provisto explícitamente.
    String? explicitEdition;
    if (record.editionCode != null) {
      final parsedEdition = _tryNormalizeEdition(record.editionCode!);
      if (parsedEdition == null) {
        return VerseResolutionResult.invalid(
          reason: 'Código de edición inválido: "${record.editionCode}"',
        );
      }
      explicitEdition = parsedEdition;
    }

    // 3. Caso A: El registro ya trae canonicalKey (esquema v2).
    if (record.canonicalKey != null && record.canonicalKey!.trim().isNotEmpty) {
      return _resolveFromCanonicalKey(record, explicitEdition);
    }

    // 4. Si no hay canonicalKey, exigir editionCode explícito (nunca deducir edición del número).
    if (explicitEdition == null) {
      if (_hasAnyInput(record)) {
        return VerseResolutionResult.ambiguous(
          candidates: const [],
          reason:
              'Falta código de edición bíblica (editionCode); no se deduce la edición a partir del ID numérico.',
        );
      }
      return VerseResolutionResult.invalid(
        reason: 'Registro vacío sin identificador ni metadatos.',
      );
    }

    final corpus = _corporaByEdition[explicitEdition];
    if (corpus == null) {
      return VerseResolutionResult.ambiguous(
        candidates: const [],
        reason:
            'No hay corpus cargado para validar la edición "$explicitEdition".',
      );
    }

    // 5. Extraer pistas de metadatos (coordenadas explícitas, referencia textual, nombre de libro, texto).
    final meta = _extractMetadata(record, explicitEdition);
    if (meta.hasError) {
      return VerseResolutionResult.invalid(reason: meta.errorMessage!);
    }

    // 6. Caso B: schemaVersion == 2 explícito (sin canonicalKey).
    if (record.schemaVersion == VerseIdentity.currentSchemaVersion) {
      return _resolveExplicitV2(record, explicitEdition, corpus, meta);
    }

    // 7. Caso C: schemaVersion == 1 explícito (registro histórico v1).
    if (record.schemaVersion == 1) {
      return _resolveExplicitV1(record, explicitEdition, corpus, meta);
    }

    // 8. Caso D: schemaVersion omitido (null) y sin canonicalKey.
    // Regla estricta: NO deducir la versión de esquema solo a partir del ID numérico.
    return _resolveWithoutSchemaVersion(record, explicitEdition, corpus, meta);
  }

  VerseResolutionResult _resolveFromCanonicalKey(
    LegacyVerseRecord record,
    String? explicitEdition,
  ) {
    final VerseIdentity parsed;
    try {
      parsed = VerseIdentity.parseCanonicalKey(record.canonicalKey!);
    } on FormatException catch (e) {
      return VerseResolutionResult.invalid(reason: e.message);
    } on ArgumentError catch (e) {
      return VerseResolutionResult.invalid(reason: 'Clave canónica inválida: $e');
    }

    if (explicitEdition != null && explicitEdition != parsed.editionCode) {
      return VerseResolutionResult.invalid(
        reason:
            'Contradicción de edición: canonicalKey usa ${parsed.editionCode} pero editionCode es $explicitEdition.',
      );
    }

    if (record.schemaVersion != null &&
        record.schemaVersion != VerseIdentity.currentSchemaVersion) {
      return VerseResolutionResult.invalid(
        reason:
            'Contradicción de esquema: canonicalKey v2 con schemaVersion=${record.schemaVersion}.',
      );
    }

    final corpus = _corporaByEdition[parsed.editionCode];
    if (corpus == null) {
      return VerseResolutionResult.ambiguous(
        candidates: [parsed],
        reason:
            'No hay corpus cargado para validar la edición "${parsed.editionCode}".',
      );
    }

    if (!corpus.containsIdentity(parsed)) {
      return VerseResolutionResult.invalid(
        reason:
            'La clave canónica ${parsed.canonicalKey} no existe en el corpus ${corpus.editionCode}.',
      );
    }

    final meta = _extractMetadata(record, parsed.editionCode);
    if (meta.hasError) {
      return VerseResolutionResult.invalid(reason: meta.errorMessage!);
    }

    if (!_matchesMetadata(parsed, meta, corpus)) {
      return VerseResolutionResult.invalid(
        reason:
            'Contradicción entre canonicalKey (${parsed.canonicalKey}) y los metadatos del registro.',
      );
    }

    if (record.versiculoId != null && record.versiculoId != parsed.numericId) {
      return VerseResolutionResult.invalid(
        reason:
            'Contradicción entre canonicalKey (${parsed.canonicalKey}, numericId=${parsed.numericId}) y versiculoId=${record.versiculoId}.',
      );
    }

    return VerseResolutionResult.valid(
      parsed,
      reason: 'Registro v2 válido verificado contra el corpus ${corpus.editionCode}.',
      resolutionSource: 'canonical_key',
    );
  }

  VerseResolutionResult _resolveExplicitV2(
    LegacyVerseRecord record,
    String edition,
    BibleCorpusIndex corpus,
    _ExtractedMetadata meta,
  ) {
    VerseIdentity? candidate;
    String source;

    if (record.versiculoId != null) {
      final decoded = _tryDecodeV2(record.versiculoId!, edition);
      if (decoded == null || !corpus.containsIdentity(decoded)) {
        return VerseResolutionResult.invalid(
          reason:
              'versiculoId v2 (${record.versiculoId}) no corresponde a un versículo válido en $edition.',
        );
      }
      candidate = decoded;
      source = 'v2_explicit_numeric_id';
    } else if (meta.exactIdentity != null) {
      if (!corpus.containsIdentity(meta.exactIdentity!)) {
        return VerseResolutionResult.invalid(
          reason:
              'Coordenadas v2 (${meta.exactIdentity!.canonicalKey}) no existen en el corpus $edition.',
        );
      }
      candidate = meta.exactIdentity!;
      source = meta.exactSource!;
    } else {
      return VerseResolutionResult.invalid(
        reason:
            'Registro marcado como schemaVersion=2 sin versiculoId ni coordenadas completas.',
      );
    }

    if (!_matchesMetadata(candidate, meta, corpus)) {
      return VerseResolutionResult.invalid(
        reason:
            'Contradicción entre versiculoId v2 (${candidate.canonicalKey}) y los metadatos del registro.',
      );
    }

    return VerseResolutionResult.valid(
      candidate,
      reason: 'Registro v2 explícito verificado contra el corpus $edition.',
      resolutionSource: source,
    );
  }

  VerseResolutionResult _resolveExplicitV1(
    LegacyVerseRecord record,
    String edition,
    BibleCorpusIndex corpus,
    _ExtractedMetadata meta,
  ) {
    // Si no viene versiculoId pero sí coordenadas completas/referencia exacta, resolver por metadatos.
    if (record.versiculoId == null) {
      if (meta.exactIdentity != null) {
        if (!corpus.containsIdentity(meta.exactIdentity!)) {
          return VerseResolutionResult.invalid(
            reason:
                'Referencia histórica ${meta.exactIdentity!.canonicalKey} no existe en el corpus $edition.',
          );
        }
        return VerseResolutionResult.unambiguous(
          meta.exactIdentity!,
          reason:
              'Resuelto unívocamente por metadatos históricos (${meta.exactSource}) y validado en $edition.',
          resolutionSource: meta.exactSource!,
        );
      }
      return VerseResolutionResult.invalid(
        reason: 'Registro histórico v1 sin versiculoId ni metadatos suficientes.',
      );
    }

    if (record.versiculoId! <= 0) {
      return VerseResolutionResult.invalid(
        reason: 'versiculoId histórico inválido: ${record.versiculoId}.',
      );
    }

    // Decodificar candidatos v1 y validar TODOS contra el corpus real.
    final rawCandidates = VerseIdentity.decodeLegacyCandidates(
      record.versiculoId!,
      editionCode: edition,
    );
    final validCandidates = rawCandidates
        .where(corpus.containsIdentity)
        .map(_promoteToV2)
        .toList();

    if (validCandidates.isEmpty) {
      return VerseResolutionResult.invalid(
        reason:
            'versiculoId histórico ${record.versiculoId} no corresponde a ningún versículo real del corpus $edition.',
      );
    }

    // Filtrar candidatos usando metadatos disponibles (libroId, cap, vers, referencia, libroNombre, textoSnapshot).
    final matchingByMeta = validCandidates
        .where((c) => _matchesMetadata(c, meta, corpus))
        .toList();

    if (matchingByMeta.isEmpty) {
      return VerseResolutionResult.invalid(
        reason:
            'Contradicción entre versiculoId histórico ${record.versiculoId} y los metadatos proporcionados.',
      );
    }

    if (matchingByMeta.length == 1) {
      final winner = matchingByMeta.first;
      final bool wasDisambiguatedByMeta = validCandidates.length > 1;
      final source = wasDisambiguatedByMeta
          ? _describeDisambiguationSource(meta)
          : (rawCandidates.length > 1
              ? 'legacy_corpus_disambiguation'
              : 'legacy_v1_unique');
      final reason = wasDisambiguatedByMeta
          ? 'Colisión histórica ${record.versiculoId} desambiguada con metadatos ($source) -> ${winner.canonicalKey}.'
          : (rawCandidates.length > 1
              ? 'ID histórico ${record.versiculoId} desambiguado por el corpus real $edition -> ${winner.canonicalKey}.'
              : 'ID histórico v1 ${record.versiculoId} resuelto unívocamente en $edition -> ${winner.canonicalKey}.');

      return VerseResolutionResult.unambiguous(
        winner,
        reason: reason,
        resolutionSource: source,
      );
    }

    // Múltiples candidatos siguen siendo válidos: NUNCA asignar automáticamente.
    return VerseResolutionResult.ambiguous(
      candidates: matchingByMeta,
      reason:
          'ID histórico ${record.versiculoId} es ambiguo en $edition (${matchingByMeta.map((c) => c.canonicalKey).join(' vs ')}) y no hay metadatos suficientes para desambiguarlo.',
    );
  }

  VerseResolutionResult _resolveWithoutSchemaVersion(
    LegacyVerseRecord record,
    String edition,
    BibleCorpusIndex corpus,
    _ExtractedMetadata meta,
  ) {
    // Si existen coordenadas exactas en metadatos (libroId+cap+vers o referencia completa):
    if (meta.exactIdentity != null) {
      final target = meta.exactIdentity!;
      if (!corpus.containsIdentity(target)) {
        return VerseResolutionResult.invalid(
          reason:
              'Referencia ${target.canonicalKey} no existe en el corpus $edition.',
        );
      }

      if (record.versiculoId != null) {
        final matchesV1 = record.versiculoId == target.legacyNumericId;
        final matchesV2 = record.versiculoId == target.numericId;
        if (!matchesV1 && !matchesV2) {
          return VerseResolutionResult.invalid(
            reason:
                'Contradicción entre metadatos (${target.canonicalKey}) y versiculoId=${record.versiculoId}.',
          );
        }
      }

      if (!_matchesMetadata(target, meta, corpus)) {
        return VerseResolutionResult.invalid(
          reason:
              'Contradicción interna entre los metadatos del registro para ${target.canonicalKey}.',
        );
      }

      return VerseResolutionResult.unambiguous(
        target,
        reason:
            'Resuelto unívocamente por metadatos explícitos (${meta.exactSource}) sin deducir esquema por el número.',
        resolutionSource: meta.exactSource!,
      );
    }

    // Sin schemaVersion ni coordenadas completas: evaluar candidatos v1 y v2 solo para reporte,
    // pero NUNCA asignar automáticamente deduciendo schemaVersion por el entero.
    if (record.versiculoId == null) {
      return VerseResolutionResult.invalid(
        reason: 'Registro sin versiculoId ni coordenadas completas.',
      );
    }

    if (record.versiculoId! <= 0) {
      return VerseResolutionResult.invalid(
        reason: 'versiculoId inválido: ${record.versiculoId}.',
      );
    }

    final candidateSet = <String, VerseIdentity>{};

    // Candidatos interpretando como v1
    for (final c in VerseIdentity.decodeLegacyCandidates(
      record.versiculoId!,
      editionCode: edition,
    )) {
      if (corpus.containsIdentity(c)) {
        final promoted = _promoteToV2(c);
        candidateSet[promoted.canonicalKey] = promoted;
      }
    }

    // Candidato interpretando como v2
    final v2Candidate = _tryDecodeV2(record.versiculoId!, edition);
    if (v2Candidate != null && corpus.containsIdentity(v2Candidate)) {
      candidateSet[v2Candidate.canonicalKey] = v2Candidate;
    }

    if (candidateSet.isEmpty) {
      return VerseResolutionResult.invalid(
        reason:
            'versiculoId ${record.versiculoId} no coincide con ningún versículo válido en $edition (ni en esquema v1 ni v2).',
      );
    }

    final filtered = candidateSet.values
        .where((c) => _matchesMetadata(c, meta, corpus))
        .toList();

    if (filtered.isEmpty) {
      return VerseResolutionResult.invalid(
        reason:
            'Contradicción entre versiculoId ${record.versiculoId} y los metadatos proporcionados.',
      );
    }

    // Si hay metadatos parciales (ej. libroNombre o textoSnapshot) que dejan exactamente 1 candidato:
    if (filtered.length == 1 && meta.hasAnyDisambiguatingMetadata) {
      final winner = filtered.first;
      return VerseResolutionResult.unambiguous(
        winner,
        reason:
            'Resuelto unívocamente mediante metadatos (${_describeDisambiguationSource(meta)}) -> ${winner.canonicalKey}.',
        resolutionSource: _describeDisambiguationSource(meta),
      );
    }

    // Si solo había un versiculoId numérico sin schemaVersion ni metadatos:
    // NO deducir la versión solo por el ID numérico.
    return VerseResolutionResult.ambiguous(
      candidates: filtered,
      reason:
          'No se puede deducir schemaVersion solo por el ID numérico (${record.versiculoId}); se requiere schemaVersion explícito o metadatos de referencia.',
    );
  }

  VerseIdentity _promoteToV2(VerseIdentity legacy) {
    return VerseIdentity(
      editionCode: legacy.editionCode,
      libroId: legacy.libroId,
      capitulo: legacy.capitulo,
      versiculo: legacy.versiculo,
      schemaVersion: VerseIdentity.currentSchemaVersion,
    );
  }

  VerseIdentity? _tryDecodeV2(int numericId, String edition) {
    if (numericId < 1001001) return null;
    try {
      final decoded = VerseIdentity.fromNumericId(
        numericId,
        editionCode: edition,
      );
      if (decoded.numericId != numericId) return null;
      return decoded;
    } on ArgumentError {
      return null;
    }
  }

  String? _tryNormalizeEdition(String raw) {
    try {
      return VerseIdentity(
        editionCode: raw,
        libroId: 1,
        capitulo: 1,
        versiculo: 1,
      ).editionCode;
    } on ArgumentError {
      return null;
    }
  }

  bool _hasAnyInput(LegacyVerseRecord r) {
    return r.versiculoId != null ||
        (r.canonicalKey != null && r.canonicalKey!.trim().isNotEmpty) ||
        r.libroId != null ||
        r.capitulo != null ||
        r.versiculo != null ||
        (r.libroNombre != null && r.libroNombre!.trim().isNotEmpty) ||
        (r.referencia != null && r.referencia!.trim().isNotEmpty) ||
        (r.textoSnapshot != null && r.textoSnapshot!.trim().isNotEmpty);
  }

  _ExtractedMetadata _extractMetadata(LegacyVerseRecord record, String edition) {
    int? libroId = record.libroId;
    int? capitulo = record.capitulo;
    int? versiculo = record.versiculo;
    String? exactSource;

    if (libroId != null && (libroId < 1 || libroId > 999)) {
      return _ExtractedMetadata.error('libroId fuera de rango: $libroId');
    }
    if (capitulo != null && (capitulo < 1 || capitulo > 999)) {
      return _ExtractedMetadata.error('capitulo fuera de rango: $capitulo');
    }
    if (versiculo != null && (versiculo < 1 || versiculo > 999)) {
      return _ExtractedMetadata.error('versiculo fuera de rango: $versiculo');
    }

    // Resolver libroNombre si fue provisto.
    int? bookIdFromName;
    if (record.libroNombre != null && record.libroNombre!.trim().isNotEmpty) {
      bookIdFromName = resolveBookIdByName(record.libroNombre!);
      if (bookIdFromName == null) {
        return _ExtractedMetadata.error(
          'Nombre de libro no reconocido: "${record.libroNombre}"',
        );
      }
      if (libroId != null && libroId != bookIdFromName) {
        return _ExtractedMetadata.error(
          'Contradicción entre libroId=$libroId y libroNombre="${record.libroNombre}" (libro $bookIdFromName).',
        );
      }
      libroId = bookIdFromName;
    }

    // Parsear referencia textual (ej. "Salmos 101:1" o "Prov 1:1").
    int? refBookId;
    int? refCap;
    int? refVerse;
    if (record.referencia != null && record.referencia!.trim().isNotEmpty) {
      final parsedRef = BibleReferenceParser.parse(record.referencia!);
      if (parsedRef == null) {
        return _ExtractedMetadata.error(
          'No se pudo interpretar la referencia textual: "${record.referencia}"',
        );
      }
      refBookId = resolveBookIdByName(parsedRef.bookQuery);
      if (refBookId == null) {
        return _ExtractedMetadata.error(
          'Libro no reconocido en referencia "${record.referencia}" ("${parsedRef.bookQuery}").',
        );
      }
      if (parsedRef.ranges.length == 1 && parsedRef.ranges.first.isSingleVerse) {
        refCap = parsedRef.ranges.first.startChapter;
        refVerse = parsedRef.ranges.first.startVerse;
      }

      if (libroId != null && libroId != refBookId) {
        return _ExtractedMetadata.error(
          'Contradicción entre libro ($libroId) y referencia "${record.referencia}" (libro $refBookId).',
        );
      }
      if (capitulo != null && refCap != null && capitulo != refCap) {
        return _ExtractedMetadata.error(
          'Contradicción entre capitulo ($capitulo) y referencia "${record.referencia}" (cap $refCap).',
        );
      }
      if (versiculo != null && refVerse != null && versiculo != refVerse) {
        return _ExtractedMetadata.error(
          'Contradicción entre versiculo ($versiculo) y referencia "${record.referencia}" (v $refVerse).',
        );
      }

      libroId ??= refBookId;
      capitulo ??= refCap;
      versiculo ??= refVerse;
    }

    VerseIdentity? exactIdentity;
    if (libroId != null && capitulo != null && versiculo != null) {
      exactIdentity = VerseIdentity(
        editionCode: edition,
        libroId: libroId,
        capitulo: capitulo,
        versiculo: versiculo,
      );
      if (record.libroId != null &&
          record.capitulo != null &&
          record.versiculo != null) {
        exactSource = 'metadata_coordinates';
      } else if (refBookId != null && refCap != null && refVerse != null) {
        exactSource = 'metadata_reference';
      } else {
        exactSource = 'metadata_combined';
      }
    }

    final normalizedSnapshot =
        (record.textoSnapshot != null && record.textoSnapshot!.trim().isNotEmpty)
            ? _normalizeText(record.textoSnapshot!)
            : null;

    return _ExtractedMetadata(
      libroId: libroId,
      capitulo: capitulo,
      versiculo: versiculo,
      hasBookName: bookIdFromName != null,
      hasReference: refBookId != null,
      normalizedTextSnapshot: normalizedSnapshot,
      exactIdentity: exactIdentity,
      exactSource: exactSource,
    );
  }

  bool _matchesMetadata(
    VerseIdentity candidate,
    _ExtractedMetadata meta,
    BibleCorpusIndex corpus,
  ) {
    if (meta.libroId != null && candidate.libroId != meta.libroId) {
      return false;
    }
    if (meta.capitulo != null && candidate.capitulo != meta.capitulo) {
      return false;
    }
    if (meta.versiculo != null && candidate.versiculo != meta.versiculo) {
      return false;
    }
    if (meta.normalizedTextSnapshot != null) {
      final corpusText = corpus.getVerseText(
        candidate.libroId,
        candidate.capitulo,
        candidate.versiculo,
      );
      if (corpusText == null) return false;
      final normalizedCorpus = _normalizeText(corpusText);
      // Coincidencia exacta o por inclusión sustancial (ej. snapshot recortado)
      final snap = meta.normalizedTextSnapshot!;
      if (normalizedCorpus != snap &&
          !normalizedCorpus.contains(snap) &&
          !snap.contains(normalizedCorpus)) {
        return false;
      }
    }
    return true;
  }

  String _describeDisambiguationSource(_ExtractedMetadata meta) {
    if (meta.hasReference) return 'metadata_reference';
    if (meta.hasBookName) return 'metadata_book_name';
    if (meta.libroId != null) return 'metadata_libro_id';
    if (meta.normalizedTextSnapshot != null) return 'metadata_text_snapshot';
    return 'metadata';
  }

  /// Resuelve un nombre o abreviatura de libro bíblico (en español) a su `libroId` (1..66).
  static int? resolveBookIdByName(String rawName) {
    final normalized = _normalizeBookKey(rawName);
    if (normalized.isEmpty) return null;
    return _bookAliasToId[normalized];
  }

  static Map<String, int> _buildBookAliasIndex() {
    final map = <String, int>{};

    void addAlias(String alias, int id) {
      final key = _normalizeBookKey(alias);
      if (key.isNotEmpty) {
        map[key] = id;
      }
    }

    for (final book in BibleInitialData.books) {
      addAlias(book.nombre, book.id);
      addAlias(book.abreviatura, book.id);
      // Variante sin espacios para libros numerados (ej. "1cor", "1sam")
      addAlias(book.nombre.replaceAll(' ', ''), book.id);
      addAlias(book.abreviatura.replaceAll(' ', ''), book.id);
    }

    // Alias frecuentes usados en referencias y citas históricas de Verbum
    const extraAliases = <String, int>{
      'gn': 1,
      'gen': 1,
      'ex': 2,
      'exo': 2,
      'lv': 3,
      'nm': 4,
      'num': 4,
      'dt': 5,
      'deut': 5,
      'salmo': 19,
      'sal': 19,
      'sl': 19,
      'ps': 19,
      'pr': 20,
      'pro': 20,
      'prov': 20,
      'proverbio': 20,
      'cantar': 22,
      'cantar de los cantares': 22,
      'is': 23,
      'jr': 24,
      'ez': 26,
      'dn': 27,
      'mt': 40,
      'mc': 41,
      'mr': 41,
      'lc': 42,
      'jn': 43,
      'hch': 44,
      'rm': 45,
      'rom': 45,
      '1co': 46,
      '2co': 47,
      'ga': 48,
      'gal': 48,
      'ef': 49,
      'flp': 50,
      'fil': 50,
      'col': 51,
      '1ts': 52,
      '2ts': 53,
      '1tm': 54,
      '2tm': 55,
      'tt': 56,
      'flm': 57,
      'hb': 58,
      'heb': 58,
      'st': 59,
      'stg': 59,
      'sant': 59,
      '1p': 60,
      '2p': 61,
      '1jn': 62,
      '2jn': 63,
      '3jn': 64,
      'jd': 65,
      'ap': 66,
      'apoc': 66,
    };

    for (final entry in extraAliases.entries) {
      addAlias(entry.key, entry.value);
    }

    return Map.unmodifiable(map);
  }

  static String _normalizeBookKey(String input) {
    return _stripAccents(input.trim().toLowerCase())
        .replaceAll('.', '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String _normalizeText(String input) {
    return _stripAccents(input.trim().toLowerCase())
        .replaceAll(RegExp(r'[^\w\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String _stripAccents(String input) {
    const replacements = {
      'á': 'a',
      'é': 'e',
      'í': 'i',
      'ó': 'o',
      'ú': 'u',
      'ü': 'u',
      'ñ': 'n',
    };
    final buffer = StringBuffer();
    for (int i = 0; i < input.length; i++) {
      final ch = input[i];
      buffer.write(replacements[ch] ?? ch);
    }
    return buffer.toString();
  }
}

class _ExtractedMetadata {
  final int? libroId;
  final int? capitulo;
  final int? versiculo;
  final bool hasBookName;
  final bool hasReference;
  final String? normalizedTextSnapshot;
  final VerseIdentity? exactIdentity;
  final String? exactSource;
  final String? errorMessage;

  const _ExtractedMetadata({
    this.libroId,
    this.capitulo,
    this.versiculo,
    this.hasBookName = false,
    this.hasReference = false,
    this.normalizedTextSnapshot,
    this.exactIdentity,
    this.exactSource,
    this.errorMessage,
  });

  factory _ExtractedMetadata.error(String message) =>
      _ExtractedMetadata(errorMessage: message);

  bool get hasError => errorMessage != null;

  bool get hasAnyDisambiguatingMetadata =>
      libroId != null ||
      capitulo != null ||
      versiculo != null ||
      hasBookName ||
      hasReference ||
      normalizedTextSnapshot != null;
}
