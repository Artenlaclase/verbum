import 'dart:async';
import 'package:flutter/foundation.dart';
import 'auth_service.dart';
import 'connectivity_listener.dart';
import 'firestore_sync_service.dart';
import 'sync_queue_service.dart';

typedef SyncFlushCallback = Future<int> Function(String uid);
typedef PendingEligibleCheck = Future<bool> Function(String uid);

/// Coordinador ligero de sincronización automática offline-first (R3 + R8).
///
/// Responsabilidades:
/// - Dispara `flushPendingOperations` al iniciar sesión (`null -> uid` o cambio de `uid`).
/// - Dispara `flushPendingOperations` al recuperar conectividad (`online`) y al
///   volver la aplicación a primer plano (`notifyAppResumed`).
/// - Conserva eventos `online` recibidos durante un `flush` activo y ejecuta la
///   resincronización al liberar el bloqueo (sin descartarlos).
/// - Programa hasta 2 reintentos diferidos acotados (`3s` y `8s`) cuando quedan
///   operaciones elegibles pendientes, respetando `cooldown` y `dead-letter`.
/// - Respeta estrictamente el `UID` activo y cancela cualquier sincronización o
///   reintento diferido al desconectar, cerrar sesión (`uid == null`) o cambiar de `UID`.
class OfflineSyncCoordinator {
  static final OfflineSyncCoordinator instance = OfflineSyncCoordinator._();

  static const List<Duration> defaultDeferredRetryDelays = <Duration>[
    Duration(seconds: 3),
    Duration(seconds: 8),
  ];

  OfflineSyncCoordinator._()
      : _authUidStreamFactory = null,
        _connectivityStreamFactory = null,
        _flushCallback = null,
        _hasPendingEligibleCheck = null,
        _debounceDuration = const Duration(milliseconds: 250),
        _cooldownDuration = const Duration(seconds: 5),
        _deferredRetryDelays = defaultDeferredRetryDelays,
        _now = DateTime.now;

  /// Constructor dedicado para pruebas deterministas con streams, reloj y backoff inyectables.
  OfflineSyncCoordinator.forTesting({
    required Stream<String?> authUidStream,
    required Stream<bool> connectivityStream,
    required SyncFlushCallback onFlush,
    PendingEligibleCheck? hasPendingEligible,
    Duration debounceDuration = const Duration(milliseconds: 20),
    Duration cooldownDuration = const Duration(seconds: 5),
    List<Duration> deferredRetryDelays = defaultDeferredRetryDelays,
    DateTime Function()? clock,
  })  : _authUidStreamFactory = (() => authUidStream),
        _connectivityStreamFactory = (() => connectivityStream),
        _flushCallback = onFlush,
        _hasPendingEligibleCheck = hasPendingEligible,
        _debounceDuration = debounceDuration,
        _cooldownDuration = cooldownDuration,
        _deferredRetryDelays = List<Duration>.unmodifiable(deferredRetryDelays),
        _now = clock ?? DateTime.now;

  final Stream<String?> Function()? _authUidStreamFactory;
  final Stream<bool> Function()? _connectivityStreamFactory;
  final SyncFlushCallback? _flushCallback;
  final PendingEligibleCheck? _hasPendingEligibleCheck;
  final Duration _debounceDuration;
  final Duration _cooldownDuration;
  final List<Duration> _deferredRetryDelays;
  final DateTime Function() _now;

  StreamSubscription<String?>? _authSub;
  StreamSubscription<bool>? _connectivitySub;
  Timer? _debounceTimer;
  Timer? _deferredRetryTimer;

  bool _started = false;
  String? _activeUid;
  int _sessionGeneration = 0;
  int _deferredRetryIndex = 0;
  final Set<String> _inFlightUids = <String>{};
  final Set<String> _resyncRequestedUids = <String>{};
  final Map<String, DateTime> _lastFlushAttemptByUid = <String, DateTime>{};

  String? get activeUid => _activeUid;
  bool get isStarted => _started;

  /// Inicia la escucha de sesión y conectividad de forma segura (no bloqueante).
  void start() {
    if (_started) return;
    _started = true;

    try {
      // Sembrar UID ya autenticado (p. ej. tras Hot Restart en Web donde authStateChanges
      // ya emitió antes de VerbumApp.initState) para no descartar eventos online tempranos.
      if (_authUidStreamFactory == null) {
        final currentUid = AuthService.instance.uid;
        if (currentUid != null && currentUid.trim().isNotEmpty) {
          _handleAuthUidChanged(currentUid);
        }
      }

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
    _scheduleFlush(
      uid: uid,
      bypassCooldown: false,
      allowDeferredRetries: false,
    );
  }

  void _cancelPendingTimers() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _deferredRetryTimer?.cancel();
    _deferredRetryTimer = null;
    _deferredRetryIndex = 0;
  }

