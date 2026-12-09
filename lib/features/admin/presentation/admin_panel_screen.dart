import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../collaboration/models/collaboration_config.dart';
import '../../daily_word/data/daily_word_service.dart';
import '../../daily_word/models/daily_word.dart';
import '../data/admin_providers.dart';
import '../models/admin_models.dart';

enum _AdminSection {
  dashboard('Dashboard', Icons.dashboard_outlined),
  users('Usuarios', Icons.people_outline_rounded),
  transactions('Transacciones', Icons.receipt_long_outlined),
  moderation('Moderación', Icons.gavel_outlined),
  editorial('Editorial (120)', Icons.auto_stories_outlined),
  communications('Comunicaciones', Icons.mark_email_read_outlined),
  system('Sistema', Icons.monitor_heart_outlined),
  audit('Auditoría', Icons.fact_check_outlined);

  final String label;
  final IconData icon;
  const _AdminSection(this.label, this.icon);
}

/// Panel de Administración privado, responsive y coherente con modos claro y oscuro (Etapa 5).
///
/// - Acceso restringido estrictamente a roles `admin` y `moderator` validados por backend.
/// - No expone notas, subrayados ni pasajes privados de los usuarios.
/// - Sin campañas comerciales ni herramientas de presión para aportes.
class AdminPanelScreen extends ConsumerStatefulWidget {
  final Future<void> Function(String reportId, String resolution)? onModerateReport;

  const AdminPanelScreen({super.key, this.onModerateReport});

  @override
  ConsumerState<AdminPanelScreen> createState() => _AdminPanelScreenState();
}

class _AdminPanelScreenState extends ConsumerState<AdminPanelScreen> {
  _AdminSection _section = _AdminSection.dashboard;
  String _txFilter = 'Todos';
  DailyWordTheme? _editorialThemeFilter;
  String _editorialQuery = '';
  final Map<String, String> _localReportStatusOverrides = {};
  final TextEditingController _bulletinSubjectController =
      TextEditingController();
  final TextEditingController _bulletinBodyController = TextEditingController();
  final List<AdminCampaignSummary> _localDrafts = [];
  bool _showBulletinPreview = false;

  @override
  void dispose() {
    _bulletinSubjectController.dispose();
    _bulletinBodyController.dispose();
    super.dispose();
  }

