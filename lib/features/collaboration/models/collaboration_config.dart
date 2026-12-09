/// Configuración oficial de la Etapa 3A — Modelo de Colaboración Comunitaria.
///
/// Principios inmutables:
/// - Solo dos modalidades visibles y activas: «Camino Abierto» y «Custodio de la Palabra».
/// - «Comunidad Verbum» permanece desactivada y oculta en esta etapa (documentación futura conservada).
/// - Sin cobros reales activos (`kFlowPaymentsEnabled = false`).
/// - Autoridad exclusiva de permisos en backend (`users/{uid}/entitlements/current`, fail-closed).
class CollaborationConfig {
  CollaborationConfig._();

  /// Modalidad institucional desactivada y oculta en Etapa 3A.
  static const bool kComunidadVerbumEnabled = false;

  /// Pasarela de cobros reales desactivada en Etapa 3A (arquitectura preparada para Flow.cl).
  static const bool kFlowPaymentsEnabled = false;

  /// Mensaje institucional oficial de Verbum.
  static const String institutionalMotto =
      'La Palabra permanece. La comunidad la sostiene.';

  /// Etiquetas sobrias no invasivas.
  static const String collaborateLabel = 'Colaborar con Verbum';
  static const String myCollaborationLabel = 'Mi colaboración';
  static const String custodioLabel = 'Custodio de la Palabra';
  static const String caminoAbiertoLabel = 'Camino Abierto';

  /// Opciones de aporte propuestas (pendientes de aprobación definitiva; sin cobros activos).
  static const List<CustodioContributionOption> proposedOptions = [
    CustodioContributionOption(
      id: 'custodio_monthly_clp',
      label: 'Aporte mensual',
      amountClp: 2990,
      formattedAmount: '\$2.990 CLP / mes',
      periodicity: 'Mensual',
      renewalSummary:
          'Renovación mensual automática opcional cuando los aportes estén activos.',
      cancellationSummary:
          'Cancelable en cualquier momento antes del siguiente ciclo, sin penalización.',
    ),
    CustodioContributionOption(
      id: 'custodio_annual_clp',
      label: 'Aporte anual',
      amountClp: 29900,
      formattedAmount: '\$29.900 CLP / año',
      periodicity: 'Anual',
      renewalSummary:
          'Renovación anual opcional con aviso previo; equivale a diez aportes mensuales.',
      cancellationSummary:
          'Cancelable en cualquier momento; mantiene el acceso hasta finalizar el período vigente.',
    ),
  ];

  /// Modalidades visibles y activas en Etapa 3A (exactamente 2).
  static const List<ActiveCollaborationMode> activeModes = [
    ActiveCollaborationMode.caminoAbierto,
    ActiveCollaborationMode.custodioDeLaPalabra,
  ];
}

enum ActiveCollaborationMode {
  caminoAbierto,
  custodioDeLaPalabra,
}

class CustodioContributionOption {
  final String id;
  final String label;
  final int amountClp;
  final String formattedAmount;
  final String periodicity;
  final String renewalSummary;
  final String cancellationSummary;

  const CustodioContributionOption({
    required this.id,
    required this.label,
    required this.amountClp,
    required this.formattedAmount,
    required this.periodicity,
    required this.renewalSummary,
    required this.cancellationSummary,
  });
}

/// Intención tipada para futura creación de sesión de aporte en Flow.cl vía Cloud Functions.
/// Nunca se invoca directamente desde el cliente sin autenticación ni firma de backend.
class FlowCheckoutIntent {
  final String uid;
  final String planId;
  final int amountClp;
  final String currency;

  const FlowCheckoutIntent({
    required this.uid,
    required this.planId,
    required this.amountClp,
    this.currency = 'CLP',
  });
}

/// Contrato tipado para eventos webhook de Flow.cl que procesará exclusivamente el backend
/// para escribir en `users/{uid}/entitlements/current` y `users/{uid}/transactions/{txId}`.
class FlowWebhookEventContract {
  final String eventId;
  final String flowToken;
  final String uid;
  final String targetStatus; // active | grace_period | expired | revoked
  final DateTime? validUntil;

  const FlowWebhookEventContract({
    required this.eventId,
    required this.flowToken,
    required this.uid,
    required this.targetStatus,
    this.validUntil,
  });
}

/// Contrato de pasarela de colaboración (arquitectura preparada para Flow.cl).
abstract class FlowGatewayContract {
  bool get isLiveCheckoutEnabled;

  /// Solicita al backend una URL de checkout en Flow.cl.
  /// En Etapa 4 (entorno de pruebas) permanece sin cobros reales activos.
  Future<Uri> createCheckoutSession(FlowCheckoutIntent intent);

  /// Solicita al backend programar la cancelación al cierre del período vigente.
  Future<void> cancelCollaboration({required String uid});
}

/// Implementación segura inactiva para cobros reales: garantiza que no existan
/// cobros reales ni modificaciones de permisos desde el cliente Flutter.
class InactiveFlowGateway implements FlowGatewayContract {
  const InactiveFlowGateway();

  @override
  bool get isLiveCheckoutEnabled => CollaborationConfig.kFlowPaymentsEnabled;

  @override
  Future<Uri> createCheckoutSession(FlowCheckoutIntent intent) async {
    throw StateError(
      'Los aportes mediante Flow.cl están en preparación y aún no se encuentran activos.',
    );
  }

  @override
  Future<void> cancelCollaboration({required String uid}) async {
    throw StateError(
      'La cancelación en línea mediante Flow.cl estará disponible al habilitar la pasarela.',
    );
  }
}
