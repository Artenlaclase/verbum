import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verbum/core/providers/app_providers.dart';
import 'package:verbum/core/theme/app_theme.dart';
import 'package:verbum/features/collaboration/models/collaboration_config.dart';
import 'package:verbum/features/collaboration/presentation/about_verbum_screen.dart';
import 'package:verbum/features/collaboration/presentation/collaboration_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Etapa 3A — Modelo de Colaboración Comunitaria (no invasivo)', () {
    test('Expone exactamente 2 modalidades activas, oculta Comunidad Verbum y desactiva cobros reales Flow.cl', () {
      expect(CollaborationConfig.kComunidadVerbumEnabled, isFalse);
      expect(CollaborationConfig.kFlowPaymentsEnabled, isFalse);
      expect(CollaborationConfig.activeModes.length, equals(2));
      expect(
        CollaborationConfig.activeModes,
        equals([
          ActiveCollaborationMode.caminoAbierto,
          ActiveCollaborationMode.custodioDeLaPalabra,
        ]),
      );

      // Cuotas Camino Abierto conservadas sin cambios
      expect(VerbumPlanLimits.maxFreePassages, equals(5));
      expect(VerbumPlanLimits.maxFreeAnnotations, equals(10));

      // Aportes propuestos en CLP
      expect(CollaborationConfig.proposedOptions.length, equals(2));
      expect(CollaborationConfig.proposedOptions[0].amountClp, equals(2990));
      expect(CollaborationConfig.proposedOptions[1].amountClp, equals(29900));

      // Mensaje institucional y etiquetas sobrias
      expect(
        CollaborationConfig.institutionalMotto,
        equals('La Palabra permanece. La comunidad la sostiene.'),
      );
      expect(CollaborationConfig.collaborateLabel, equals('Colaborar con Verbum'));
      expect(CollaborationConfig.myCollaborationLabel, equals('Mi colaboración'));
      expect(CollaborationConfig.custodioLabel, equals('Custodio de la Palabra'));
    });

    test('InactiveFlowGateway impide cobros reales mientras kFlowPaymentsEnabled sea false', () async {
      const gateway = InactiveFlowGateway();
      expect(gateway.isLiveCheckoutEnabled, isFalse);
      expect(
        () => gateway.createCheckoutSession(
          const FlowCheckoutIntent(
            uid: 'uid_test_3a',
            planId: 'custodio_monthly_clp',
            amountClp: 2990,
          ),
        ),
        throwsStateError,
      );
    });

    testWidgets(
      'CollaborationScreen renderiza sobria en claro y oscuro (320px x 1.5x y 1440px), sin Comunidad Verbum ni overflow',
      (tester) async {
        Future<void> pumpScreen({
          required Size size,
          required double textScale,
          required ThemeData theme,
          required bool isCustodio,
        }) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                isCustodioProvider.overrideWithValue(isCustodio),
                readingStatsProvider.overrideWith(
                  (ref) async => {
                    'pasajesGuardados': 2,
                    'anotaciones': 4,
                  },
                ),
              ],
              child: MaterialApp(
                theme: theme,
                home: MediaQuery(
                  data: MediaQueryData(
                    size: size,
                    textScaler: TextScaler.linear(textScale),
                  ),
                  child: const CollaborationScreen(),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
        }

        // 1. Modo oscuro móvil extremo 320px x 1.5x como Camino Abierto
        await pumpScreen(
          size: const Size(320, 900),
          textScale: 1.5,
          theme: AppTheme.darkTheme,
          isCustodio: false,
        );
        expect(tester.takeException(), isNull);
        expect(find.text('Colaborar con Verbum'), findsOneWidget);
        expect(
          find.text('«La Palabra permanece. La comunidad la sostiene.»'),
          findsOneWidget,
        );
        expect(find.textContaining('Comunidad Verbum'), findsNothing);

        final listFinder = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(
          find.text('Camino Abierto'),
          300,
          scrollable: listFinder,
        );
        expect(find.text('Camino Abierto'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('Custodio de la Palabra'),
          300,
          scrollable: listFinder,
        );
        expect(find.text('Custodio de la Palabra'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('\$2.990 CLP / mes'),
          300,
          scrollable: listFinder,
        );
        expect(find.text('\$2.990 CLP / mes'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('\$29.900 CLP / año'),
          300,
          scrollable: listFinder,
        );
        expect(find.text('\$29.900 CLP / año'), findsOneWidget);
        expect(find.textContaining('Comunidad Verbum'), findsNothing);
        expect(tester.takeException(), isNull);

        // 2. Modo claro desktop 1440px como Custodio de la Palabra
        await pumpScreen(
          size: const Size(1440, 1400),
          textScale: 1.0,
          theme: AppTheme.lightTheme,
          isCustodio: true,
        );
        expect(tester.takeException(), isNull);
        expect(find.text('Mi colaboración'), findsOneWidget);
        expect(find.textContaining('Comunidad Verbum'), findsNothing);
        await tester.scrollUntilVisible(
          find.textContaining('Conservación íntegra de tus datos'),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        expect(
          find.textContaining('Conservación íntegra de tus datos'),
          findsOneWidget,
        );
      },
    );

    testWidgets('AboutVerbumScreen presenta identidad ecuménica y enlaza discretamente a Colaborar con Verbum', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            isCustodioProvider.overrideWithValue(false),
            readingStatsProvider.overrideWith(
              (ref) async => {'pasajesGuardados': 0, 'anotaciones': 0},
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const AboutVerbumScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Acerca de Verbum'), findsOneWidget);
      expect(
        find.text('«La Palabra permanece. La comunidad la sostiene.»'),
        findsOneWidget,
      );
      expect(find.text('Colaborar con Verbum'), findsOneWidget);

      await tester.tap(find.text('Colaborar con Verbum'));
      await tester.pumpAndSettle();
      expect(find.byType(CollaborationScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
