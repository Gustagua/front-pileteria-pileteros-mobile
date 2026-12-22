// lib/infra/app_version/store_opener.dart
//
// Abre el enlace de la tienda fuera de la app.

import 'package:url_launcher/url_launcher.dart';

/// Abre [url] en el navegador o la tienda. Devuelve false si no pudo.
typedef StoreOpener = Future<bool> Function(Uri url);

Future<bool> openStoreUrl(Uri url) async {
  try {
    return await launchUrl(url, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}
