import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/app_providers.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/entitlement_service.dart';
import '../../../core/services/firestore_sync_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../profile/presentation/organize_relicario_screen.dart';
import '../models/collaboration_config.dart';

/// Pantalla sobria «Colaborar con Verbum» / «Mi colaboración» (Etapa 5.1 — Modelo «Un Café»).
///
/// - Solo 2 modalidades visibles y activas: Camino Abierto (5/10) y Custodio de la Palabra (50/100).
/// - Aporte mínimo $2.990 CLP: 1, 2, 3 cafés o importe personalizado (todos reciben idénticos beneficios).
/// - Aporte único (30 días, sin renovación) seleccionado por defecto; mensual solo con consentimiento explícito.
/// - Modalidad anual oculta; Comunidad Verbum desactivada; sin cobros reales activos.
/// - Avisos informativos 5 días y 1 día antes de vencer, sin presión comercial.
/// - Acceso directo a «Organizar mi Relicario» desde el primer día.
class CollaborationScreen extends ConsumerStatefulWidget {
  final Future<void> Function()? onCancelCollaboration;
  final DateTime? nowOverride;

  const CollaborationScreen({
    super.key,
    this.onCancelCollaboration,
    this.nowOverride,
  });

  @override
  ConsumerState<CollaborationScreen> createState() =>
      _CollaborationScreenState();
}

class _CollaborationScreenState extends ConsumerState<CollaborationScreen> {
  ContributionFrequency _frequency = ContributionFrequency.oneTime;
  int _selectedAmountClp = CollaborationConfig.minContributionClp;
  bool _isCustomMode = false;
  bool _recurringConsent = false;
  final TextEditingController _customAmountController = TextEditingController();

  bool _submittingInterest = false;
  bool _interestRecorded = false;
  bool _cancelling = false;
  bool _cancelRequestedLocally = false;

