import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:verbum/core/services/web_emulator_bootstrap.dart';

void main() {
  group('Web Auth Emulator bootstrap - Orden de inicialización seguro', () {
    test('Usa la clave exacta de sessionStorage esperada por firebase_auth_web', () {
      expect(
        kDefaultAuthEmulatorSessionKey,
        equals('[DEFAULT]-firebaseEmulatorOrigin'),
      );
      // En entorno VM (no Web), el stub no lanza errores y devuelve null
      prepareWebAuthEmulatorBeforeInit(useEmulator: true);
      expect(readWebAuthEmulatorOrigin(), isNull);
    });

    test('main.dart invoca prepareWebAuthEmulatorBeforeInit ANTES de Firebase.initializeApp', () {
      final mainSource = File('lib/main.dart').readAsStringSync();
      final prepareIndex = mainSource.indexOf('prepareWebAuthEmulatorBeforeInit(');
      final initAppIndex = mainSource.indexOf('await Firebase.initializeApp(');

      expect(prepareIndex, greaterThan(0));
      expect(initAppIndex, greaterThan(0));
      expect(
        prepareIndex,
        lessThan(initAppIndex),
        reason:
            'prepareWebAuthEmulatorBeforeInit debe ejecutarse antes de Firebase.initializeApp '
            'para que firebase_auth_web conecte el Auth Emulator antes de onWaitInitState().',
      );
    });
  });
}
