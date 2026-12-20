// lib/infra/auth/auth_error_classifier.dart
//
// Distingue «no pude preguntarle al servidor» de «el servidor me dijo que no».
// La falta de red NUNCA cierra la sesión: solo un rechazo explícito del
// servidor lo hace (SYNC-06, D-30).

import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart'
    show
        AuthApiException,
        AuthException,
        AuthRetryableFetchException,
        AuthUnknownException;

/// True si [error] indica que no se pudo hablar con el servidor de auth (sin
/// señal, timeout, servidor caído o una respuesta que no es del servidor,
/// como la de un portal cautivo). No dice nada sobre la validez de la sesión.
///
/// En el SDK, una falla de red durante la renovación llega como
/// [AuthRetryableFetchException] (que también cubre los 5xx). Una respuesta
/// vacía o ilegible llega como [AuthUnknownException]. Cualquier otra
/// [AuthException] (por ejemplo un 400 o un 401 con cuerpo) es una respuesta
/// real del servidor.
///
/// [AuthSessionMissingException] NO es red ni rechazo: el SDK no tiene sesión
/// en memoria (por ejemplo tras un arranque en frío sin señal, donde la
/// renovación inicial falló y no quedó sesión). Ver [isExplicitAuthRejection].
bool isNetworkAuthFailure(Object error) {
  if (error is AuthRetryableFetchException) return true;
  if (error is AuthUnknownException) return true;
  if (error is AuthException) return false;
  return error is SocketException ||
      error is TimeoutException ||
      error is http.ClientException;
}

/// True solo si el servidor respondió y rechazó la sesión (un
/// [AuthApiException]: 400, 401, 403… con cuerpo y código).
///
/// Es el único caso que cierra la sesión y borra las credenciales locales.
/// Cualquier otra [AuthException] (sin red, servidor caído, respuesta que no es
/// del servidor, o «no hay sesión en el SDK» —[AuthSessionMissingException]—)
/// significa que no se pudo preguntar, no que «me dijeron que no».
bool isExplicitAuthRejection(Object error) => error is AuthApiException;
