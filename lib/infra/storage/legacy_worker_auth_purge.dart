// lib/infra/storage/legacy_worker_auth_purge.dart
//
// Borra del teléfono las credenciales que versiones anteriores le dejaban a la
// tarea de fondo (SYNC-40, mobile#44).
//
// Antes `WorkerAuthStorage` guardaba una copia de los tokens de la sesión en un
// box cifrado con una clave fija (`worker_auth`), para que el worker de
// Workmanager la leyera desde otro isolate. Ya no hay worker: la sesión la
// renueva solo el SDK (D-11). Esa copia es un refresh token en disco que nadie
// usa, así que se borra entera, en cada arranque (no hace nada si no existe).

import 'package:hive_ce/hive.dart';

/// Nombre del box de credenciales del worker de versiones anteriores.
const String kLegacyWorkerAuthBoxName = 'worker_auth';

/// Borra el box [kLegacyWorkerAuthBoxName] del disco. Seguro de llamar siempre:
/// sin el box, no hace nada. Lanza si Hive no puede borrarlo (quien llama lo
/// registra y sigue).
Future<void> purgeLegacyWorkerAuth() async {
  if (!await Hive.boxExists(kLegacyWorkerAuthBoxName)) return;
  await Hive.deleteBoxFromDisk(kLegacyWorkerAuthBoxName);
}

/// Box que abrían las versiones que cifraban con una clave derivada de la
/// contraseña. La app no cifra los datos locales (mobile#146).
const String kLegacyEncryptedBoxName = 'encrypted_credentials';

/// Borra ese box del disco. Igual que [purgeLegacyWorkerAuth]: seguro siempre.
Future<void> purgeLegacyEncryptedBox() async {
  if (!await Hive.boxExists(kLegacyEncryptedBoxName)) return;
  await Hive.deleteBoxFromDisk(kLegacyEncryptedBoxName);
}