  void _handleAuthUidChanged(String? rawUid) {
    final normalizedUid =
        (rawUid != null && rawUid.trim().isNotEmpty) ? rawUid.trim() : null;

    if (normalizedUid == null) {
      // Cierre de sesión: cancelar cualquier sincronización o reintento diferido
      final previousUid = _activeUid;
      _activeUid = null;
      _sessionGeneration++;
      _cancelPendingTimers();
      _resyncRequestedUids.clear();
      if (_flushCallback == null) {
        FirestoreSyncService.instance.cancelPendingSyncForUid(previousUid);
        SyncQueueService.instance.resetTransientState();
      }
      return;
    }

    final changedAccount = _activeUid != normalizedUid;
    final previousUid = _activeUid;
    _activeUid = normalizedUid;
    if (changedAccount) {
      _sessionGeneration++;
      _cancelPendingTimers();
      _resyncRequestedUids.clear();
      if (_flushCallback == null && previousUid != null) {
        FirestoreSyncService.instance.cancelPendingSyncForUid(previousUid);
        SyncQueueService.instance.resetTransientState();
      }
      _scheduleFlush(
        uid: normalizedUid,
        bypassCooldown: true,
        allowDeferredRetries: true,
      );
    }
  }

  void _handleConnectivityChanged(bool isOnline) {
    if (!isOnline) {
      // Sin conectividad: cancelar disparos y reintentos diferidos para evitar bucles
      _cancelPendingTimers();
      _resyncRequestedUids.clear();
      return;
    }
    final uid = _activeUid;
    if (uid == null || uid.isEmpty) return;

    // Reiniciar secuencia de reintentos diferidos (3s, 8s) ante nueva reconexión
    _deferredRetryTimer?.cancel();
    _deferredRetryTimer = null;
    _deferredRetryIndex = 0;

    // R8: si ya hay un flush activo para este UID, conservar el evento online
    // para ejecutar la resincronización inmediatamente al liberar el bloqueo.
    if (_inFlightUids.contains(uid)) {
      _resyncRequestedUids.add(uid);
      return;
    }

    _scheduleFlush(
      uid: uid,
      bypassCooldown: true,
      allowDeferredRetries: true,
    );
  }

  void _scheduleFlush({
    required String uid,
    required bool bypassCooldown,
    required bool allowDeferredRetries,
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
          allowDeferredRetries: allowDeferredRetries,
        ),
      );
    });
  }

  Future<bool> _hasEligiblePendingOps(String uid) async {
    if (_hasPendingEligibleCheck != null) {
      return _hasPendingEligibleCheck(uid);
    }
    // En pruebas con onFlush inyectado sin checker explícito, no asumir cola pendiente
    if (_flushCallback != null) return false;
    try {
      final queue = await SyncQueueService.instance.loadQueue(uid: uid);
      return queue.any((op) => !op.isDeadLetter && !op.requiresManualReview);
    } catch (_) {
      return false;
    }
  }

  Future<void> _executeFlushIfValid({
    required String uid,
    required int expectedGeneration,
    required bool bypassCooldown,
    required bool allowDeferredRetries,
  }) async {
    if (!_started) return;
    if (_sessionGeneration != expectedGeneration) return;
    if (_activeUid != uid) return;

    if (_inFlightUids.contains(uid)) {
      if (bypassCooldown) {
        _resyncRequestedUids.add(uid);
      }
      return;
    }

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

      // Si cerró sesión, cambió de cuenta o se detuvo el coordinador, no programar nada
      final stillValid = _started &&
          _sessionGeneration == expectedGeneration &&
          _activeUid == uid;

      if (stillValid) {
        // R8: si llegó un evento online mientras este flush estaba en vuelo,
        // resincronizar inmediatamente al liberar el bloqueo.
        if (_resyncRequestedUids.remove(uid)) {
          _scheduleFlush(
            uid: uid,
            bypassCooldown: true,
            allowDeferredRetries: true,
          );
        } else if (allowDeferredRetries &&
            _deferredRetryIndex < _deferredRetryDelays.length) {
          final hasPending = await _hasEligiblePendingOps(uid);
          // Revalidar tras el await que la sesión y generación no cambiaron
          if (hasPending &&
              _started &&
              _sessionGeneration == expectedGeneration &&
              _activeUid == uid &&
              !_inFlightUids.contains(uid)) {
            final delay = _deferredRetryDelays[_deferredRetryIndex];
            _deferredRetryIndex++;
            _deferredRetryTimer?.cancel();
            _deferredRetryTimer = Timer(delay, () {
              _deferredRetryTimer = null;
              unawaited(
                _executeFlushIfValid(
                  uid: uid,
                  expectedGeneration: expectedGeneration,
                  bypassCooldown: true,
                  allowDeferredRetries: true,
                ),
              );
            });
          } else if (!hasPending) {
            _deferredRetryIndex = 0;
          }
        }
      }
    }
  }

  /// Detiene escuchas y cancela temporizadores pendientes.
  Future<void> stop() async {
    _started = false;
    _activeUid = null;
    _sessionGeneration++;
    _cancelPendingTimers();
    await _authSub?.cancel();
    _authSub = null;
    await _connectivitySub?.cancel();
    _connectivitySub = null;
    _inFlightUids.clear();
    _resyncRequestedUids.clear();
    _lastFlushAttemptByUid.clear();
  }
}