  @override
  void dispose() {
    _customAmountController.dispose();
    super.dispose();
  }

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
      if (posFromEnd > 1 && posFromEnd % 3 == 1) buf.write('.');
    }
    return '\$$buf CLP';
  }

  String _planLabel(String? planId) {
    switch (planId) {
      case 'custodio_monthly_clp':
        return 'Aporte mensual';
      case 'custodio_one_time_clp':
        return 'Aporte único (30 días)';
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
      if (mounted) setState(() => _submittingInterest = false);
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
          'Al finalizar, los registros excedentes se archivan sin eliminarse jamás: '
          'siempre podrás consultarlos, editarlos, exportarlos o recuperarlos dentro de tu cuota vigente.',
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
      if (mounted) setState(() => _cancelling = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = widget.nowOverride ?? DateTime.now();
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

    final isGrace =
        entitlement.status == EntitlementStatus.gracePeriod && isCustodio;
    final isExpired =
        entitlement.status == EntitlementStatus.expired && !isCustodio;
    final isCancelScheduled =
        entitlement.cancelAtPeriodEnd || _cancelRequestedLocally;
    final expiryNotice = entitlement.expiryNoticeAt(now);

    final pageTitle = (isCustodio || isExpired || transactions.isNotEmpty)
        ? CollaborationConfig.myCollaborationLabel
        : CollaborationConfig.collaborateLabel;

    final statusBadgeText = isGrace
        ? 'Período de gracia (5 días) · hasta ${_formatDate(entitlement.graceUntil ?? entitlement.validUntil)}'
        : isCustodio
            ? (isCancelScheduled
                ? '${CollaborationConfig.custodioLabel} · Sin renovación (${_formatDate(entitlement.validUntil)})'
                : 'Estado actual: ${CollaborationConfig.custodioLabel}')
            : isExpired
                ? 'Colaboración finalizada · Camino Abierto'
                : 'Estado actual: ${CollaborationConfig.caminoAbiertoLabel}';

    final customError = _isCustomMode &&
            !CollaborationConfig.isValidContributionAmount(_selectedAmountClp)
        ? 'El aporte mínimo es \$2.990 CLP.'
        : null;

    return Scaffold(
      appBar: AppBar(title: Text(pageTitle)),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
              children: [
                // Encabezado contemplativo + estado real + avisos 5d/1d sin presión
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

                      // Avisos informativos 5 días antes y 1 día antes (sin presión comercial)
                      if (expiryNotice == ExpiryNoticeLevel.fiveDaysBefore ||
                          expiryNotice == ExpiryNoticeLevel.oneDayBefore) ...[
                        const SizedBox(height: 12),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: gold.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: gold.withValues(alpha: 0.35)),
                          ),
                          child: Text(
                            expiryNotice == ExpiryNoticeLevel.oneDayBefore
                                ? 'Aviso informativo: tu período de Custodio finaliza en 1 día (${_formatDate(entitlement.validUntil)}). '
                                    'Tus registros excedentes se archivarán sin eliminarse; puedes organizar tu Relicario cuando desees.'
                                : 'Aviso informativo: faltan 5 días o menos para finalizar tu período de Custodio (${_formatDate(entitlement.validUntil)}). '
                                    'Todos tus datos se conservarán íntegros.',
                            style: AppTheme.uiStyle(
                              fontSize: 12.5,
                              height: 1.45,
                              color: primaryText,
                            ),
                          ),
                        ),
                      ],

                      if (isExpired) ...[
                        const SizedBox(height: 10),
                        Text(
                          'Tu colaboración ha finalizado. Los registros excedentes se conservan '
                          'archivados sin eliminarse y puedes consultarlos, editarlos, exportarlos '
                          'o recuperarlos dentro de tu cuota vigente.',
                          style: AppTheme.uiStyle(
                            fontSize: 12.5,
                            height: 1.45,
                            color: secondaryText,
                          ),
                        ),
                      ],

                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const OrganizeRelicarioScreen(),
                                ),
                              );
                            },
                            icon: const Icon(Icons.inventory_2_outlined, size: 18),
                            label: const Text('Organizar mi Relicario'),
                          ),
                          if (isCustodio &&
                              entitlement.autoRenew &&
                              !isCancelScheduled)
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
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),

                // Historial de aportes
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
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],

                // Modalidad 1: Camino Abierto (5 pasajes / 10 anotaciones)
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
                    'Biblia completa (66 libros RVR09), Guía bíblica diaria, búsqueda, lectura offline, comunidad y contenido compartido.',
                    'Relicario personal con ${VerbumPlanLimits.maxFreePassages} pasajes guardados '
                        '(actual: $savedCount/${VerbumPlanLimits.maxFreePassages}) y '
                        '${VerbumPlanLimits.maxFreeAnnotations} anotaciones combinadas entre notas y subrayados '
                        '(actual: $notesCount/${VerbumPlanLimits.maxFreeAnnotations}).',
                  ],
                ),
                const SizedBox(height: 16),

                // Modalidad 2: Custodio de la Palabra — Un Café (50 pasajes / 100 anotaciones)
                _ModeCard(
                  surface: surface,
                  borderColor: gold.withValues(alpha: isDark ? 0.4 : 0.45),
                  accentColor: gold,
                  primaryText: primaryText,
                  secondaryText: secondaryText,
                  eyebrow: 'COLABORACIÓN OPCIONAL · UN CAFÉ',
                  title: CollaborationConfig.custodioLabel,
                  subtitle:
                      'Sostén el desarrollo y mantenimiento de Verbum con un aporte desde '
                      'un café (\$2.990 CLP). Todos los Custodios reciben idénticos beneficios.',
                  bullets: const [
                    'Relicario ampliado: hasta ${VerbumPlanLimits.maxCustodioPassages} pasajes guardados y '
                        '${VerbumPlanLimits.maxCustodioAnnotations} anotaciones combinadas (notas y subrayados).',
                    'Aporte único de 30 días sin renovación automática (opción por defecto), o aporte mensual solo con tu consentimiento explícito.',
                    'Permisos activados exclusivamente desde backend tras confirmación verificada.',
                  ],
                  footer: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 14),
                      Divider(height: 1, color: gold.withValues(alpha: 0.2)),
                      const SizedBox(height: 14),
                      Text(
                        'Elige tu aporte (mínimo \$2.990 CLP · beneficios idénticos)',
                        style: AppTheme.uiStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: gold,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ...CollaborationConfig.coffeePresets.map((preset) {
                            final selected =
                                !_isCustomMode && _selectedAmountClp == preset.amountClp;
                            return ChoiceChip(
                              label: Text('${preset.label} (${preset.formattedAmount})'),
                              selected: selected,
                              showCheckmark: false,
                              onSelected: (_) {
                                setState(() {
                                  _isCustomMode = false;
                                  _selectedAmountClp = preset.amountClp;
                                });
                              },
                            );
                          }),
                          ChoiceChip(
                            label: const Text('Importe personalizado'),
                            selected: _isCustomMode,
                            showCheckmark: false,
                            onSelected: (_) {
                              setState(() {
                                _isCustomMode = true;
                                if (_customAmountController.text.isEmpty) {
                                  _customAmountController.text = '$_selectedAmountClp';
                                }
                              });
                            },
                          ),
                        ],
                      ),
                      if (_isCustomMode) ...[
                        const SizedBox(height: 10),
                        TextField(
                          controller: _customAmountController,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: 'Importe en CLP (mínimo \$2.990)',
                            errorText: customError,
                            isDense: true,
                          ),
                          onChanged: (v) {
                            final parsed = int.tryParse(v.replaceAll('.', '').trim()) ?? 0;
                            setState(() => _selectedAmountClp = parsed);
                          },
                        ),
                      ],
                      const SizedBox(height: 14),

                      // Frecuencia: Aporte único por defecto; Mensual con consentimiento explícito
                      Text(
                        'Modalidad del aporte',
                        style: AppTheme.uiStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: primaryText,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: ContributionFrequency.values.map((f) {
                          return ChoiceChip(
                            label: Text(f.label),
                            selected: _frequency == f,
                            showCheckmark: false,
                            onSelected: (_) {
                              setState(() {
                                _frequency = f;
                                if (f == ContributionFrequency.oneTime) {
                                  _recurringConsent = false;
                                }
                              });
                            },
                          );
                        }).toList(),
                      ),
                      if (_frequency == ContributionFrequency.monthlyRecurring) ...[
                        const SizedBox(height: 8),
                        CheckboxListTile(
                          value: _recurringConsent,
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: Text(
                            'Confirmo mi consentimiento explícito para la renovación mensual de ${_formatClp(_selectedAmountClp)} (cancelable en cualquier momento).',
                            style: AppTheme.uiStyle(
                              fontSize: 12,
                              color: primaryText,
                            ),
                          ),
                          onChanged: (v) =>
                              setState(() => _recurringConsent = v ?? false),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Text(
                        'Integración Flow.cl configurada en entorno de pruebas; actualmente no existen cobros reales activos.',
                        style: AppTheme.uiStyle(
                          fontSize: 12,
                          height: 1.45,
                          color: secondaryText,
                        ),
                      ),
                      if (!isCustodio) ...[
                        const SizedBox(height: 12),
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

                // Conservación de datos y archivado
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
                        'Conservación íntegra de tus datos al finalizar',
                        style: AppTheme.uiStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: primaryText,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '• Al finalizar tu período, los registros excedentes se archivan '
                        'automáticamente sin eliminarse, conservando activos por defecto '
                        'los más recientes.\n'
                        '• Siempre podrás consultar, editar, exportar o recuperar tus '
                        'registros archivados dentro de tu cuota vigente desde «Organizar mi Relicario».',
                        style: AppTheme.uiStyle(
                          fontSize: 13,
                          height: 1.5,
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
