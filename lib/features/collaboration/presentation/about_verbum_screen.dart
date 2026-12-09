import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_config.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/theme/app_theme.dart';
import '../models/collaboration_config.dart';
import 'collaboration_screen.dart';

/// Pantalla discreta y sobria «Acerca de Verbum» con acceso sereno a colaboración.
class AboutVerbumScreen extends ConsumerWidget {
  const AboutVerbumScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isCustodio = ref.watch(isCustodioProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surface = isDark ? AppTheme.darkSurface : AppTheme.lightSurface;
    final primaryText = isDark ? AppTheme.ivoryText : AppTheme.lightInk;
    final secondaryText = isDark ? AppTheme.mutedIvory : AppTheme.lightMutedInk;
    final gold = isDark ? AppTheme.primaryGold : AppTheme.lightGold;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Acerca de Verbum'),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
              children: [
                Container(
                  padding: const EdgeInsets.all(22),
                  decoration: BoxDecoration(
                    color: surface,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: gold.withValues(alpha: isDark ? 0.3 : 0.36),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'VERBUM 2.0',
                        style: AppTheme.scriptureStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          height: 1.2,
                          color: gold,
                        ).copyWith(letterSpacing: 2.4),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '«${CollaborationConfig.institutionalMotto}»',
                        style: AppTheme.scriptureStyle(
                          fontSize: 18,
                          height: 1.55,
                          color: primaryText,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Verbum es una plataforma bíblica cristiana de carácter ecuménico, '
                        'abierta a personas y comunidades de todas las tradiciones cristianas. '
                        'Su propósito es acompañar la lectura, el estudio, la reflexión personal '
                        'y el encuentro respetuoso en torno a las Sagradas Escrituras.',
                        style: AppTheme.uiStyle(
                          fontSize: 13.5,
                          height: 1.55,
                          color: secondaryText,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'Edición bíblica incluida: Reina-Valera 1909 (RVR09), dominio público, '
                        'disponible íntegramente sin conexión.',
                        style: AppTheme.uiStyle(
                          fontSize: 12.5,
                          height: 1.5,
                          color: secondaryText,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        AppConfig.publicBaseUrl,
                        style: AppTheme.uiStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: gold,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Card(
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(
                      color: gold.withValues(alpha: isDark ? 0.24 : 0.3),
                    ),
                  ),
                  child: ListTile(
                    leading: Icon(Icons.volunteer_activism_outlined, color: gold),
                    title: Text(
                      isCustodio
                          ? CollaborationConfig.myCollaborationLabel
                          : CollaborationConfig.collaborateLabel,
                      style: AppTheme.uiStyle(
                        fontWeight: FontWeight.w700,
                        color: primaryText,
                      ),
                    ),
                    subtitle: Text(
                      'Conoce cómo sostener el desarrollo y mantenimiento de Verbum.',
                      style: AppTheme.uiStyle(
                        fontSize: 12.5,
                        color: secondaryText,
                      ),
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const CollaborationScreen(),
                        ),
                      );
                    },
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
