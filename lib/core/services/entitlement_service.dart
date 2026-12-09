import 'dart:async';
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

/// Aviso informativo de próximo vencimiento (sin presión comercial).
enum ExpiryNoticeLevel {
  none,
  fiveDaysBefore,
  oneDayBefore,
  expired,
}

/// Modelo inmutable de permisos del usuario.
/// Esta información es de SOLO LECTURA para el cliente; solo el backend
/// (Cloud Functions / Admin SDK) puede otorgar o revocar permisos.
class UserEntitlement {
  final VerbumTier tier;
  final EntitlementStatus status;
  final String source;
  final String? organizationId;
  final String? planId;
  final String frequency; // 'one_time' | 'monthly_recurring'
  final bool autoRenew;
  final String? subscriptionId;
  final int? amountClp;
  final String currency;
  final bool cancelAtPeriodEnd;
  final DateTime? validUntil;
  final DateTime? graceUntil;
  final DateTime? updatedAt;

  const UserEntitlement({
    required this.tier,
    required this.status,
    this.source = 'default',
    this.organizationId,
    this.planId,
    this.frequency = 'one_time',
    this.autoRenew = false,
    this.subscriptionId,
    this.amountClp,
    this.currency = 'CLP',
    this.cancelAtPeriodEnd = false,
    this.validUntil,
    this.graceUntil,
    this.updatedAt,
  });

  factory UserEntitlement.caminoAbierto() => const UserEntitlement(
        tier: VerbumTier.caminoAbierto,
        status: EntitlementStatus.active,
        source: 'default',
      );

  /// Evalúa si el usuario posee permisos vigentes en el instante [now].
  /// Durante `gracePeriod` conserva acceso hasta `graceUntil ?? validUntil`.
  bool isCustodioAt(DateTime now) {
    if (tier == VerbumTier.caminoAbierto) return false;
    if (status == EntitlementStatus.active) {
      if (validUntil != null && !validUntil!.isAfter(now)) {
        return false;
      }
      return true;
    }
    if (status == EntitlementStatus.gracePeriod) {
      final deadline = graceUntil ?? validUntil;
      if (deadline != null && !deadline.isAfter(now)) {
        return false;
      }
      return true;
    }
    return false;
  }

  /// Indica si el usuario cuenta con beneficios activos de Custodio de la Palabra
  /// o pertenencia institucional activa a Comunidad Verbum.
  bool get isCustodio => isCustodioAt(DateTime.now());

  /// Calcula el nivel de aviso informativo de vencimiento (5 días antes, 1 día antes o vencido).
  ExpiryNoticeLevel expiryNoticeAt(DateTime now) {
    if (tier == VerbumTier.caminoAbierto) return ExpiryNoticeLevel.none;
    if (status == EntitlementStatus.expired) return ExpiryNoticeLevel.expired;
    if (!isCustodioAt(now)) return ExpiryNoticeLevel.expired;
    final target = status == EntitlementStatus.gracePeriod
        ? (graceUntil ?? validUntil)
        : validUntil;
    if (target == null) return ExpiryNoticeLevel.none;
    final remaining = target.difference(now);
    if (remaining <= Duration.zero) return ExpiryNoticeLevel.expired;
    if (remaining <= const Duration(days: 1)) return ExpiryNoticeLevel.oneDayBefore;
    if (remaining <= const Duration(days: 5)) return ExpiryNoticeLevel.fiveDaysBefore;
    return ExpiryNoticeLevel.none;
  }

  factory UserEntitlement.fromMap(Map<String, dynamic> map) {
    final tierStr = (map['tier'] as String? ?? 'camino_abierto').toLowerCase();
    final statusStr = (map['status'] as String? ?? 'expired').toLowerCase();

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
      planId: map['planId'] as String?,
      frequency: (map['frequency'] as String?) ?? 'one_time',
      autoRenew: map['autoRenew'] == true,
      subscriptionId: map['subscriptionId'] as String?,
      amountClp: (map['amountClp'] as num?)?.toInt(),
      currency: map['currency'] as String? ?? 'CLP',
      cancelAtPeriodEnd: map['cancelAtPeriodEnd'] == true,
      validUntil: parseDate(map['validUntil']),
      graceUntil: parseDate(map['graceUntil']),
      updatedAt: parseDate(map['updatedAt']),
    );
  }
}

