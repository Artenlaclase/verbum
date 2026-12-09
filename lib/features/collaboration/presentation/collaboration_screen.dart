import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/app_providers.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/firestore_sync_service.dart';
import '../../../core/theme/app_theme.dart';
import '../models/collaboration_config.dart';

/// Pantalla sobria y contemplativa de colaboración comunitaria (Etapa 3A).
///
/// - Muestra únicamente las dos modalidades activas: Camino Abierto y Custodio de la Palabra.
/// - Sin lenguaje comercial, urgencia artificial ni cobros activos.
/// - Permisos leídos exclusivamente desde backend (`isCustodioProvider` / `userEntitlementProvider`).
class CollaborationScreen extends ConsumerStatefulWidget {
  const CollaborationScreen({super.key});

  @override
  ConsumerState<CollaborationScreen> createState() =>
      _CollaborationScreenState();
}

class _CollaborationScreenState extends ConsumerState<CollaborationScreen> {
  bool _submittingInterest = false;
  bool _interestRecorded = false;

  Future<void> _recordVoluntaryInterest() async {
    if (_submittingInterest) return;
    setState(() => _submittingInterest = true);
    try {
      final user = AuthService.instance.currentUser;
      final profile = ref.read(userProfileProvider).asData?.value;
      await FirestoreSyncService.instance.registerCustodioInterest(
        emailOverride: user?.email,
        nombreOverride: profile?.nombre ?? user?.displayName,
      );
      if (!mounted) return;
      setState(() => _interestRecorded = true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Gracias por tu disposición. Te avisaremos con serenidad cuando los aportes estén habilitados.',
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No fue posible registrar tu aviso en este momento. Puedes intentarlo más adelante.',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _submittingInterest = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isCustodio = ref.watch(isCustodioProvider);
    final stats = ref.watch(readingStatsProvider).asData?.value;
    final savedCount = (stats?['pasajesGuardados'] as int?) ?? 0;
    final notesCount = (stats?['anotaciones'] as int?) ?? 0;

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final surface = isDark ? AppTheme.darkSurface : AppTheme.lightSurface;
    final primaryText = isDark ? AppTheme.ivoryText : AppTheme.lightInk;
    final secondaryText = isDark ? AppTheme.mutedIvory : AppTheme.lightMutedInk;
    final gold = isDark ? AppTheme.primaryGold : AppTheme.lightGold;
    final sage = isDark ? AppTheme.sageAccent : AppTheme.lightSage;

    final pageTitle = isCustodio
        ? CollaborationConfig.myCollaborationLabel
        : CollaborationConfig.collaborateLabel;

    return Scaffold(
      appBar: AppBar(
        title: Text(pageTitle),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
              children: [
                // Encabezado contemplativo con mensaje institucional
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
                        'SOSTENIMIENTO COMUNITARIO',
                        style: AppTheme.uiStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.5,
                          color: gold,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '«${CollaborationConfig.institutionalMotto}»',
                        style: AppTheme.scriptureStyle(
                          fontSize: 20,
                          height: 1.55,
                          color: primaryText,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Verbum es una plataforma bíblica ecuménica sin publicidad. '
                        'Las Sagradas Escrituras, la Guía bíblica diaria, la búsqueda, '
                        'la lectura offline, la comunidad y el contenido compartido son '
                        'gratuitos de forma permanente.',
                        style: AppTheme.uiStyle(
                          fontSize: 13.5,
                          height: 1.55,
                          color: secondaryText,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: sage.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: sage.withValues(alpha: 0.4),
                              ),
                            ),
                            child: Text(
                              isCustodio
                                  ? 'Estado actual: ${CollaborationConfig.custodioLabel}'
                                  : 'Estado actual: ${CollaborationConfig.caminoAbiertoLabel}',
                              style: AppTheme.uiStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: sage,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),

                // Modalidad 1: Camino Abierto
                _ModeCard(
                  surface: surface,
                  borderColor: sage.withValues(alpha: isDark ? 0.35 : 0.4),
                  accentColor: sage,
                  primaryText: primaryText,
                  secondaryText: secondaryText,
                  eyebrow: 'ACCESO GRATUITO PERMANENTE',
                  title: CollaborationConfig.caminoAbiertoLabel,
                  subtitle:
                      'Todo lo esencial para leer, meditar y compartir las Escrituras sin barreras.',
                  bullets: [
                    'Biblia completa (66 libros RVR09), lectura por capítulo y modo corrido.',
                    'Guía bíblica para tu día (120 pasajes, 5 temas, al azar y tarjetas para compartir).',
                    'Búsqueda bíblica completa, lectura offline y acceso a la comunidad.',
                    'Relicario personal con hasta ${VerbumPlanLimits.maxFreePassages} pasajes guardados '
                        '(actual: $savedCount/${VerbumPlanLimits.maxFreePassages}) y '
                        '${VerbumPlanLimits.maxFreeAnnotations} anotaciones entre notas y subrayados '
                        '(actual: $notesCount/${VerbumPlanLimits.maxFreeAnnotations}).',
                  ],
                ),
                const SizedBox(height: 16),

                // Modalidad 2: Custodio de la Palabra
                _ModeCard(
                  surface: surface,
                  borderColor: gold.withValues(alpha: isDark ? 0.4 : 0.45),
                  accentColor: gold,
                  primaryText: primaryText,
                  secondaryText: secondaryText,
                  eyebrow: 'COLABORACIÓN OPCIONAL',
                  title: CollaborationConfig.custodioLabel,
                  subtitle:
                      'Colaboración económica voluntaria para sostener el desarrollo, '
                      'mantenimiento y administración de Verbum. Nunca representa un '
                      'privilegio espiritual.',
                  bullets: const [
                    'Relicario personal sin las cuotas de 5 pasajes y 10 anotaciones.',
                    'Sostiene directamente la infraestructura, el desarrollo continuo y el acceso libre para toda la comunidad.',
                    'Los permisos se gestionan exclusivamente desde el servidor, nunca desde preferencias editables.',
                  ],
                  footer: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 14),
                      Divider(
                        height: 1,
                        color: gold.withValues(alpha: 0.2),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'Aportes propuestos (pendientes de aprobación y activación definitiva)',
                        style: AppTheme.uiStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: gold,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: CollaborationConfig.proposedOptions.map((opt) {
                          return Container(
                            constraints: const BoxConstraints(minWidth: 210),
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: gold.withValues(alpha: isDark ? 0.08 : 0.09),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: gold.withValues(alpha: 0.3),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  opt.label,
                                  style: AppTheme.uiStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: secondaryText,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  opt.formattedAmount,
                                  style: AppTheme.uiStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    color: primaryText,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  opt.renewalSummary,
                                  style: AppTheme.uiStyle(
                                    fontSize: 11.5,
                                    height: 1.4,
                                    color: secondaryText,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'La integración con Flow.cl se encuentra en preparación técnica '
                        'y actualmente no existen cobros activos.',
                        style: AppTheme.uiStyle(
                          fontSize: 12,
                          height: 1.45,
                          color: secondaryText,
                        ),
                      ),
                      if (!isCustodio) ...[
                        const SizedBox(height: 14),
                        OutlinedButton.icon(
                          onPressed: (_submittingInterest || _interestRecorded)
                              ? null
                              : _recordVoluntaryInterest,
                          icon: _submittingInterest
                              ? const SizedBox(
                                  width: 15,
                                  height: 15,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : Icon(
                                  _interestRecorded
                                      ? Icons.check_rounded
                                      : Icons.mail_outline_rounded,
                                  size: 18,
                                ),
                          label: Text(
                            _interestRecorded
                                ? 'Aviso registrado'
                                : 'Recibir aviso cuando se habiliten los aportes',
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // Transparencia: periodicidad, renovación, cancelación y conservación de datos
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: surface,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: primaryText.withValues(alpha: 0.1),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Claridad sobre periodicidad, cancelación y tus datos',
                        style: AppTheme.uiStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: primaryText,
                        ),
                      ),
                      const SizedBox(height: 10),
                      _TransparencyItem(
                        color: secondaryText,
                        text:
                            'Periodicidad y renovación: podrás elegir libremente entre '
                            'modalidad mensual (\$2.990 CLP) o anual (\$29.900 CLP) una vez '
                            'aprobada y habilitada la pasarela Flow.cl.',
                      ),
                      const SizedBox(height: 8),
                      _TransparencyItem(
                        color: secondaryText,
                        text:
                            'Cancelación sin trabas: podrás finalizar tu aporte en cualquier '
                            'momento sin penalizaciones ni preguntas incómodas.',
                      ),
                      const SizedBox(height: 8),
                      _TransparencyItem(
                        color: secondaryText,
                        text:
                            'Conservación íntegra de tus datos: al finalizar un aporte, '
                            'todos tus pasajes guardados, notas y subrayados existentes '
                            'se conservan íntegramente. Nunca se eliminan ni se bloquea '
                            'su lectura, edición o exportación.',
                      ),
                    ],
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

class _ModeCard extends StatelessWidget {
  final Color surface;
  final Color borderColor;
  final Color accentColor;
  final Color primaryText;
  final Color secondaryText;
  final String eyebrow;
  final String title;
  final String subtitle;
  final List<String> bullets;
  final Widget? footer;

  const _ModeCard({
    required this.surface,
    required this.borderColor,
    required this.accentColor,
    required this.primaryText,
    required this.secondaryText,
    required this.eyebrow,
    required this.title,
    required this.subtitle,
    required this.bullets,
    this.footer,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: borderColor, width: 1.15),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            eyebrow,
            style: AppTheme.uiStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
              color: accentColor,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            title,
            style: AppTheme.scriptureStyle(
              fontSize: 21,
              fontWeight: FontWeight.w700,
              height: 1.25,
              color: primaryText,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            style: AppTheme.uiStyle(
              fontSize: 13.5,
              height: 1.5,
              color: secondaryText,
            ),
          ),
          const SizedBox(height: 14),
          ...bullets.map(
            (b) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Icon(Icons.circle, size: 6, color: accentColor),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      b,
                      style: AppTheme.uiStyle(
                        fontSize: 13,
                        height: 1.48,
                        color: primaryText,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          ?footer,
        ],
      ),
    );
  }
}

class _TransparencyItem extends StatelessWidget {
  final Color color;
  final String text;

  const _TransparencyItem({required this.color, required this.text});

  @override
  Widget build(BuildContext context) {
    return Text(
      '• $text',
      style: AppTheme.uiStyle(
        fontSize: 13,
        height: 1.5,
        color: color,
      ),
    );
  }
}
