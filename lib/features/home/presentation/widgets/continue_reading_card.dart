import 'package:flutter/material.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../profile/models/bookmark.dart';

class ContinueReadingCard extends StatelessWidget {
  final Bookmark? bookmark;
  final VoidCallback onTap;
  final VoidCallback? onResetToZero;

  const ContinueReadingCard({
    super.key,
    required this.bookmark,
    required this.onTap,
    this.onResetToZero,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final surfaceColor = isDark ? AppTheme.darkSurface : AppTheme.lightSurface;
    final primaryText = isDark ? AppTheme.ivoryText : const Color(0xFF1B1B1E);
    final secondaryText =
        isDark ? AppTheme.mutedIvory : const Color(0xFF535049);
    final gold = isDark ? AppTheme.primaryGold : const Color(0xFF9A7B22);

    final isAtStart = bookmark == null ||
        (bookmark!.libroId == 1 &&
            bookmark!.capitulo == 1 &&
            bookmark!.versiculo == 1);

    final ref = bookmark?.referencia ?? 'Gn 1:1';
    final bookName = bookmark?.libroNombre ?? 'Génesis';
    final actionTitle = isAtStart ? 'Comenzar lectura en $ref' : 'Continuar lectura en $ref';
    final statusSubtitle = isAtStart ? 'Lectura continua' : 'Tu último marcador';

    return Semantics(
      button: true,
      label: '$actionTitle, $bookName',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: surfaceColor,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: AppTheme.sageAccent.withValues(alpha: isDark ? 0.35 : 0.4),
              width: 1.1,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: AppTheme.sageAccent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: AppTheme.sageAccent.withValues(alpha: 0.35),
                  ),
                ),
                child: const Icon(
                  Icons.bookmark_added_rounded,
                  color: AppTheme.sageAccent,
                  size: 22,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: gold.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'CONTINUAR LECTURA',
                            style: AppTheme.uiStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.7,
                              color: gold,
                            ),
                          ),
                        ),
                        Text(
                          statusSubtitle,
                          style: AppTheme.uiStyle(
                            fontSize: 12,
                            color: secondaryText,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      actionTitle,
                      style: AppTheme.uiStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: primaryText,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      bookName,
                      style: AppTheme.uiStyle(
                        fontSize: 12.5,
                        color: secondaryText,
                      ),
                    ),
                  ],
                ),
              ),
              if (!isAtStart && onResetToZero != null)
                IconButton(
                  tooltip: 'Reiniciar lectura continua en Génesis 1:1',
                  onPressed: onResetToZero,
                  icon: Icon(
                    Icons.restart_alt_rounded,
                    size: 20,
                    color: secondaryText,
                  ),
                ),
              Icon(
                Icons.arrow_forward_ios_rounded,
                size: 14,
                color: gold,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
