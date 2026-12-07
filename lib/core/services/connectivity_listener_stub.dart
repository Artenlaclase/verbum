/// En plataformas no-Web (móvil/desktop), la reconexión se complementa mediante
/// `AppLifecycleState.resumed` y las lecturas de repositorio sin requerir
/// dependencias externas adicionales.
Stream<bool> createConnectivityOnlineStream() => const Stream<bool>.empty();
