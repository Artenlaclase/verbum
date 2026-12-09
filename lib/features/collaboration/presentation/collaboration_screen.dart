import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/app_providers.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/entitlement_service.dart';
import '../../../core/services/firestore_sync_service.dart';
import '../../../core/theme/app_theme.dart';
import '../models/collaboration_config.dart';

/// Pantalla sobria y contemplativa de «Colaborar con Verbum» / «Mi colaboración» (Etapas 3A y 4).
///
/// - Muestra únicamente las dos modalidades activas: Camino Abierto y Custodio de la Palabra.
/// - Estado, período de gracia (5 días), historial de aportes y cancelación accesible.
/// - Permisos leídos exclusivamente desde backend (`userEntitlementProvider` / `isCustodioProvider`).
/// - Sin lenguaje comercial, sin cobros reales activos, sin almacenamiento de tarjetas ni secretos.
class CollaborationScreen extends ConsumerStatefulWidget {
  final Future<void> Function()? onCancelCollaboration;

  const CollaborationScreen({super.key, this.onCancelCollaboration});

  @override
  ConsumerState<CollaborationScreen> createState() =>
      _CollaborationScreenState();
}

class _CollaborationScreenState extends ConsumerState<CollaborationScreen> {
  bool _submittingInterest = false;
  bool _interestRecorded = false;
  bool _cancelling = false;
  bool _cancelRequestedLocally = false;

  String _formatDate(DateTime? date) {
    if (date == null) return 'Sin fecha definida';
    final d = date.day.toString().padLeft(2, '0');
    final m = date.month.toString().padLeft(2, '0');
    return '$d/$m/${date.year}';
  }

  String _formatClp(int amount) {
    final raw = amount.toString();
    final buf = StringBuffer();
    for (var i = 0; i < raw.length; i++) {
      final posFromEnd = raw.length - i;
      buf.write(raw[i]);
      if (posFromEnd > 1 && posFromEnd % 3 == 1) {
        buf.write('.');
      }
    }
    return '\$$buf CLP';
  }

  String _planLabel(String? planId) {
    switch (planId) {
      case 'custodio_annual_clp':
        return 'Aporte anual';
      case 'custodio_monthly_clp':
        return 'Aporte mensual';
      default:
        return CollaborationConfig.custodioLabel;
    }
  }

  String _txStatusLabel(String status) {
    switch (status.toLowerCase()) {
      case 'paid':
        return 'Confirmado';
      case 'pending':
        return 'Pendiente';
      case 'rejected':
        return 'No procesado';
      case 'annulled':
        return 'Anulado';
      default:
        return status;
    }
  }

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

