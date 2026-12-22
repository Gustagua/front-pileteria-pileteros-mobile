# «Subir fotos solo con Wi-Fi» (SYNC-33, mobile#40)

Decisión de Cristian (18/12/2026, «Fotos Wi-Fi»): las fotos suben con cualquier
red por defecto, y en Configuración hay «Subir fotos solo con Wi-Fi», con aviso
de cuántos MB quedan. La preferencia afecta **solo a las fotos**: los reportes,
los productos y las visitas salen siempre, con la red que haya.

## Qué pasa con la preferencia activa

| Red | Datos (reporte, producto, visita) | Fotos |
|---|---|---|
| Wi-Fi | salen | salen |
| Datos móviles | salen | esperan |
| Sin red | esperan la red (como siempre) | esperan |
| Otra (cable, VPN sola) | salen | esperan |

Las fotos que esperan quedan `pending`, **sin gastar intentos, sin error y sin
cambiar de estado**: no fallaron, esperan. Salen solas:

- al conectarse a una red Wi-Fi (el puente de red dispara un ciclo en cada
  cambio de red, también de datos a Wi-Fi);
- al apagar la preferencia (`SyncRuntime.preferenceChanged()` dispara un ciclo
  con `SyncTriggerReason.preferenceChanged`, sin esperar otra señal).

«Sincronizar ahora» **respeta** la preferencia: no saca fotos por datos móviles.

## Dónde está

| Pieza | Archivo |
|---|---|
| Puerto `PhotoUploadPolicy` (+ `AlwaysUploadPhotos`, por defecto) | `packages/sync_engine/lib/src/ports/photo_upload_policy.dart` |
| El motor la consulta antes de tomar una foto (`_claimNext`) y al contar lo pendiente | `packages/sync_engine/lib/src/engine/sync_engine.dart` |
| Aviso de avance: `SyncProgress.photosWaitForWifi` (+ `pendingBytes`) | `packages/sync_engine/lib/src/model/progress.dart` |
| Preferencia guardada (`shared_preferences`, clave `sync_photos_wifi_only`, del teléfono) | `lib/infra/sync/photo_policy/photo_upload_preference.dart` |
| Política real: preferencia + `ConnectivityPort` | `lib/infra/sync/photo_policy/wifi_only_photo_policy.dart` |
| Cableado | `lib/core/service_locator.dart` (`photoPolicy:` del `SyncRuntime`, `notifyPhotoPreferenceChanged`) |
| Ajuste en Configuración | `lib/presentation/features/settings/widgets/photo_wifi_only_tile.dart` y `viewmodels/photo_wifi_only_controller.dart` |
| Aviso en la pantalla «Sincronización» | `lib/presentation/features/sync/views/sync_view.dart` (`SyncInfoBanner`) |
| Textos | `lib/presentation/features/sync/sync_texts.dart` (`kPhotosWifiOnly*`, `syncPhotosWaitForWifiText`) |

## Reglas

- **Una foto que ya viaja termina.** Si el teléfono pasa de Wi-Fi a datos a mitad
  de una foto, esa foto sigue o se reintenta como cualquier corte de red; la
  siguiente espera.
- **Si la política falla** (la preferencia o la red no se pueden leer), las fotos
  esperan y el error sale por `onError` del motor: ante la duda no se gastan
  datos que el piletero pidió no gastar. Los datos del reporte no se ven
  afectados.
- **El aviso dice qué pasa, cuánto falta y qué hacer**: «Quedan 12,4 MB de fotos
  esperando Wi-Fi. Conectate a una red Wi-Fi o apagá esta opción para enviarlas.»
  Aparece en el ajuste (solo si la preferencia está activa); en la pantalla
  «Sincronización» dice dónde apagarla: «… o apagá «Subir fotos solo con Wi-Fi»
  en Configuración para enviarlas.» (decisión §2 del 22/12/2026: la preferencia
  también rige para «Sincronizar ahora»; solo Wi-Fi literal, cable y VPN sola
  esperan).
- **Guardar es un cambio a la vez**: mientras se guarda, el interruptor no se
  puede tocar; si no se pudo guardar, vuelve a lo guardado y se avisa.
- **iOS:** la prórroga al salir de la app cuenta las fotos pendientes aunque
  estén esperando el Wi-Fi (el aviso nativo «quedan N fotos» sigue siendo cierto).

## Tests

- Motor: `packages/sync_engine/test/engine/fotos_solo_wifi_test.dart`.
- Política, preferencia y motor armado de punta a punta:
  `test/infra/sync/photo_policy/`.
- Ajuste y pantalla: `test/presentation/features/settings/photo_wifi_only_tile_test.dart`,
  `test/presentation/features/sync/sync_fotos_wifi_test.dart`.
