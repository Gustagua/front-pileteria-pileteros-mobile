import 'package:sentry_flutter/sentry_flutter.dart';

/// Limpieza de datos personales antes de que un evento salga del teléfono.
///
/// Decisión de Cristian (18/12/2026): el reporte lleva el ID real de la cuenta
/// y las versiones de app y sistema; no lleva correos, nombres ni ubicaciones.
/// Esta es la última barrera (`beforeSend`): aunque un mensaje de error o un
/// contexto de log traiga uno de esos datos, no sale.
class CrashScrubber {
  const CrashScrubber._();

  static const String redacted = '<redacted>';

  /// Fragmentos que, dentro de la clave normalizada (minúsculas, sin
  /// separadores), marcan un valor sensible.
  static const List<String> _sensitiveFragments = [
    'email',
    'correo',
    'password',
    'contrasenia',
    'token',
    'secret',
    'authorization',
    'cookie',
    'apikey',
    'nombre',
    'apellido',
    'username',
    'fullname',
    'firstname',
    'lastname',
    'displayname',
    'phone',
    'telefono',
    'celular',
    'address',
    'direccion',
    'ubicacion',
    'location',
    'latitud',
    'longitud',
    'latitude',
    'longitude',
    'gps',
    'dni',
  ];

  /// Claves cortas que solo valen si coinciden exactas (evita falsos positivos
  /// como `relation` o `platform`).
  static const Set<String> _sensitiveExact = {'lat', 'lng', 'lon', 'long'};

  // Unicode: `\w` solo cubre ASCII y dejaba pasar «josé@…» o «ana@ñandú.com».
  static final RegExp _email = RegExp(
    r'[\p{L}\p{M}\p{N}_.+\-]+@[\p{L}\p{M}\p{N}\-]+(?:\.[\p{L}\p{M}\p{N}\-]+)+',
    unicode: true,
  );
  static final RegExp _jwt = RegExp(
    r'eyJ[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]*',
  );
  static final RegExp _bearer = RegExp(r'Bearer\s+[A-Za-z0-9._\-]+');

  /// True si el valor de una clave con este nombre no debe salir.
  static bool isSensitiveKey(String key) {
    final k = key.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    if (_sensitiveExact.contains(k)) return true;
    return _sensitiveFragments.any(k.contains);
  }

  /// Saca correos y tokens de un texto libre (mensajes de excepción, etc.).
  static String scrubText(String text) {
    return text
        .replaceAll(_email, '<email>')
        .replaceAll(_jwt, '<jwt>')
        .replaceAll(_bearer, 'Bearer <token>');
  }

  /// Limpia un valor cualquiera, recursivamente.
  static Object? scrubValue(Object? value) {
    if (value is String) return scrubText(value);
    if (value is Map) return scrubMap(value.cast<Object?, Object?>());
    if (value is Iterable) return value.map(scrubValue).toList();
    return value;
  }

  /// Limpia un mapa: las claves sensibles pierden el valor y el resto se
  /// limpia por dentro.
  static Map<String, dynamic> scrubMap(Map<Object?, Object?> map) {
    final out = <String, dynamic>{};
    map.forEach((key, value) {
      final name = key.toString();
      out[name] = isSensitiveKey(name) ? redacted : scrubValue(value);
    });
    return out;
  }

  /// Usuario de un evento: solo el ID de la cuenta.
  ///
  /// Si el usuario trae algo más (correo, nombre, IP, geolocalización) se lo
  /// descarta. Un usuario sin ID queda como `sin-id`, para no mandar nada más.
  static SentryUser scrubUser(SentryUser user) =>
      SentryUser(id: user.id ?? 'sin-id');

  static Breadcrumb scrubBreadcrumb(Breadcrumb breadcrumb) {
    final message = breadcrumb.message;
    final data = breadcrumb.data;
    return breadcrumb.copyWith(
      message: message == null ? null : scrubText(message),
      data: data == null ? null : scrubMap(data),
    );
  }

  /// Limpia un evento completo antes de enviarlo (`beforeSend`).
  static SentryEvent scrubEvent(SentryEvent event) {
    final user = event.user;
    final message = event.message;
    final exceptions = event.exceptions;
    final breadcrumbs = event.breadcrumbs;
    return event.copyWith(
      user: user == null ? null : scrubUser(user),
      message: message == null
          ? null
          : SentryMessage(
              scrubText(message.formatted),
              template: message.template,
              params: message.params?.map(scrubValue).toList(),
            ),
      exceptions: exceptions
          ?.map(
            (e) => e.value == null ? e : e.copyWith(value: scrubText(e.value!)),
          )
          .toList(),
      breadcrumbs: breadcrumbs?.map(scrubBreadcrumb).toList(),
    );
  }
}