  Future<void> _confirmAndCancelCollaboration(UserEntitlement entitlement) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancelar colaboración'),
        content: Text(
          'Puedes finalizar tu colaboración en cualquier momento sin penalizaciones.\n\n'
          '${entitlement.validUntil != null ? 'Conservarás el acceso vigente hasta el ${_formatDate(entitlement.validUntil)}. ' : ''}'
          'Al finalizar, todos tus pasajes guardados, notas y subrayados se conservarán '
          'íntegramente: nunca se eliminarán ni se bloqueará su lectura, edición o exportación.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Mantener'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirmar cancelación'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _cancelling = true);
    try {
      if (widget.onCancelCollaboration != null) {
        await widget.onCancelCollaboration!();
      }
      if (!mounted) return;
      setState(() => _cancelRequestedLocally = true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Cancelación registrada. Tus datos personales permanecerán siempre íntegros.',
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No se pudo procesar la cancelación en este momento. Intenta nuevamente más tarde.',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _cancelling = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final entitlement = ref.watch(userEntitlementProvider).asData?.value ??
        UserEntitlement.caminoAbierto();
    final isCustodio = ref.watch(isCustodioProvider);
    final transactions =
        ref.watch(userTransactionsProvider).asData?.value ?? const [];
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

    final isGrace = entitlement.status == EntitlementStatus.gracePeriod && isCustodio;
    final isExpired = entitlement.status == EntitlementStatus.expired && !isCustodio;
    final isCancelScheduled = entitlement.cancelAtPeriodEnd || _cancelRequestedLocally;

    final pageTitle = (isCustodio || isExpired || transactions.isNotEmpty)
        ? CollaborationConfig.myCollaborationLabel
        : CollaborationConfig.collaborateLabel;

    final statusBadgeText = isGrace
        ? 'Período de gracia (5 días) · hasta ${_formatDate(entitlement.graceUntil ?? entitlement.validUntil)}'
        : isCustodio
            ? (isCancelScheduled
                ? '${CollaborationConfig.custodioLabel} · Cancelación programada (${_formatDate(entitlement.validUntil)})'
                : 'Estado actual: ${CollaborationConfig.custodioLabel}')
            : isExpired
                ? 'Colaboración finalizada · Camino Abierto'
                : 'Estado actual: ${CollaborationConfig.caminoAbiertoLabel}';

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
                // Encabezado contemplativo con estado real de «Mi colaboración»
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
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: (isGrace ? gold : sage).withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: (isGrace ? gold : sage).withValues(alpha: 0.4),
                          ),
                        ),
                        child: Text(
                          statusBadgeText,
                          style: AppTheme.uiStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: isGrace ? gold : sage,
                          ),
                        ),
                      ),
                      if (isCustodio && entitlement.validUntil != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          isCancelScheduled
                              ? 'Tu colaboración permanecerá activa hasta el ${_formatDate(entitlement.validUntil)} y no se renovará.'
                              : isGrace
                                  ? 'No pudimos confirmar la última renovación. Dispones de un período de gracia de 5 días hasta el ${_formatDate(entitlement.graceUntil ?? entitlement.validUntil)}.'
                                  : 'Próxima renovación estimada: ${_formatDate(entitlement.validUntil)} (${_planLabel(entitlement.planId)}).',
                          style: AppTheme.uiStyle(
                            fontSize: 12.5,
                            height: 1.45,
                            color: secondaryText,
                          ),
                        ),
                      ],
                      if (isExpired) ...[
                        const SizedBox(height: 10),
                        Text(
                          'Tu colaboración ha finalizado. Todos tus pasajes guardados, notas y subrayados '
                          'permanecen íntegros y puedes seguir leyéndolos, editándolos y exportándolos con total libertad.',
                          style: AppTheme.uiStyle(
                            fontSize: 12.5,
                            height: 1.45,
                            color: secondaryText,
                          ),
                        ),
                      ],
                      if (isCustodio && !isCancelScheduled) ...[
                        const SizedBox(height: 14),
                        OutlinedButton.icon(
                          onPressed: _cancelling
                              ? null
                              : () => _confirmAndCancelCollaboration(entitlement),
                          icon: _cancelling
                              ? const SizedBox(
                                  width: 15,
                                  height: 15,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.cancel_outlined, size: 18),
                          label: const Text('Cancelar colaboración'),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 18),

                // Historial de aportes (solo lectura desde backend; sin datos de tarjetas)
                if (transactions.isNotEmpty) ...[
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
                          'Historial de aportes',
                          style: AppTheme.uiStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: primaryText,
                          ),
                        ),
                        const SizedBox(height: 12),
                        ...transactions.map(
                          (tx) => Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '${_planLabel(tx.planId)} · ${_formatClp(tx.amountClp)}',
                                        style: AppTheme.uiStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: primaryText,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '${_formatDate(tx.createdAt)} · ${_txStatusLabel(tx.status)}',
                                        style: AppTheme.uiStyle(
                                          fontSize: 11.5,
                                          color: secondaryText,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],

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
                    'Los permisos se activan exclusivamente desde el servidor tras confirmación verificada del pago.',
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
                        'Aportes provisionales (pendientes de activación definitiva)',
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
                        'La integración con Flow.cl está configurada para entorno Sandbox '
                        'y actualmente no existen cobros reales activos.',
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
                            'modalidad mensual (\$2.990 CLP) o anual (\$29.900 CLP) con '
                            'período de gracia de 5 días ante fallos temporales de renovación.',
                      ),
                      const SizedBox(height: 8),
                      _TransparencyItem(
                        color: secondaryText,
                        text:
                            'Cancelación sin trabas: podrás finalizar tu aporte en cualquier '
                            'momento desde «Mi colaboración», sin penalizaciones.',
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
