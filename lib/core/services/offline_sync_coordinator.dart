import 'dart:async';
import 'package:flutter/foundation.dart';
import 'auth_service.dart';
import 'connectivity_listener.dart';
import 'firestore_sync_service.dart';

typedef SyncFlushCallback = Future<int> Function(String uid);

/// Coordinador ligero de sincronización automática offline-first (R3).
///
/// Responsabilidades:
/// - Dispara `flushPendingOperations` al iniciar sesión (`null -> uid` o cambio de `uid`).
/// - Dispara `flushPendingOperations` al recuperar conectividad (`online`) y al
///   volver la aplicación a primer plano (`notifyAppResumed`).
/// - Respeta estrictamente el `UID` activo y cancela cualquier sincronización
///   programada al cerrar sesión (`uid == null`).
/// - Evita `flush` duplicados, bucles de reintentos y bloqueos de interfaz mediante
///   debounce, cooldown por `UID` y guarda de ejecución en vuelo.
class OfflineSyncCoordinator {
  static final OfflineSyncCoordinator instance = OfflineSyncCoordinator._();

  OfflineSyncCoordinator._()
      : _authUidStreamFactory = null,
        _connectivityStreamFactory = null,
        _flushCallback = null,
        _debounceDuration = const Duration(milliseconds: 250),
        _cooldownDuration = const Duration(seconds: 5),
        _now = DateTime.now;

  /// Constructor dedicado para pruebas deterministas con streams y reloj inyectables.
  OfflineSyncCoordinator.forTesting({
    required Stream<String?> authUidStream,
    required Stream<bool> connectivityStream,
    required SyncFlushCallback onFlush,
    Duration debounceDuration = const Duration(milliseconds: 20),
    Duration cooldownDuration = const Duration(seconds: 5),
    DateTime Function()? clock,
  })  : _authUidStreamFactory = (() => authUidStream),
        _connectivityStreamFactory = (() => connectivityStream),
        _flushCallback = onFlush,
        _debounceDuration = debounceDuration,
        _cooldownDuration = cooldownDuration,
        _now = clock ?? DateTime.now;

  final Stream<String?> Function()? _authUidStreamFactory;
  final Stream<bool> Function()? _connectivityStreamFactory;
  final SyncFlushCallback? _flushCallback;
  final Duration _debounceDuration;
  final Duration _cooldownDuration;
  final DateTime Function() _now;

  StreamSubscription<String?>? _authSub;
  StreamSubscription<bool>? _connectivitySub;
  Timer? _debounceTimer;

  bool _started = false;
  String? _activeUid;
  int _sessionGeneration = 0;
  final Set<String> _inFlightUids = <String>{};
  final Map<String, DateTime> _lastFlushAttemptByUid = <String, DateTime>{};

  String? get activeUid => _activeUid;
  bool get isStarted => _started;

  /// Inicia la escucha de sesión y conectividad de forma segura (no bloqueante).
  void start() {
    if (_started) return;
    _started = true;

    try {
      final authStream = _authUidStreamFactory != null
          ? _authUidStreamFactory()
          : AuthService.instance.authStateChanges.map((u) => u?.uid);

      _authSub = authStream.listen(
        _handleAuthUidChanged,
        onError: (Object e) {
          debugPrint('OfflineSyncCoordinator auth stream warning: $e');
        },
      );
    } catch (e) {
      debugPrint('OfflineSyncCoordinator auth init warning: $e');
    }

    try {
      final connStream = _connectivityStreamFactory != null
          ? _connectivityStreamFactory()
          : createConnectivityOnlineStream();

      _connectivitySub = connStream.listen(
        _handleConnectivityChanged,
        onError: (Object e) {
          debugPrint('OfflineSyncCoordinator connectivity warning: $e');
        },
      );
    } catch (e) {
      debugPrint('OfflineSyncCoordinator connectivity init warning: $e');
    }
  }

  /// Notifica que la app volvió a primer plano (`AppLifecycleState.resumed`).
  void notifyAppResumed() {
    if (!_started) return;
    final uid = _activeUid;
    if (uid == null || uid.isEmpty) return;
    _scheduleFlush(uid: uid, bypassCooldown: false);
  }

  void _handleAuthUidChanged(String? rawUid) {
    final normalizedUid =
        (rawUid != null && rawUid.trim().isNotEmpty) ? rawUid.trim() : null;

    if (normalizedUid == null) {
      // Cierre de sesión: cancelar cualquier sincronización pendiente e invalidar generación
      _activeUid = null;
      _sessionGeneration++;
      _debounceTimer?.cancel();
      _debounceTimer = null;
      return;
    }

    final changedAccount = _activeUid != normalizedUid;
    _activeUid = normalizedUid;
    if (changedAccount) {
      _sessionGeneration++;
      _debounceTimer?.cancel();
      _debounceTimer = null;
      _scheduleFlush(uid: normalizedUid, bypassCooldown: true);
    }
  }

  void _handleConnectivityChanged(bool isOnline) {
    if (!isOnline) {
      // Sin conectividad: cancelar disparos programados para evitar bucles innecesarios
      _debounceTimer?.cancel();
      _debounceTimer = null;
      return;
    }
    final uid = _activeUid;
    if (uid == null || uid.isEmpty) return;
    // Al recuperar conectividad, permitir vaciamiento inmediato (respetando debounce y guarda en vuelo)
    _scheduleFlush(uid: uid, bypassCooldown: true);
  }

  void _scheduleFlush({
    required String uid,
    required bool bypassCooldown,
  }) {
    final generation = _sessionGeneration;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_debounceDuration, () {
      _debounceTimer = null;
      unawaited(
        _executeFlushIfValid(
          uid: uid,
          expectedGeneration: generation,
          bypassCooldown: bypassCooldown,
        ),
      );
    });
  }

  Future<void> _executeFlushIfValid({
    required String uid,
    required int expectedGeneration,
    required bool bypassCooldown,
  }) async {
    if (!_started) return;
    if (_sessionGeneration != expectedGeneration) return;
    if (_activeUid != uid) return;
    if (_inFlightUids.contains(uid)) return;

    final now = _now();
    if (!bypassCooldown) {
      final last = _lastFlushAttemptByUid[uid];
      if (last != null && now.difference(last) < _cooldownDuration) {
        return;
      }
    }

    _inFlightUids.add(uid);
    _lastFlushAttemptByUid[uid] = now;
    try {
      if (_flushCallback != null) {
        await _flushCallback(uid);
      } else {
        await FirestoreSyncService.instance.flushPendingOperations(
          respectCooldown: !bypassCooldown,
          cooldown: _cooldownDuration,
        );
        if (bypassCooldown) {
          await FirestoreSyncService.instance.recoverDeadLetterOperations(
            respectCooldown: true,
          );
        }
      }
    } catch (e) {
      debugPrint('OfflineSyncCoordinator flush warning ($uid): $e');
    } finally {
      _inFlightUids.remove(uid);
    }
  }

  /// Detiene escuchas y cancela temporizadores pendientes.
  Future<void> stop() async {
    _started = false;
    _activeUid = null;
    _sessionGeneration++;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    await _authSub?.cancel();
    _authSub = null;
    await _connectivitySub?.cancel();
    _connectivitySub = null;
    _inFlightUids.clear();
    _lastFlushAttemptByUid.clear();
  }
}
