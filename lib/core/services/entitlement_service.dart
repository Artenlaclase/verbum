import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// Niveles de sostenibilidad de Verbum 2.0.
enum VerbumTier {
  caminoAbierto,
  custodio,
  comunidad,
}

/// Estado de vigencia del permiso validado por backend.
enum EntitlementStatus {
  active,
  gracePeriod,
  expired,
  revoked,
}

/// Modelo inmutable de permisos del usuario.
/// Esta información es de SOLO LECTURA para el cliente; solo el backend
/// (Cloud Functions / Admin SDK) puede otorgar o revocar permisos.
class UserEntitlement {
  final VerbumTier tier;
  final EntitlementStatus status;
  final String source;
  final String? organizationId;
  final DateTime? validUntil;
  final DateTime? updatedAt;

  const UserEntitlement({
    required this.tier,
    required this.status,
    this.source = 'default',
    this.organizationId,
    this.validUntil,
    this.updatedAt,
  });

  factory UserEntitlement.caminoAbierto() => const UserEntitlement(
        tier: VerbumTier.caminoAbierto,
        status: EntitlementStatus.active,
        source: 'default',
      );

  /// Indica si el usuario cuenta con beneficios activos de Custodio de la Palabra
  /// o pertenencia institucional activa a Comunidad Verbum.
  bool get isCustodio {
    if (tier == VerbumTier.caminoAbierto) return false;
    if (status != EntitlementStatus.active &&
        status != EntitlementStatus.gracePeriod) {
      return false;
    }
    if (validUntil != null && validUntil!.isBefore(DateTime.now())) {
      return false;
    }
    return true;
  }

  factory UserEntitlement.fromMap(Map<String, dynamic> map) {
    final tierStr = (map['tier'] as String? ?? 'camino_abierto').toLowerCase();
    final statusStr = (map['status'] as String? ?? 'active').toLowerCase();

    final tier = switch (tierStr) {
      'custodio' => VerbumTier.custodio,
      'comunidad' => VerbumTier.comunidad,
      _ => VerbumTier.caminoAbierto,
    };

    final status = switch (statusStr) {
      'active' => EntitlementStatus.active,
      'grace_period' => EntitlementStatus.gracePeriod,
      'expired' => EntitlementStatus.expired,
      'revoked' => EntitlementStatus.revoked,
      _ => EntitlementStatus.expired,
    };

    DateTime? parseDate(dynamic raw) {
      if (raw == null) return null;
      if (raw is Timestamp) return raw.toDate();
      if (raw is String) return DateTime.tryParse(raw);
      return null;
    }

    return UserEntitlement(
      tier: tier,
      status: status,
      source: map['source'] as String? ?? 'backend',
      organizationId: map['organizationId'] as String?,
      validUntil: parseDate(map['validUntil']),
      updatedAt: parseDate(map['updatedAt']),
    );
  }
}

/// Servicio centralizado de permisos validados desde backend.
/// Nunca confía en preferencias locales ni editables por el usuario.
class EntitlementService {
  static final EntitlementService instance = EntitlementService._();
  EntitlementService._();

  final FirebaseFirestore _db = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  DocumentReference<Map<String, dynamic>> _entitlementDoc(String uid) =>
      _db.collection('users').doc(uid).collection('entitlements').doc('current');

  /// Observa en tiempo real el documento de permisos del usuario en Firestore.
  /// Si no hay sesión o el documento no existe, retorna Camino Abierto.
  Stream<UserEntitlement> watchEntitlement(String? uid) {
    if (uid == null || uid.isEmpty) {
      return Stream.value(UserEntitlement.caminoAbierto());
    }

    return _entitlementDoc(uid).snapshots().map((snapshot) {
      if (!snapshot.exists || snapshot.data() == null) {
        return UserEntitlement.caminoAbierto();
      }
      return UserEntitlement.fromMap(snapshot.data()!);
    }).handleError((Object error, StackTrace stackTrace) {
      debugPrint('EntitlementService watchEntitlement error: $error');
    });
  }

  /// Consulta puntual del estado de permisos validando además Custom Claims si existen.
  Future<UserEntitlement> getCurrentEntitlement() async {
    final user = _auth.currentUser;
    if (user == null) return UserEntitlement.caminoAbierto();

    try {
      // 1. Verificar documento oficial de solo lectura en Firestore
      final snap = await _entitlementDoc(user.uid)
          .get()
          .timeout(const Duration(seconds: 8));
      if (snap.exists && snap.data() != null) {
        return UserEntitlement.fromMap(snap.data()!);
      }

      // 2. Fallback a Custom Claims firmados por Firebase Auth (si el backend los emitió)
      final idToken = await user.getIdTokenResult();
      final claims = idToken.claims ?? const <String, dynamic>{};
      if (claims['custodio'] == true || claims['role'] == 'admin') {
        return const UserEntitlement(
          tier: VerbumTier.custodio,
          status: EntitlementStatus.active,
          source: 'auth_claim',
        );
      }
    } catch (e) {
      debugPrint('EntitlementService getCurrentEntitlement error: $e');
    }

    return UserEntitlement.caminoAbierto();
  }
}