/// Registro de solo lectura de una transacción de colaboración (`users/{uid}/transactions/{txId}`).
/// Nunca contiene datos de tarjetas ni secretos.
class CollaborationTransaction {
  final String id;
  final String planId;
  final int amountClp;
  final String currency;
  final String status; // pending | paid | rejected | annulled
  final String provider;
  final DateTime? createdAt;
  final DateTime? periodEnd;

  const CollaborationTransaction({
    required this.id,
    required this.planId,
    required this.amountClp,
    this.currency = 'CLP',
    required this.status,
    required this.provider,
    this.createdAt,
    this.periodEnd,
  });

  factory CollaborationTransaction.fromMap(String id, Map<String, dynamic> map) {
    DateTime? parseDate(dynamic raw) {
      if (raw == null) return null;
      if (raw is Timestamp) return raw.toDate();
      if (raw is String) return DateTime.tryParse(raw);
      return null;
    }

    return CollaborationTransaction(
      id: (map['id'] as String?) ?? id,
      planId: (map['planId'] as String?) ?? 'custodio_monthly_clp',
      amountClp: (map['amountClp'] as num?)?.toInt() ?? 0,
      currency: (map['currency'] as String?) ?? 'CLP',
      status: (map['status'] as String?) ?? 'pending',
      provider: (map['provider'] as String?) ?? 'flow_sandbox',
      createdAt: parseDate(map['createdAt']),
      periodEnd: parseDate(map['periodEnd']),
    );
  }
}

/// Servicio centralizado de permisos validados desde backend.
/// Nunca confía en preferencias locales ni editables por el usuario.
///
/// Política de autoridad inequívoca (fail-closed):
/// 1. Si existe `users/{uid}/entitlements/current`, ese documento es la autoridad absoluta.
///    Ante contradicción con Custom Claims (ej. documento revocado o expirado vs claim viejo),
///    siempre prevalece el documento oficial y se deniegan privilegios.
/// 2. Si el documento no existe o ocurre error de red/Firebase, se deniegan privilegios
///    adicionales devolviendo [UserEntitlement.caminoAbierto()] sin restringir funciones gratuitas.
class EntitlementService {
  static final EntitlementService instance = EntitlementService._();
  EntitlementService._();

  final FirebaseFirestore _db = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  /// Claves reservadas que jamás deben aceptarse desde preferencias editables o backups.
  static const Set<String> reservedPreferenceKeys = {
    'esCustodio',
    'custodio',
    'tier',
    'role',
    'entitlement',
    'entitlements',
    'isAdmin',
    'admin',
  };

  /// Sanea cualquier mapa de preferencias eliminando claves reservadas de permisos.
  static Map<String, dynamic> sanitizePreferences(Map<String, dynamic> raw) {
    final clean = Map<String, dynamic>.from(raw);
    for (final key in reservedPreferenceKeys) {
      clean.remove(key);
    }
    return clean;
  }

