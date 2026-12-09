import 'package:flutter/material.dart';
import '../../../core/utils/verse_identity.dart';
import '../../bible/models/bible_verse.dart';
import '../../profile/models/saved_passage.dart';

/// Cinco temáticas ecuménicas definitivas de «Guía bíblica para tu día» (Bloque 5B).
enum DailyWordTheme {
  amor,
  dineroTrabajo,
  salud,
  amistadArmonia,
  paz;

  String get label {
    switch (this) {
      case DailyWordTheme.amor:
        return 'Amor';
      case DailyWordTheme.dineroTrabajo:
        return 'Dinero y trabajo';
      case DailyWordTheme.salud:
        return 'Salud';
      case DailyWordTheme.amistadArmonia:
        return 'Amistad y armonía';
      case DailyWordTheme.paz:
        return 'Paz';
    }
  }

  IconData get icon {
    switch (this) {
      case DailyWordTheme.amor:
        return Icons.favorite_outline_rounded;
      case DailyWordTheme.dineroTrabajo:
        return Icons.work_outline_rounded;
      case DailyWordTheme.salud:
        return Icons.spa_outlined;
      case DailyWordTheme.amistadArmonia:
        return Icons.diversity_3_outlined;
      case DailyWordTheme.paz:
        return Icons.air_rounded;
    }
  }
}

/// Especificación curada de un pasaje cuya lectura real proviene siempre
/// del corpus bíblico RVR09 local (100% offline, sin textos inventados).
class DailyWordEntry {
  final String id;
  final int libroId;
  final String libroNombre;
  final String abreviatura;
  final int capitulo;
  final int versiculoInicio;
  final int versiculoFin;
  final DailyWordTheme theme;
  final String reflectionPrompt;

  const DailyWordEntry({
    required this.id,
    required this.libroId,
    required this.libroNombre,
    required this.abreviatura,
    required this.capitulo,
    required this.versiculoInicio,
    required this.versiculoFin,
    required this.theme,
    required this.reflectionPrompt,
  });

  String get reference => versiculoInicio == versiculoFin
      ? '$libroNombre $capitulo:$versiculoInicio'
      : '$libroNombre $capitulo:$versiculoInicio-$versiculoFin';

  String get shortStartRef => '$abreviatura $capitulo:$versiculoInicio';
  String? get shortEndRef => versiculoInicio == versiculoFin
      ? null
      : '$abreviatura $capitulo:$versiculoFin';
}

/// Pasaje resuelto desde el corpus bíblico real RVR09, listo para leer, guardar y compartir.
class DailyWordPassage {
  final DailyWordEntry entry;
  final List<BibleVerse> verses;
  final String text;
  final String dateKey;
  final bool isDailyDefault;

  const DailyWordPassage({
    required this.entry,
    required this.verses,
    required this.text,
    required this.dateKey,
    required this.isDailyDefault,
  });

  String get reference => entry.reference;
  DailyWordTheme get theme => entry.theme;

  List<String> get verseKeys =>
      verses.map((v) => v.canonicalKey).toList(growable: false);

  String get canonicalStartKey => verses.isNotEmpty
      ? verses.first.canonicalKey
      : VerseIdentity(
          editionCode: VerseIdentity.defaultEditionCode,
          libroId: entry.libroId,
          capitulo: entry.capitulo,
          versiculo: entry.versiculoInicio,
        ).canonicalKey;

  String get canonicalEndKey => verses.isNotEmpty
      ? verses.last.canonicalKey
      : VerseIdentity(
          editionCode: VerseIdentity.defaultEditionCode,
          libroId: entry.libroId,
          capitulo: entry.capitulo,
          versiculo: entry.versiculoFin,
        ).canonicalKey;

  /// Construye un [SavedPassage] con identidad canónica v2 completa para el Relicario.
  SavedPassage toSavedPassage({DateTime? now}) {
    final ts = now ?? DateTime.now();
    return SavedPassage(
      editionCode: VerseIdentity.defaultEditionCode,
      schemaVersion: VerseIdentity.currentSchemaVersion,
      libroId: entry.libroId,
      capituloInicio: entry.capitulo,
      versiculoInicio: entry.versiculoInicio,
      capituloFin: entry.capitulo,
      versiculoFin: entry.versiculoFin,
      canonicalStartKey: canonicalStartKey,
      canonicalEndKey: canonicalEndKey,
      verseKeys: verseKeys.isNotEmpty ? verseKeys : null,
      referenciaInicio: entry.shortStartRef,
      referenciaFin: entry.shortEndRef,
      titulo: 'Guía bíblica · ${entry.theme.label}',
      textoSnapshot: text,
      etiqueta: entry.theme.label,
      fechaGuardado: ts,
      updatedAt: ts,
    );
  }
}
