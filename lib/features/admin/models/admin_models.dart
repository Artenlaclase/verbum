import '../../collaboration/models/collaboration_config.dart';

/// Roles administrativos autorizados exclusivamente por Custom Claims del backend.
enum AdminRole {
  none,
  moderator,
  admin;

  bool get canAccessPanel => this == AdminRole.admin || this == AdminRole.moderator;
  bool get isAdmin => this == AdminRole.admin;

  String get label => switch (this) {
        AdminRole.admin => 'Administrador',
        AdminRole.moderator => 'Moderador',
        AdminRole.none => 'Sin acceso',
      };

  /// Resuelve el rol exclusivamente desde claims de Firebase Auth (fail-closed).
  static AdminRole fromClaims(Map<String, dynamic>? claims) {
    if (claims == null || claims['revoked'] == true) return AdminRole.none;
    final raw = (claims['role'] as String? ?? '').trim().toLowerCase();
    return switch (raw) {
      'admin' => AdminRole.admin,
      'moderator' => AdminRole.moderator,
      _ => AdminRole.none,
    };
  }
}

class AdminDashboardStats {
  final int totalMembers;
  final int caminoAbiertoCount;
  final int activeCustodiosCount;
  final int gracePeriodCount;
  final int expiredCount;
  final int upcomingExpirationsCount;
  final int oneTimeContributionsCount;
  final int recurringContributionsCount;
  final int customAmountContributionsCount;
  final int totalVerifiedClp;
  final int openReportsCount;
  final int totalPassagesAggregate;
  final int totalAnnotationsAggregate;
  final int archivedItemsAggregate;
  final int authorizedSubscribersCount;
  final int unsubscribedCount;
  final String paymentProviderMode; // 'flow_simulated' | 'flow_sandbox'
  final bool isSimulatedProvider;

  const AdminDashboardStats({
    this.totalMembers = 0,
    this.caminoAbiertoCount = 0,
    this.activeCustodiosCount = 0,
    this.gracePeriodCount = 0,
    this.expiredCount = 0,
    this.upcomingExpirationsCount = 0,
    this.oneTimeContributionsCount = 0,
    this.recurringContributionsCount = 0,
    this.customAmountContributionsCount = 0,
    this.totalVerifiedClp = 0,
    this.openReportsCount = 0,
    this.totalPassagesAggregate = 0,
    this.totalAnnotationsAggregate = 0,
    this.archivedItemsAggregate = 0,
    this.authorizedSubscribersCount = 0,
    this.unsubscribedCount = 0,
    this.paymentProviderMode = 'flow_simulated',
    this.isSimulatedProvider = true,
  });

  String get providerLabel => isSimulatedProvider
      ? 'Proveedor simulado (entorno de pruebas)'
      : 'Flow.cl Sandbox';
}

/// Resumen no privado de usuario para administración de colaboración.
/// Jamás incluye notas personales, subrayados ni pasajes privados.
class AdminUserSummary {
  final String uid;
  final String displayName;
  final String tier; // camino_abierto | custodio
  final String status; // active | grace_period | expired | revoked
  final String? planId;
  final DateTime? validUntil;
  final bool cancelAtPeriodEnd;

  const AdminUserSummary({
    required this.uid,
    required this.displayName,
    required this.tier,
    required this.status,
    this.planId,
    this.validUntil,
    this.cancelAtPeriodEnd = false,
  });
}

class AdminTransactionSummary {
  final String id;
  final String uid;
  final String planId;
  final String frequency; // 'one_time' | 'monthly_recurring'
  final int amountClp;
  final bool isCustomAmount;
  final String status; // paid | pending | rejected | annulled | renewal | cancelled | expired
  final String provider;
  final bool isSimulated;
  final DateTime createdAt;

  const AdminTransactionSummary({
    required this.id,
    required this.uid,
    required this.planId,
    this.frequency = 'one_time',
    required this.amountClp,
    this.isCustomAmount = false,
    required this.status,
    required this.provider,
    required this.isSimulated,
    required this.createdAt,
  });
}

class AdminModerationReport {
  final String id;
  final String topicId;
  final String reporterUid;
  final String reason;
  final String status; // open | resolved | dismissed
  final DateTime createdAt;

  const AdminModerationReport({
    required this.id,
    required this.topicId,
    required this.reporterUid,
    required this.reason,
    required this.status,
    required this.createdAt,
  });

  AdminModerationReport copyWith({String? status}) {
    return AdminModerationReport(
      id: id,
      topicId: topicId,
      reporterUid: reporterUid,
      reason: reason,
      status: status ?? this.status,
      createdAt: createdAt,
    );
  }
}

class AdminSystemIncident {
  final String id;
  final String severity; // info | warning | error
  final String subsystem;
  final String summary;
  final DateTime createdAt;

  const AdminSystemIncident({
    required this.id,
    required this.severity,
    required this.subsystem,
    required this.summary,
    required this.createdAt,
  });
}

class AdminAuditLogEntry {
  final String id;
  final String actorUid;
  final String actorRole;
  final String action;
  final String targetType;
  final String targetId;
  final String reason;
  final String authorizationRef;
  final DateTime createdAt;

  const AdminAuditLogEntry({
    required this.id,
    required this.actorUid,
    required this.actorRole,
    required this.action,
    required this.targetType,
    required this.targetId,
    required this.reason,
    required this.authorizationRef,
    required this.createdAt,
  });
}

class AdminCampaignSummary {
  final String id;
  final String subject;
  final String bodyText;
  final String status; // draft | sent_simulated
  final int deliveredCount;
  final int skippedUnsubscribedCount;
  final DateTime createdAt;

  const AdminCampaignSummary({
    required this.id,
    required this.subject,
    required this.bodyText,
    required this.status,
    this.deliveredCount = 0,
    this.skippedUnsubscribedCount = 0,
    required this.createdAt,
  });
}

class AdminPanelData {
  final AdminDashboardStats stats;
  final List<AdminUserSummary> users;
  final List<AdminTransactionSummary> transactions;
  final List<AdminModerationReport> reports;
  final List<AdminSystemIncident> incidents;
  final List<AdminAuditLogEntry> auditLogs;
  final List<AdminCampaignSummary> campaigns;

  const AdminPanelData({
    required this.stats,
    this.users = const [],
    this.transactions = const [],
    this.reports = const [],
    this.incidents = const [],
    this.auditLogs = const [],
    this.campaigns = const [],
  });

  bool get livePaymentsEnabled => CollaborationConfig.kFlowPaymentsEnabled;
  bool get comunidadVerbumEnabled => CollaborationConfig.kComunidadVerbumEnabled;
}