  /// Resuelve de forma determinista y fail-closed la autoridad de permisos.
  static UserEntitlement resolveAuthority({
    UserEntitlement? documentEntitlement,
    Map<String, dynamic>? authClaims,
    DateTime? now,
  }) {
    final clock = now ?? DateTime.now();

    // 1. Documento oficial en Firestore tiene precedencia absoluta (incluso sobre claims cacheados)
    if (documentEntitlement != null) {
      if (!documentEntitlement.isCustodioAt(clock)) {
        return UserEntitlement(
          tier: VerbumTier.caminoAbierto,
          status: documentEntitlement.status,
          source: 'document_denied',
          validUntil: documentEntitlement.validUntil,
          updatedAt: documentEntitlement.updatedAt,
        );
      }
      return documentEntitlement;
    }

    // 2. Sin documento oficial, solo se permite claim explícito no revocado de administrador
    if (authClaims != null && authClaims['revoked'] != true) {
      if (authClaims['role'] == 'admin') {
        return const UserEntitlement(
          tier: VerbumTier.custodio,
          status: EntitlementStatus.active,
          source: 'admin_claim',
        );
      }
    }

    // 3. Fail-closed: cualquier ausencia, ambigüedad o error retorna Camino Abierto
    return UserEntitlement.caminoAbierto();
  }

  DocumentReference<Map<String, dynamic>> _entitlementDoc(String uid) =>
      _db.collection('users').doc(uid).collection('entitlements').doc('current');

  /// Observa en tiempo real el documento de permisos del usuario en Firestore.
  /// En caso de error o desconexión emite Camino Abierto (fail-closed).
  Stream<UserEntitlement> watchEntitlement(String? uid) {
    if (uid == null || uid.isEmpty) {
      return Stream.value(UserEntitlement.caminoAbierto());
    }

    return _entitlementDoc(uid).snapshots().map((snapshot) {
      if (!snapshot.exists || snapshot.data() == null) {
        return UserEntitlement.caminoAbierto();
      }
      final docEnt = UserEntitlement.fromMap(snapshot.data()!);
      return resolveAuthority(documentEntitlement: docEnt);
    }).transform(
      StreamTransformer<UserEntitlement, UserEntitlement>.fromHandlers(
        handleData: (data, sink) => sink.add(data),
        handleError: (error, stackTrace, sink) {
          debugPrint('EntitlementService watchEntitlement fail-closed: $error');
          sink.add(UserEntitlement.caminoAbierto());
        },
      ),
    );
  }

  /// Observa el historial de aportes del usuario en `users/{uid}/transactions` (solo lectura).
  Stream<List<CollaborationTransaction>> watchTransactions(String? uid) {
    if (uid == null || uid.isEmpty) {
      return Stream.value(const <CollaborationTransaction>[]);
    }

    return _db
        .collection('users')
        .doc(uid)
        .collection('transactions')
        .orderBy('createdAt', descending: true)
        .limit(25)
        .snapshots()
        .map((snap) {
          final items = <CollaborationTransaction>[];
          for (final doc in snap.docs) {
            try {
              items.add(CollaborationTransaction.fromMap(doc.id, doc.data()));
            } catch (_) {}
          }
          return items;
        })
        .transform(
          StreamTransformer<List<CollaborationTransaction>,
              List<CollaborationTransaction>>.fromHandlers(
            handleData: (data, sink) => sink.add(data),
            handleError: (error, stackTrace, sink) {
              debugPrint('EntitlementService watchTransactions fallback: $error');
              sink.add(const <CollaborationTransaction>[]);
            },
          ),
        );
  }

  /// Consulta puntual del estado de permisos aplicando la regla de autoridad inequívoca.
  Future<UserEntitlement> getCurrentEntitlement() async {
    final user = _auth.currentUser;
    if (user == null) return UserEntitlement.caminoAbierto();

    try {
      final snap = await _entitlementDoc(user.uid)
          .get()
          .timeout(const Duration(seconds: 8));

      UserEntitlement? docEnt;
      if (snap.exists && snap.data() != null) {
        docEnt = UserEntitlement.fromMap(snap.data()!);
      }

      Map<String, dynamic>? claims;
      try {
        final idToken = await user.getIdTokenResult();
        claims = idToken.claims;
      } catch (_) {}

      return resolveAuthority(
        documentEntitlement: docEnt,
        authClaims: claims,
      );
    } catch (e) {
      debugPrint('EntitlementService getCurrentEntitlement fail-closed: $e');
      return UserEntitlement.caminoAbierto();
    }
  }
}
