/// Configuración oficial — Etapa 5.1 (Modelo «Un Café» y Relicario Ampliado).
///
/// Principios inmutables:
/// - Solo dos modalidades visibles y activas: «Camino Abierto» (5/10) y «Custodio de la Palabra» (50/100).
/// - Aporte mínimo: $2.990 CLP (1, 2, 3 cafés o importe personalizado).
/// - Todos los Custodios reciben idénticos beneficios.
/// - Aporte único (30 días, sin renovación) seleccionado por defecto; aporte mensual solo con consentimiento explícito.
/// - Modalidad anual reservada y oculta (`kAnnualPlanVisible = false`).
/// - Comunidad Verbum desactivada (`kComunidadVerbumEnabled = false`) y cobros reales desactivados (`kFlowPaymentsEnabled = false`).
class CollaborationConfig {
  CollaborationConfig._();

  static const bool kComunidadVerbumEnabled = false;
  static const bool kFlowPaymentsEnabled = false;
  static const bool kAnnualPlanVisible = false;

  static const int minContributionClp = 2990;
  static const int maxContributionClp = 500000;
  static const int contributionDurationDays = 30;

  static const String institutionalMotto =
      'La Palabra permanece. La comunidad la sostiene.';

  static const String collaborateLabel = 'Colaborar con Verbum';
  static const String myCollaborationLabel = 'Mi colaboración';
  static const String custodioLabel = 'Custodio de la Palabra';
  static const String caminoAbiertoLabel = 'Camino Abierto';

  static const List<CoffeeContributionPreset> coffeePresets = [
    CoffeeContributionPreset(
      id: 'coffee_1',
      coffees: 1,
      label: '1 café',
      amountClp: 2990,
      formattedAmount: '\$2.990 CLP',
    ),
    CoffeeContributionPreset(
      id: 'coffee_2',
      coffees: 2,
      label: '2 cafés',
      amountClp: 5980,
      formattedAmount: '\$5.980 CLP',
    ),
    CoffeeContributionPreset(
      id: 'coffee_3',
      coffees: 3,
      label: '3 cafés',
      amountClp: 8970,
      formattedAmount: '\$8.970 CLP',
    ),
  ];

  static const List<ActiveCollaborationMode> activeModes = [
    ActiveCollaborationMode.caminoAbierto,
    ActiveCollaborationMode.custodioDeLaPalabra,
  ];

  static bool isValidContributionAmount(int amountClp) =>
      amountClp >= minContributionClp && amountClp <= maxContributionClp;
}

enum ActiveCollaborationMode {
  caminoAbierto,
  custodioDeLaPalabra,
}

enum ContributionFrequency {
  /// Seleccionado por defecto: 30 días, sin renovación automática.
  oneTime('one_time', 'Aporte único (30 días, sin renovación)'),

  /// Renovación mensual solo con consentimiento explícito.
  monthlyRecurring('monthly_recurring', 'Aporte mensual (con consentimiento)');

  final String wireValue;
  final String label;
  const ContributionFrequency(this.wireValue, this.label);
}

class CoffeeContributionPreset {
  final String id;
  final int coffees;
  final String label;
  final int amountClp;
  final String formattedAmount;

  const CoffeeContributionPreset({
    required this.id,
    required this.coffees,
    required this.label,
    required this.amountClp,
    required this.formattedAmount,
  });
}

class FlowCheckoutIntent {
  final String uid;
  final ContributionFrequency frequency;
  final int amountClp;
  final bool recurringConsent;
  final String currency;

  const FlowCheckoutIntent({
    required this.uid,
    this.frequency = ContributionFrequency.oneTime,
    required this.amountClp,
    this.recurringConsent = false,
    this.currency = 'CLP',
  });
}

class FlowWebhookEventContract {
  final String eventId;
  final String flowToken;
  final String uid;
  final String targetStatus;
  final DateTime? validUntil;

  const FlowWebhookEventContract({
    required this.eventId,
    required this.flowToken,
    required this.uid,
    required this.targetStatus,
    this.validUntil,
  });
}

abstract class FlowGatewayContract {
  bool get isLiveCheckoutEnabled;
  Future<Uri> createCheckoutSession(FlowCheckoutIntent intent);
  Future<void> cancelCollaboration({required String uid});
}

class InactiveFlowGateway implements FlowGatewayContract {
  const InactiveFlowGateway();

  @override
  bool get isLiveCheckoutEnabled => CollaborationConfig.kFlowPaymentsEnabled;

  @override
  Future<Uri> createCheckoutSession(FlowCheckoutIntent intent) async {
    throw StateError(
      'Los aportes mediante Flow.cl están en entorno de pruebas y aún no ejecutan cobros reales.',
    );
  }

  @override
  Future<void> cancelCollaboration({required String uid}) async {
    throw StateError(
      'La cancelación en línea mediante Flow.cl estará disponible al habilitar la pasarela.',
    );
  }
}
