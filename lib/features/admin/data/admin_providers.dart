import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/auth_providers.dart';
import '../models/admin_models.dart';

/// Rol administrativo leído exclusivamente desde Custom Claims de Firebase Auth (fail-closed).
/// Nunca consulta preferencias locales ni campos editables por el usuario.
final adminRoleProvider = FutureProvider<AdminRole>((ref) async {
  final user = ref.watch(authStateProvider).asData?.value;
  if (user == null) return AdminRole.none;
  try {
    final tokenResult = await user.getIdTokenResult();
    return AdminRole.fromClaims(tokenResult.claims);
  } catch (e) {
    debugPrint('adminRoleProvider fail-closed: $e');
    return AdminRole.none;
  }
});

/// Carga datos operativos autorizados para el panel administrativo (solo para admin/moderador).
/// Jamás lee notas personales, subrayados ni pasajes privados de usuarios.
final adminPanelDataProvider = FutureProvider<AdminPanelData>((ref) async {
  final role = await ref.watch(adminRoleProvider.future);
  if (!role.canAccessPanel) {
    return const AdminPanelData(stats: AdminDashboardStats());
  }

  final reports = <AdminModerationReport>[];
  final auditLogs = <AdminAuditLogEntry>[];
  final incidents = <AdminSystemIncident>[];

  try {
    final db = FirebaseFirestore.instance;

    DateTime parseDate(dynamic raw) {
      if (raw is Timestamp) return raw.toDate();
      if (raw is String) return DateTime.tryParse(raw) ?? DateTime.now();
      return DateTime.now();
    }

    final reportSnap = await db.collection('forum_reports').limit(50).get();
    for (final doc in reportSnap.docs) {
      final d = doc.data();
      reports.add(
        AdminModerationReport(
          id: doc.id,
          topicId: (d['topic_id'] as String?) ?? '',
          reporterUid: (d['reporter_uid'] as String?) ?? '',
          reason: (d['motivo'] as String?) ?? '',
          status: (d['status'] as String?) ?? 'open',
          createdAt: parseDate(d['created_at'] ?? d['createdAt']),
        ),
      );
    }

    final auditSnap = await db.collection('admin_audit_logs').limit(50).get();
    for (final doc in auditSnap.docs) {
      final d = doc.data();
      auditLogs.add(
        AdminAuditLogEntry(
          id: doc.id,
          actorUid: (d['actorUid'] as String?) ?? '',
          actorRole: (d['actorRole'] as String?) ?? '',
          action: (d['action'] as String?) ?? '',
          targetType: (d['targetType'] as String?) ?? '',
          targetId: (d['targetId'] as String?) ?? '',
          reason: (d['reason'] as String?) ?? '',
          authorizationRef: (d['authorizationRef'] as String?) ?? '',
          createdAt: parseDate(d['createdAt']),
        ),
      );
    }

    final incSnap = await db.collection('admin_system_incidents').limit(30).get();
    for (final doc in incSnap.docs) {
      final d = doc.data();
      incidents.add(
        AdminSystemIncident(
          id: doc.id,
          severity: (d['severity'] as String?) ?? 'info',
          subsystem: (d['subsystem'] as String?) ?? 'sistema',
          summary: (d['summary'] as String?) ?? '',
          createdAt: parseDate(d['createdAt']),
        ),
      );
    }
  } catch (e) {
    debugPrint('adminPanelDataProvider fallback: $e');
  }

  final openReports = reports.where((r) => r.status == 'open').length;

  return AdminPanelData(
    stats: AdminDashboardStats(
      openReportsCount: openReports,
      paymentProviderMode: 'flow_simulated',
      isSimulatedProvider: true,
    ),
    reports: reports,
    incidents: incidents,
    auditLogs: auditLogs,
  );
});

/// Helper seguro para consultar el UID del administrador autenticado.
String? currentAdminUid() {
  try {
    return FirebaseAuth.instance.currentUser?.uid;
  } catch (_) {
    return null;
  }
}
