import 'package:flutter/material.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../profile/models/saved_passage.dart';
import '../../models/bible_verse.dart';

/// Representa una selección consecutiva de uno o más versículos para guardar
/// como un único [SavedPassage] con identidad canónica y edición bíblica.
class VerseRangeSelection {
  final List<BibleVerse> verses;

  VerseRangeSelection._(this.verses);

  /// Construye un rango consecutivo ordenado a partir de la lista de versículos
  /// disponibles y los extremos seleccionados [anchor] y [target].
  /// Ambos versículos deben pertenecer al mismo libro y edición bíblica.
  static VerseRangeSelection? build({
    required List<BibleVerse> availableVerses,
    required BibleVerse anchor,
    required BibleVerse target,
  }) {
    if (anchor.libroId != target.libroId ||
        anchor.editionCode != target.editionCode) {
      return null;
    }

    int pos(BibleVerse v) => (v.capitulo * 1000) + v.numero;
    final startPos = pos(anchor) <= pos(target) ? pos(anchor) : pos(target);
    final endPos = pos(anchor) <= pos(target) ? pos(target) : pos(anchor);

    final selected = availableVerses
        .where((v) =>
            v.libroId == anchor.libroId &&
            v.editionCode == anchor.editionCode &&
            pos(v) >= startPos &&
            pos(v) <= endPos)
        .toList()
      ..sort((a, b) => pos(a).compareTo(pos(b)));

    if (selected.isEmpty) return null;
    return VerseRangeSelection._(List.unmodifiable(selected));
  }

  BibleVerse get start => verses.first;
  BibleVerse get end => verses.last;
  int get count => verses.length;
  bool get isMultiVerse => verses.length > 1;

  bool containsVerse(BibleVerse verse) {
    return verses.any((v) => v.canonicalKey == verse.canonicalKey);
  }

  /// Etiqueta legible del rango (ej. `Sal 23:1-6` o `Sal 23:1`).
  String get displayReference {
    if (!isMultiVerse) return start.referencia;
    if (start.capitulo == end.capitulo) {
      final bookLabel =
          start.libroAbreviatura ?? start.libroNombre ?? 'Libro ${start.libroId}';
      return '$bookLabel ${start.capitulo}:${start.numero}-${end.numero}';
    }
    return '${start.referencia} - ${end.referencia}';
  }

  /// Texto completo concatenado de todos los versículos seleccionados.
  String get combinedText {
    if (!isMultiVerse) return start.texto;
    return verses.map((v) => '${v.numero} ${v.texto}').join(' ');
  }

  /// Convierte el rango seleccionado en un único [SavedPassage] con identidad canónica.
  SavedPassage toSavedPassage({
    int perfilId = 1,
    String? titulo,
    required String etiqueta,
    required String color,
    String? notas,
    DateTime? fechaGuardado,
  }) {
    return SavedPassage(
      perfilId: perfilId,
      titulo: (titulo != null && titulo.trim().isNotEmpty) ? titulo.trim() : null,
      referenciaInicio: start.referencia,
      referenciaFin: isMultiVerse ? end.referencia : null,
      libroId: start.libroId,
      capituloInicio: start.capitulo,
      versiculoInicio: start.numero,
      capituloFin: isMultiVerse ? end.capitulo : null,
      versiculoFin: isMultiVerse ? end.numero : null,
      textoSnapshot: combinedText,
      etiqueta: etiqueta,
      color: color,
      fechaGuardado: fechaGuardado ?? DateTime.now(),
      notas: (notas != null && notas.trim().isNotEmpty) ? notas.trim() : null,
      editionCode: start.editionCode,
      schemaVersion: start.schemaVersion,
      canonicalStartKey: start.canonicalKey,
      canonicalEndKey: end.canonicalKey,
    );
  }
}

/// Barra inferior compartida para mostrar el rango de versículos seleccionados,
/// guardar el pasaje completo o cancelar la selección.
class VerseSelectionBar extends StatelessWidget {
  final VerseRangeSelection selection;
  final VoidCallback onSave;
  final VoidCallback onCancel;

  const VerseSelectionBar({
    super.key,
    required this.selection,
    required this.onSave,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final countLabel = selection.count == 1
        ? '1 versículo'
        : '${selection.count} versículos';

    final infoSection = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 2),
          child: Icon(
            Icons.checklist_rounded,
            color: AppTheme.primaryGold,
            size: 20,
          ),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                selection.displayReference,
                softWrap: true,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '$countLabel · Toca otro versículo para ajustar el rango',
                softWrap: true,
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ],
          ),
        ),
      ],
    );

    final actionsSection = Wrap(
      spacing: 8,
      runSpacing: 8,
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TextButton(
          onPressed: onCancel,
          child: const Text('Cancelar'),
        ),
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.primaryGold,
            foregroundColor: Colors.black,
          ),
          onPressed: onSave,
          icon: const Icon(Icons.bookmark_added_rounded, size: 16),
          label: const Text('Guardar pasaje'),
        ),
      ],
    );

    return Material(
      elevation: 8,
      color: isDark ? const Color(0xFF1F2227) : const Color(0xFFFFFBF2),
      child: SafeArea(
        top: false,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(
                color: AppTheme.primaryGold.withValues(alpha: 0.45),
                width: 1.2,
              ),
            ),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final useStackedLayout =
                  constraints.maxWidth < 600 || textScale > 1.2;

              if (useStackedLayout) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    infoSection,
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerRight,
                      child: actionsSection,
                    ),
                  ],
                );
              }

              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(child: infoSection),
                  const SizedBox(width: 12),
                  Flexible(
                    flex: 0,
                    child: actionsSection,
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
