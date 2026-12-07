import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'firebase_options.dart';
import 'core/database/platform_init.dart';
import 'core/providers/app_providers.dart';
import 'core/services/offline_sync_coordinator.dart';
import 'core/services/web_emulator_bootstrap.dart';
import 'core/theme/app_theme.dart';
import 'features/home/presentation/home_screen.dart';

/// Bandera de compilación para pruebas aisladas contra Firebase Emulator (`demo-verbum`).
/// Activar solo con `--dart-define=USE_FIREBASE_EMULATOR=true`.
const bool kUseFirebaseEmulator =
    bool.fromEnvironment('USE_FIREBASE_EMULATOR', defaultValue: false);

const FirebaseOptions _demoEmulatorFirebaseOptions = FirebaseOptions(
  apiKey: 'demo-verbum-api-key',
  appId: '1:000000000000:web:demoverbum0001',
  messagingSenderId: '000000000000',
  projectId: 'demo-verbum',
  authDomain: 'localhost',
);

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Inicialización de SQLite para la plataforma activa (FFI desktop, Web o móvil)
  initPlatformDatabase();

  // Inicialización de Firebase con aislamiento estricto cuando corre en modo Emulator
  try {
    // En Flutter Web, pre-configura `[DEFAULT]-firebaseEmulatorOrigin` en sessionStorage
    // ANTES de Firebase.initializeApp() para que firebase_auth_web conecte el Auth Emulator
    // dentro de ensurePluginInitialized antes de onWaitInitState() y de cualquier petición Auth.
    prepareWebAuthEmulatorBeforeInit(
      useEmulator: kUseFirebaseEmulator,
      host: 'localhost',
      port: 9099,
    );

    await Firebase.initializeApp(
      options: kUseFirebaseEmulator
          ? _demoEmulatorFirebaseOptions
          : DefaultFirebaseOptions.currentPlatform,
    );
    if (kUseFirebaseEmulator) {
      await FirebaseAuth.instance.useAuthEmulator('localhost', 9099);
      FirebaseFirestore.instance.useFirestoreEmulator('localhost', 8085);
      debugPrint('Firebase conectado exclusivamente a Emulator (demo-verbum)');
    }
    // En Web, FirebaseAuth usa IndexedDB (Persistence.LOCAL / indexedDBLocalPersistence) por defecto.
    // No sobrescribir con setPersistence(Persistence.LOCAL) al arrancar porque fuerza
    // browserLocalPersistence síncrona, disparando accounts:lookup antes de useAuthEmulator.
    // Esperamos la primera emisión de authStateChanges para restaurar la sesión antes de renderizar.
    if (kIsWeb) {
      try {
        await FirebaseAuth.instance
            .authStateChanges()
            .first
            .timeout(const Duration(seconds: 3));
      } catch (_) {}
    }
  } catch (e) {
    debugPrint('Aviso Firebase: No inicializado o credenciales pendientes ($e)');
  }

  runApp(
    const ProviderScope(
      child: VerbumApp(),
    ),
  );
}

class VerbumApp extends ConsumerStatefulWidget {
  const VerbumApp({super.key});

  @override
  ConsumerState<VerbumApp> createState() => _VerbumAppState();
}

class _VerbumAppState extends ConsumerState<VerbumApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    OfflineSyncCoordinator.instance.start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      OfflineSyncCoordinator.instance.notifyAppResumed();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    OfflineSyncCoordinator.instance.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeModeStateProvider);

    return MaterialApp(
      title: 'Verbum — Sagrada Escritura y Liturgia',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: themeMode,
      home: const HomeScreen(),
    );
  }
}