  String _formatDate(DateTime? d) {
    if (d == null) return '—';
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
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

  @override
  Widget build(BuildContext context) {
    final roleAsync = ref.watch(adminRoleProvider);
    final dataAsync = ref.watch(adminPanelDataProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final gold = isDark ? AppTheme.primaryGold : AppTheme.lightGold;
    final sage = isDark ? AppTheme.sageAccent : AppTheme.lightSage;
    final surface = isDark ? AppTheme.darkSurface : AppTheme.lightSurface;
    final primaryText = isDark ? AppTheme.ivoryText : AppTheme.lightInk;
    final secondaryText = isDark ? AppTheme.mutedIvory : AppTheme.lightMutedInk;

    final role = roleAsync.asData?.value ?? AdminRole.none;

    // Gate estricto fail-closed: usuarios sin rol autorizado nunca ven datos del panel
    if (roleAsync.isLoading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    if (!role.canAccessPanel) {
      return Scaffold(
        appBar: AppBar(title: const Text('Administración')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Container(
              constraints: const BoxConstraints(maxWidth: 460),
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: gold.withValues(alpha: 0.35)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.lock_outline_rounded, size: 42, color: gold),
                  const SizedBox(height: 14),
                  Text(
                    'Acceso restringido',
                    style: AppTheme.scriptureStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w700,
                      color: primaryText,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Este panel es privado y requiere rol de administrador o moderador '
                    'autorizado exclusivamente desde el servidor.',
                    textAlign: TextAlign.center,
                    style: AppTheme.uiStyle(
                      fontSize: 13.5,
                      height: 1.5,
                      color: secondaryText,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final data = dataAsync.asData?.value ??
        const AdminPanelData(stats: AdminDashboardStats());

    return Scaffold(
      appBar: AppBar(
        title: Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Text('Panel de Administración'),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: gold.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                role.label.toUpperCase(),
                style: AppTheme.uiStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: gold,
                ),
              ),
            ),
          ],
        ),
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 900;
          final content = _buildSectionContent(
            data: data,
            role: role,
            isDark: isDark,
            surface: surface,
            primaryText: primaryText,
            secondaryText: secondaryText,
            gold: gold,
            sage: sage,
          );

          if (isWide) {
            return Row(
              children: [
                NavigationRail(
                  selectedIndex: _section.index,
                  onDestinationSelected: (i) =>
                      setState(() => _section = _AdminSection.values[i]),
                  extended: constraints.maxWidth >= 1120,
                  labelType: constraints.maxWidth >= 1120
                      ? NavigationRailLabelType.none
                      : NavigationRailLabelType.all,
                  destinations: _AdminSection.values
                      .map(
                        (s) => NavigationRailDestination(
                          icon: Icon(s.icon),
                          label: Text(s.label),
                        ),
                      )
                      .toList(),
                ),
                const VerticalDivider(width: 1),
                Expanded(child: content),
              ],
            );
          }

          return Column(
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  children: _AdminSection.values.map((s) {
                    final selected = _section == s;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        avatar: Icon(
                          s.icon,
                          size: 16,
                          color: selected ? gold : sage,
                        ),
                        label: Text(s.label),
                        selected: selected,
                        showCheckmark: false,
                        onSelected: (_) => setState(() => _section = s),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const Divider(height: 1),
              Expanded(child: content),
            ],
          );
        },
      ),
    );
  }

  Widget _buildSectionContent({
    required AdminPanelData data,
    required AdminRole role,
    required bool isDark,
    required Color surface,
    required Color primaryText,
    required Color secondaryText,
    required Color gold,
    required Color sage,
  }) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: switch (_section) {
        _AdminSection.dashboard => _buildDashboard(
            data, surface, primaryText, secondaryText, gold, sage),
        _AdminSection.users =>
          _buildUsers(data, role, surface, primaryText, secondaryText, gold, sage),
        _AdminSection.transactions =>
          _buildTransactions(data, surface, primaryText, secondaryText, gold, sage),
        _AdminSection.moderation =>
          _buildModeration(data, surface, primaryText, secondaryText, gold, sage),
        _AdminSection.editorial =>
          _buildEditorial(surface, primaryText, secondaryText, gold, sage),
        _AdminSection.communications => _buildCommunications(
            data, surface, primaryText, secondaryText, gold, sage),
        _AdminSection.system =>
          _buildSystem(data, surface, primaryText, secondaryText, gold, sage),
        _AdminSection.audit =>
          _buildAudit(data, surface, primaryText, secondaryText, gold, sage),
      },
    );
  }

  // 1. DASHBOARD
  Widget _buildDashboard(
    AdminPanelData data,
    Color surface,
    Color primaryText,
    Color secondaryText,
    Color gold,
    Color sage,
  ) {
    final s = data.stats;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Resumen general',
          style: AppTheme.scriptureStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: primaryText,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '${CollaborationConfig.institutionalMotto} · ${s.providerLabel}',
          style: AppTheme.uiStyle(fontSize: 13, color: secondaryText),
        ),
        const SizedBox(height: 18),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _MetricCard(
              surface: surface,
              accent: gold,
              primaryText: primaryText,
              secondaryText: secondaryText,
              title: 'Miembros totales',
              value: '${s.totalMembers}',
            ),
            _MetricCard(
              surface: surface,
              accent: sage,
              primaryText: primaryText,
              secondaryText: secondaryText,
              title: 'Camino Abierto',
              value: '${s.caminoAbiertoCount}',
            ),
            _MetricCard(
              surface: surface,
              accent: gold,
              primaryText: primaryText,
              secondaryText: secondaryText,
              title: 'Custodios activos',
              value: '${s.activeCustodiosCount}',
            ),
            _MetricCard(
              surface: surface,
              accent: sage,
              primaryText: primaryText,
              secondaryText: secondaryText,
              title: 'Custodios vencidos',
              value: '${s.expiredCount}',
            ),
            _MetricCard(
              surface: surface,
              accent: gold,
              primaryText: primaryText,
              secondaryText: secondaryText,
              title: 'Próximos vencimientos (5d)',
              value: '${s.upcomingExpirationsCount}',
            ),
            _MetricCard(
              surface: surface,
              accent: gold,
              primaryText: primaryText,
              secondaryText: secondaryText,
              title: 'Aportes únicos / mensuales',
              value: '${s.oneTimeContributionsCount} / ${s.recurringContributionsCount}',
            ),
            _MetricCard(
              surface: surface,
              accent: gold,
              primaryText: primaryText,
              secondaryText: secondaryText,
              title: 'Importes personalizados',
              value: '${s.customAmountContributionsCount}',
            ),
            _MetricCard(
              surface: surface,
              accent: gold,
              primaryText: primaryText,
              secondaryText: secondaryText,
              title: 'Aportes verificados',
              value: _formatClp(s.totalVerifiedClp),
            ),
            _MetricCard(
              surface: surface,
              accent: sage,
              primaryText: primaryText,
              secondaryText: secondaryText,
              title: 'Almacenamiento agregado',
              value: '${s.totalPassagesAggregate} pas. · ${s.totalAnnotationsAggregate} anot.',
            ),
            _MetricCard(
              surface: surface,
              accent: sage,
              primaryText: primaryText,
              secondaryText: secondaryText,
              title: 'Reportes abiertos',
              value: '${s.openReportsCount}',
            ),
          ],
        ),
      ],
    );
  }

  // 2. USUARIOS Y ESTADOS DE COLABORACIÓN
  Widget _buildUsers(
    AdminPanelData data,
    AdminRole role,
    Color surface,
    Color primaryText,
    Color secondaryText,
    Color gold,
    Color sage,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Usuarios y colaboración',
          style: AppTheme.scriptureStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: primaryText,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: sage.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: sage.withValues(alpha: 0.35)),
          ),
          child: Text(
            'Privacidad garantizada: el panel no tiene acceso a notas personales, '
            'subrayados ni pasajes privados. Activar o revocar Custodio requiere '
            'autorización verificable desde backend (solo rol Administrador).',
            style: AppTheme.uiStyle(fontSize: 12.5, height: 1.45, color: primaryText),
          ),
        ),
        const SizedBox(height: 16),
        if (data.users.isEmpty)
          Text(
            'No hay registros de usuarios cargados en esta vista.',
            style: AppTheme.uiStyle(color: secondaryText),
          )
        else
          ...data.users.map(
            (u) => Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: primaryText.withValues(alpha: 0.1)),
              ),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 6,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        u.displayName,
                        style: AppTheme.uiStyle(
                          fontWeight: FontWeight.w700,
                          color: primaryText,
                        ),
                      ),
                      Text(
                        'UID: ${u.uid} · ${u.tier == 'custodio' ? 'Custodio de la Palabra' : 'Camino Abierto'}',
                        style: AppTheme.uiStyle(fontSize: 12, color: secondaryText),
                      ),
                    ],
                  ),
                  Text(
                    '${u.status.toUpperCase()}${u.validUntil != null ? ' · ${_formatDate(u.validUntil)}' : ''}',
                    style: AppTheme.uiStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: u.tier == 'custodio' ? gold : sage,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  // 3. HISTORIAL DE TRANSACCIONES, RENOVACIONES, VENCIMIENTOS Y CANCELACIONES
  Widget _buildTransactions(
    AdminPanelData data,
    Color surface,
    Color primaryText,
    Color secondaryText,
    Color gold,
    Color sage,
  ) {
    const filters = ['Todos', 'paid', 'renewal', 'cancelled', 'expired'];
    final filtered = _txFilter == 'Todos'
        ? data.transactions
        : data.transactions.where((t) => t.status == _txFilter).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Transacciones y ciclos de aporte',
          style: AppTheme.scriptureStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: primaryText,
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: filters.map((f) {
            return ChoiceChip(
              label: Text(f),
              selected: _txFilter == f,
              showCheckmark: false,
              onSelected: (_) => setState(() => _txFilter = f),
            );
          }).toList(),
        ),
        const SizedBox(height: 14),
        if (filtered.isEmpty)
          Text(
            'Sin movimientos registrados para el filtro seleccionado.',
            style: AppTheme.uiStyle(color: secondaryText),
          )
        else
          ...filtered.map(
            (tx) => Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: primaryText.withValues(alpha: 0.1)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${tx.id} · ${_formatClp(tx.amountClp)} · ${tx.status.toUpperCase()}',
                    style: AppTheme.uiStyle(
                      fontWeight: FontWeight.w700,
                      color: primaryText,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'UID: ${tx.uid} · ${tx.frequency == 'monthly_recurring' ? 'MENSUAL' : 'ÚNICO'}${tx.isCustomAmount ? ' · PERSONALIZADO' : ''} · ${tx.isSimulated ? 'SIMULADO' : 'FLOW SANDBOX'} · ${_formatDate(tx.createdAt)}',
                    style: AppTheme.uiStyle(fontSize: 12, color: secondaryText),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  // 4. MODERACIÓN DEL FORO Y GESTIÓN DE REPORTES
  Widget _buildModeration(
    AdminPanelData data,
    Color surface,
    Color primaryText,
    Color secondaryText,
    Color gold,
    Color sage,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Moderación del foro y reportes',
          style: AppTheme.scriptureStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: primaryText,
          ),
        ),
        const SizedBox(height: 14),
        if (data.reports.isEmpty)
          Text(
            'No hay reportes de moderación pendientes.',
            style: AppTheme.uiStyle(color: secondaryText),
          )
        else
          ...data.reports.map((r) {
            final effectiveStatus = _localReportStatusOverrides[r.id] ?? r.status;
            return Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: primaryText.withValues(alpha: 0.12)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Reporte ${r.id} · ${effectiveStatus.toUpperCase()}',
                    style: AppTheme.uiStyle(
                      fontWeight: FontWeight.w700,
                      color: effectiveStatus == 'open' ? gold : sage,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    r.reason,
                    style: AppTheme.uiStyle(fontSize: 13.5, color: primaryText),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Tema: ${r.topicId} · Fecha: ${_formatDate(r.createdAt)}',
                    style: AppTheme.uiStyle(fontSize: 12, color: secondaryText),
                  ),
                  if (effectiveStatus == 'open') ...[
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton(
                          onPressed: () async {
                            await widget.onModerateReport?.call(r.id, 'resolved');
                            if (mounted) {
                              setState(() => _localReportStatusOverrides[r.id] = 'resolved');
                            }
                          },
                          child: const Text('Resolver'),
                        ),
                        OutlinedButton(
                          onPressed: () async {
                            await widget.onModerateReport?.call(r.id, 'dismissed');
                            if (mounted) {
                              setState(() => _localReportStatusOverrides[r.id] = 'dismissed');
                            }
                          },
                          child: const Text('Descartar'),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            );
          }),
      ],
    );
  }

  // 5. ADMINISTRACIÓN EDITORIAL DE LOS 120 PASAJES DE LA GUÍA BÍBLICA
  Widget _buildEditorial(
    Color surface,
    Color primaryText,
    Color secondaryText,
    Color gold,
    Color sage,
  ) {
    final all = DailyWordService.catalog;
    final filtered = all.where((e) {
      if (_editorialThemeFilter != null && e.theme != _editorialThemeFilter) {
        return false;
      }
      if (_editorialQuery.isNotEmpty) {
        final q = _editorialQuery.toLowerCase();
        return e.reference.toLowerCase().contains(q) ||
            e.reflectionPrompt.toLowerCase().contains(q) ||
            e.id.toLowerCase().contains(q);
      }
      return true;
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Editorial — Guía bíblica (${all.length} pasajes RVR09)',
          style: AppTheme.scriptureStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: primaryText,
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          decoration: const InputDecoration(
            hintText: 'Filtrar por cita, tema o ID...',
            prefixIcon: Icon(Icons.search_rounded),
            isDense: true,
          ),
          onChanged: (v) => setState(() => _editorialQuery = v.trim()),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              label: Text('Todos (${all.length})'),
              selected: _editorialThemeFilter == null,
              showCheckmark: false,
              onSelected: (_) => setState(() => _editorialThemeFilter = null),
            ),
            ...DailyWordTheme.values.map((t) {
              final count = all.where((e) => e.theme == t).length;
              return ChoiceChip(
                label: Text('${t.label} ($count)'),
                selected: _editorialThemeFilter == t,
                showCheckmark: false,
                onSelected: (_) => setState(() => _editorialThemeFilter = t),
              );
            }),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          'Mostrando ${filtered.length} de ${all.length} pasajes verificados contra el corpus RVR09.',
          style: AppTheme.uiStyle(fontSize: 12.5, color: secondaryText),
        ),
        const SizedBox(height: 10),
        ...filtered.take(25).map(
          (entry) => Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: primaryText.withValues(alpha: 0.08)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${entry.reference} · ${entry.theme.label}',
                  style: AppTheme.uiStyle(
                    fontWeight: FontWeight.w700,
                    color: gold,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  entry.reflectionPrompt,
                  style: AppTheme.uiStyle(fontSize: 12.5, color: primaryText),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // 6. COMUNICACIONES DE LA COMUNIDAD (Etapa 6.2)
  Widget _buildCommunications(
    AdminPanelData data,
    Color surface,
    Color primaryText,
    Color secondaryText,
    Color gold,
    Color sage,
  ) {
    final allCampaigns = [..._localDrafts, ...data.campaigns];
    final subjectPreview = _bulletinSubjectController.text.trim().isEmpty
        ? 'Asunto del boletín de la comunidad'
        : _bulletinSubjectController.text.trim();
    final bodyPreview = _bulletinBodyController.text.trim().isEmpty
        ? 'Escribe aquí novedades sobrias y respetuosas de la comunidad Verbum.'
        : _bulletinBodyController.text.trim();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Comunicaciones de la comunidad',
          style: AppTheme.scriptureStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: primaryText,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Proveedor simulado de pruebas · Solo suscriptores con consentimiento expreso. '
          'Las notas, subrayados y creencias religiosas jamás se utilizan para segmentación.',
          style: AppTheme.uiStyle(fontSize: 13, color: secondaryText),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _MetricCard(
              surface: surface,
              accent: sage,
              primaryText: primaryText,
              secondaryText: secondaryText,
              title: 'Suscriptores autorizados',
              value: '${data.stats.authorizedSubscribersCount}',
            ),
            _MetricCard(
              surface: surface,
              accent: gold,
              primaryText: primaryText,
              secondaryText: secondaryText,
              title: 'Bajas registradas',
              value: '${data.stats.unsubscribedCount}',
            ),
            _MetricCard(
              surface: surface,
              accent: sage,
              primaryText: primaryText,
              secondaryText: secondaryText,
              title: 'Borradores e historial',
              value: '${allCampaigns.length}',
            ),
          ],
        ),
        const SizedBox(height: 18),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: gold.withValues(alpha: 0.25)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Editor de boletín voluntario',
                style: AppTheme.uiStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: primaryText,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const ValueKey('admin_bulletin_subject_field'),
                controller: _bulletinSubjectController,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Asunto del boletín',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const ValueKey('admin_bulletin_body_field'),
                controller: _bulletinBodyController,
                onChanged: (_) => setState(() {}),
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Contenido del mensaje',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  ElevatedButton.icon(
                    key: const ValueKey('admin_save_draft_button'),
                    onPressed: () {
                      final subject = _bulletinSubjectController.text.trim();
                      final body = _bulletinBodyController.text.trim();
                      if (subject.isEmpty || body.isEmpty) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Completa asunto y contenido para guardar el borrador.',
                            ),
                          ),
                        );
                        return;
                      }
                      setState(() {
                        _localDrafts.insert(
                          0,
                          AdminCampaignSummary(
                            id: 'draft_${DateTime.now().millisecondsSinceEpoch}',
                            subject: subject,
                            bodyText: body,
                            status: 'draft',
                            createdAt: DateTime.now(),
                          ),
                        );
                      });
                    },
                    icon: const Icon(Icons.save_outlined, size: 18),
                    label: const Text('Guardar borrador'),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('admin_preview_bulletin_button'),
                    onPressed: () {
                      setState(() {
                        _showBulletinPreview = !_showBulletinPreview;
                      });
                    },
                    icon: const Icon(Icons.visibility_outlined, size: 18),
                    label: Text(
                      _showBulletinPreview
                          ? 'Ocultar vista previa'
                          : 'Vista previa',
                    ),
                  ),
                ],
              ),
              if (_showBulletinPreview) ...[
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: sage.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: sage.withValues(alpha: 0.3)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'VISTA PREVIA (ENVÍO SIMULADO DE PRUEBAS)',
                        style: AppTheme.uiStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: sage,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        subjectPreview,
                        style: AppTheme.scriptureStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: primaryText,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        bodyPreview,
                        style: AppTheme.uiStyle(
                          fontSize: 13,
                          height: 1.5,
                          color: primaryText,
                        ),
                      ),
                      const Divider(height: 20),
                      Text(
                        'Verbum — La Palabra permanece. La comunidad la sostiene.\n'
                        'Para dejar de recibir este boletín sin iniciar sesión: '
                        'https://verbum-v1.vercel.app/?unsub=<token_firmado>',
                        style: AppTheme.uiStyle(
                          fontSize: 11.5,
                          color: secondaryText,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),
        Text(
          'Borradores e historial de envíos',
          style: AppTheme.uiStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: primaryText,
          ),
        ),
        const SizedBox(height: 10),
        if (allCampaigns.isEmpty)
          Text(
            'Aún no hay borradores ni boletines registrados.',
            style: AppTheme.uiStyle(fontSize: 13, color: secondaryText),
          )
        else
          ...allCampaigns.map(
            (c) => Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: gold.withValues(alpha: 0.2)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    c.subject,
                    style: AppTheme.uiStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: primaryText,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Estado: ${c.status == 'draft' ? 'Borrador' : 'Enviado (simulado)'} · '
                    'Entregados: ${c.deliveredCount} · Bajas omitidas: ${c.skippedUnsubscribedCount} · '
                    '${_formatDate(c.createdAt)}',
                    style: AppTheme.uiStyle(fontSize: 12, color: secondaryText),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  // 7. ESTADO TÉCNICO DEL SISTEMA E INCIDENCIAS
  Widget _buildSystem(
    AdminPanelData data,
    Color surface,
    Color primaryText,
    Color secondaryText,
    Color gold,
    Color sage,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Estado técnico del sistema e incidencias',
          style: AppTheme.scriptureStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: primaryText,
          ),
        ),
        const SizedBox(height: 14),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: gold.withValues(alpha: 0.3)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '• Proveedor de aportes: ${data.stats.providerLabel}',
                style: AppTheme.uiStyle(fontWeight: FontWeight.w600, color: primaryText),
              ),
              const SizedBox(height: 6),
              Text(
                '• Cobros reales en producción: ${data.livePaymentsEnabled ? 'ACTIVOS' : 'DESACTIVADOS'}',
                style: AppTheme.uiStyle(color: secondaryText),
              ),
              const SizedBox(height: 6),
              Text(
                '• Comunidad Verbum: ${data.comunidadVerbumEnabled ? 'ACTIVA' : 'DESACTIVADA (documentación futura)'}',
                style: AppTheme.uiStyle(color: secondaryText),
              ),
              const SizedBox(height: 6),
              Text(
                '• Corpus bíblico offline: 66 libros RVR09 · ${DailyWordService.catalog.length} pasajes en Guía bíblica',
                style: AppTheme.uiStyle(color: secondaryText),
              ),
              const SizedBox(height: 6),
              Text(
                '• Almacenamiento agregado (sin contenido privado): ${data.stats.totalPassagesAggregate} pasajes · '
                '${data.stats.totalAnnotationsAggregate} anotaciones · ${data.stats.archivedItemsAggregate} archivados',
                style: AppTheme.uiStyle(color: secondaryText),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'Incidencias registradas',
          style: AppTheme.uiStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: primaryText,
          ),
        ),
        const SizedBox(height: 8),
        if (data.incidents.isEmpty)
          Text(
            'Sin incidencias técnicas activas.',
            style: AppTheme.uiStyle(color: sage),
          )
        else
          ...data.incidents.map(
            (inc) => Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: primaryText.withValues(alpha: 0.1)),
              ),
              child: Text(
                '[${inc.severity.toUpperCase()}] ${inc.subsystem}: ${inc.summary}',
                style: AppTheme.uiStyle(fontSize: 12.5, color: primaryText),
              ),
            ),
          ),
      ],
    );
  }

  // 7. REGISTRO DE AUDITORÍA DE ACCIONES ADMINISTRATIVAS
  Widget _buildAudit(
    AdminPanelData data,
    Color surface,
    Color primaryText,
    Color secondaryText,
    Color gold,
    Color sage,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Registro de auditoría administrativa',
          style: AppTheme.scriptureStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: primaryText,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Registro de solo lectura escrito exclusivamente desde el backend (Admin SDK).',
          style: AppTheme.uiStyle(fontSize: 12.5, color: secondaryText),
        ),
        const SizedBox(height: 14),
        if (data.auditLogs.isEmpty)
          Text(
            'Sin acciones administrativas registradas.',
            style: AppTheme.uiStyle(color: secondaryText),
          )
        else
          ...data.auditLogs.map(
            (entry) => Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: primaryText.withValues(alpha: 0.1)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${entry.action} · ${entry.targetType} (${entry.targetId})',
                    style: AppTheme.uiStyle(
                      fontWeight: FontWeight.w700,
                      color: gold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Actor: ${entry.actorUid} (${entry.actorRole}) · Ref: ${entry.authorizationRef}',
                    style: AppTheme.uiStyle(fontSize: 12, color: primaryText),
                  ),
                  if (entry.reason.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      'Motivo: ${entry.reason}',
                      style: AppTheme.uiStyle(fontSize: 12, color: secondaryText),
                    ),
                  ],
                  const SizedBox(height: 3),
                  Text(
                    _formatDate(entry.createdAt),
                    style: AppTheme.uiStyle(fontSize: 11, color: secondaryText),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _MetricCard extends StatelessWidget {
  final Color surface;
  final Color accent;
  final Color primaryText;
  final Color secondaryText;
  final String title;
  final String value;

  const _MetricCard({
    required this.surface,
    required this.accent,
    required this.primaryText,
    required this.secondaryText,
    required this.title,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 180),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: accent.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: AppTheme.uiStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: secondaryText,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: AppTheme.uiStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: primaryText,
            ),
          ),
        ],
      ),
    );
  }
}
