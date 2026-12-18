import 'dart:js_interop';
import 'package:web/web.dart' as web;

/// Solicita permiso de notificaciones en navegadores compatibles.
Future<bool> requestBandNotificationPermission() async {
  try {
    if (web.Notification.permission == 'granted') return true;
    final result = await web.Notification.requestPermission().toDart;
    return result.toDart == 'granted';
  } catch (_) {
    return false;
  }
}

/// Muestra una notificación del navegador cuando el permiso está concedido.
void showBandWebNotification(String title, String body) {
  try {
    if (web.Notification.permission != 'granted') return;
    web.Notification(title, web.NotificationOptions(body: body));
  } catch (_) {}
}
