import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'firebase_options.dart';
import 'core/database/platform_init.dart';
import 'core/providers/app_providers.dart';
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
  authDomain: '127.0.0.1',
);

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Inicialización de SQLite para la plataforma activa (FFI desktop, Web o móvil)
  initPlatformDatabase();

  // Inicialización de Firebase con aislamiento estricto cuando corre en modo Emulator
  try {
    await Firebase.initializeApp(
      options: kUseFirebaseEmulator
          ? _demoEmulatorFirebaseOptions
          : DefaultFirebaseOptions.currentPlatform,
    );
    if (kUseFirebaseEmulator) {
      await FirebaseAuth.instance.useAuthEmulator('127.0.0.1', 9099);
      FirebaseFirestore.instance.useFirestoreEmulator('127.0.0.1', 8085);
      debugPrint('Firebase conectado exclusivamente a Emulator (demo-verbum)');
    }
    if (kIsWeb) {
      await FirebaseAuth.instance.setPersistence(Persistence.LOCAL);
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

class VerbumApp extends ConsumerWidget {
  const VerbumApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
