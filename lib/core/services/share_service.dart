import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../config/app_config.dart';
import '../theme/app_theme.dart';
import '../../features/forum/presentation/forum_screen.dart';

class ShareService {
  ShareService._();

  /// Formatea un pasaje bíblico para copiar o compartir con atribución oficial
  /// y enlace público de Verbum (nunca incluye `localhost` ni datos privados).
  static String formatSharedPassage({
    required String reference,
    required String text,
    String version = 'RVR09',
    int? bookId,
    int? chapter,
    int? verse,
  }) {
    final cleanText = text.trim();
    final cleanRef = reference.trim();
    final cleanVersion = version.trim().isEmpty ? 'RVR09' : version.trim();
    final shareUrl = AppConfig.buildPassageDeepLink(
      bookId: bookId,
      chapter: chapter,
      verse: verse,
      edition: cleanVersion,
    );

    return '«$cleanText»\n\n'
        '— $cleanRef ($cleanVersion)\n'
        '${AppConfig.shareBrandLine}\n'
        '$shareUrl';
  }

  /// Comparte un versículo o pasaje bíblico con formato editorial y enlace público.
  static Future<void> shareVerse({
    required BuildContext context,
    required String reference,
    required String text,
    String version = 'RVR09',
    int? bookId,
    int? chapter,
    int? verse,
  }) async {
    final shareText = formatSharedPassage(
      reference: reference,
      text: text,
      version: version,
      bookId: bookId,
      chapter: chapter,
      verse: verse,
    );

    _showShareModal(
      context: context,
      reference: reference,
      text: text,
      version: version,
      fullFormattedText: shareText,
    );
  }

  static void _showShareModal({
    required BuildContext context,
    required String reference,
    required String text,
    required String version,
    required String fullFormattedText,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final gold = isDark ? AppTheme.primaryGold : AppTheme.lightGold;

    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: gold.withValues(alpha: 0.15),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(Icons.share_rounded, color: gold, size: 20),
                        ),
                        const SizedBox(width: 10),
                        const Text(
                          'Compartir la Palabra',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 20),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Vista previa de la tarjeta devocional
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: isDark ? AppTheme.darkSurface : AppTheme.lightSurface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: gold.withValues(alpha: 0.35),
                      width: 1.2,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$reference ($version)',
                        style: TextStyle(
                          color: gold,
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '«$text»',
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: AppTheme.scriptureStyle(
                          fontSize: 14,
                          height: 1.5,
                          color: isDark ? AppTheme.ivoryText : AppTheme.lightInk,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '${AppConfig.shareBrandLine} · ${AppConfig.publicDisplayHost}',
                        style: AppTheme.uiStyle(
                          fontSize: 11,
                          color: isDark ? AppTheme.mutedIvory : AppTheme.lightMutedInk,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),

                // Opciones de compartir
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    // 1. Copiar al portapapeles
                    _buildShareAction(
                      context: ctx,
                      icon: Icons.copy_rounded,
                      label: 'Copiar',
                      color: gold,
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: fullFormattedText));
                        Navigator.pop(ctx);
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Pasaje copiado con enlace de Verbum'),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      },
                    ),

                    // 2. Compartir en WhatsApp
                    _buildShareAction(
                      context: ctx,
                      icon: Icons.chat_rounded,
                      label: 'WhatsApp',
                      color: const Color(0xFF25D366),
                      onTap: () {
                        Navigator.pop(ctx);
                        Clipboard.setData(ClipboardData(text: fullFormattedText));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Copiado para WhatsApp con enlace público de Verbum'),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      },
                    ),

                    // 3. Compartir en el Foro Verbum
                    _buildShareAction(
                      context: ctx,
                      icon: Icons.forum_rounded,
                      label: 'En el Foro',
                      color: const Color(0xFF2A7B9B),
                      onTap: () {
                        Navigator.pop(ctx);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => ForumScreen(
                              initialTitle: 'Reflexión sobre $reference',
                              initialContent: '«$text» — $reference ($version)',
                              initialCategory: 'Reflexión',
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        );
      },
    );
  }

  static Widget _buildShareAction({
    required BuildContext context,
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.15),
                shape: BoxShape.circle,
                border: Border.all(color: color.withValues(alpha: 0.4), width: 1.2),
              ),
              child: Icon(icon, color: color, size: 22),
            ),
            const SizedBox(height: 8),
            Text(
              label,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
            ),
          ],
        ),
      ),
    );
  }
}
