import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../profile/models/user_annotation.dart';

/// Marcador visual dorado que aparece junto al número del versículo en ambos
/// lectores bíblicos cuando el versículo posee notas personales.
///
/// - Muestra un icono dorado acorde al diseño de Verbum.
/// - Añade contador numérico cuando existen múltiples notas (`notes.length > 1`).
/// - En Web (`enableHoverPreview`), muestra una vista previa al pasar el mouse.
/// - Al pulsar, delega en [onTap] para abrir `VerseNotesSheet`.
class VerseNoteMarker extends StatelessWidget {
  final List<UserNote> notes;
  final VoidCallback onTap;
  final double fontSize;
  final bool enableHoverPreview;

  const VerseNoteMarker({
    super.key,
    required this.notes,
    required this.onTap,
    this.fontSize = 18.0,
    this.enableHoverPreview = kIsWeb,
  });

  /// Construye un texto conciso de vista previa para tooltip en Web.
  static String buildPreviewMessage(List<UserNote> notes) {
    if (notes.isEmpty) return '';
    String clip(String raw, int maxChars) {
      final clean = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (clean.length <= maxChars) return clean;
      return '${clean.substring(0, maxChars - 1)}…';
    }

    if (notes.length == 1) {
      return clip(notes.first.contenido, 96);
    }

    final first = clip(notes.first.contenido, 72);
    final remaining = notes.length - 1;
    final plural = remaining == 1 ? 'nota más' : 'notas más';
    return '${notes.length} notas: $first (+$remaining $plural)';
  }

  @override
  Widget build(BuildContext context) {
    if (notes.isEmpty) return const SizedBox.shrink();

    final count = notes.length;
    final iconSize = (fontSize * 0.78).clamp(13.0, 18.0);
    final countFontSize = (fontSize * 0.62).clamp(10.0, 13.0);
    final semanticLabel = count == 1
        ? 'Ver 1 nota del versículo'
        : 'Ver $count notas del versículo';

    Widget badge = Semantics(
      button: true,
      label: semanticLabel,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            margin: const EdgeInsets.only(left: 4.0),
            padding: EdgeInsets.symmetric(
              horizontal: count > 1 ? 5.0 : 3.5,
              vertical: 1.5,
            ),
            decoration: BoxDecoration(
              color: AppTheme.primaryGold.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: AppTheme.primaryGold.withValues(alpha: 0.45),
                width: 0.9,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Icon(
                  Icons.sticky_note_2_rounded,
                  size: iconSize,
                  color: AppTheme.primaryGold,
                ),
                if (count > 1) ...[
                  const SizedBox(width: 2.5),
                  Text(
                    '$count',
                    style: TextStyle(
                      fontSize: countFontSize,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.primaryGold,
                      height: 1.0,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );

    if (enableHoverPreview) {
      badge = Tooltip(
        message: buildPreviewMessage(notes),
        waitDuration: const Duration(milliseconds: 250),
        preferBelow: false,
        decoration: BoxDecoration(
          color: const Color(0xFF1F1C18),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: AppTheme.primaryGold.withValues(alpha: 0.5),
            width: 0.8,
          ),
        ),
        textStyle: const TextStyle(
          color: Color(0xFFF5EFE6),
          fontSize: 12,
          height: 1.35,
        ),
        child: badge,
      );
    }

    return badge;
  }
}
