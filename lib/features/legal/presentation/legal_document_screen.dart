import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../models/legal_documents.dart';

/// Visor público y responsive (claro/oscuro) de los 5 documentos legales de Verbum 2.0.
/// Accesible sin iniciar sesión.
class LegalDocumentScreen extends StatelessWidget {
  final LegalDocumentType documentType;

  const LegalDocumentScreen({super.key, required this.documentType});

  @override
  Widget build(BuildContext context) {
    final doc = LegalDocumentsCatalog.get(documentType);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surface = isDark ? AppTheme.darkSurface : AppTheme.lightSurface;
    final primaryText = isDark ? AppTheme.ivoryText : AppTheme.lightInk;
    final secondaryText = isDark ? AppTheme.mutedIvory : AppTheme.lightMutedInk;
    final gold = isDark ? AppTheme.primaryGold : AppTheme.lightGold;

    return Scaffold(
      appBar: AppBar(title: Text(doc.type.title)),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
              children: [
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: surface,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: gold.withValues(alpha: 0.35)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'VERSIÓN ${doc.version} · DOCUMENTO PÚBLICO',
                        style: AppTheme.uiStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.3,
                          color: gold,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        doc.type.title,
                        style: AppTheme.scriptureStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: primaryText,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        doc.subtitle,
                        style: AppTheme.uiStyle(
                          fontSize: 12.5,
                          color: secondaryText,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                ...doc.sections.map(
                  (sec) => Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: surface,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: primaryText.withValues(alpha: 0.08),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          sec.heading,
                          style: AppTheme.uiStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: gold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          sec.body,
                          style: AppTheme.uiStyle(
                            fontSize: 13.5,
                            height: 1.55,
                            color: primaryText,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
