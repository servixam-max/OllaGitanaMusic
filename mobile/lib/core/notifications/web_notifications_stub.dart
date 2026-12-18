/// Solicita permiso de notificaciones del navegador (no-op fuera de Web).
Future<bool> requestBandNotificationPermission() async {
  return false;
}

/// Lanza una notificación del navegador si está permitido (no-op fuera de Web).
void showBandWebNotification(String title, String body) {
  // Sin efecto en plataformas nativas.
}
