# Servicio en primer plano de Android (envío de reportes)

Implementa M-37a (SYNC-30, `sync-mobile.md` §5.11 y §8.5). Es solo la parte nativa y su API Dart: **no depende del motor de subida**. Quien lo conecte al motor (M-37b) usa `UploadForegroundService` y le pasa los avisos de avance.

## Qué es y qué no es

Un servicio de Android de tipo `dataSync` con una notificación fija: «Enviando reporte de Pileta Norte» / «Foto 3 de 8», con barra de progreso. **No sube nada**: solo mantiene vivo el proceso mientras la cola sigue corriendo en el motor de Flutter, donde siempre. Es el servicio que trae `flutter_local_notifications` (`com.dexterous.flutterlocalnotifications.ForegroundService`), declarado en `AndroidManifest.xml` con `foregroundServiceType="dataSync"` y `stopWithTask="true"`.

## API Dart

`lib/infra/sync/foreground/`:

| Pieza | Para qué |
|---|---|
| `UploadForegroundService` | `start(progress)`, `update(progress)`, `stop()`, `stopLeftover()`. Las acciones se ejecutan de a una y en orden. |
| `UploadProgress` | Reporte, foto en curso, total de fotos y avance de la foto; se convierte en el texto y la barra. |
| `UploadServiceGateway` | Puerto hacia la plataforma. `PluginUploadServiceGateway` (Android) o `NoopUploadServiceGateway`. |
| `AppUploadForegroundService.instance()` | La instancia única de la app. |

Reglas:

- **Si el sistema no deja iniciar el servicio** (Android 12+ no lo permite desde segundo plano), `start` devuelve `false`, lo deja en el log y la subida sigue sin servicio. Nunca lanza.
- **Sin avance**: si pasan 5 minutos sin un aviso distinto del anterior, el servicio se detiene solo (`UploadServiceStopReason.idle`). Un aviso idéntico no cuenta como avance.
- **Al arrancar**, la app llama a `stopLeftover()` (en `AppInitializationService._initNotifications`) y `MainActivity.onCreate` hace lo mismo del lado nativo: no queda ningún servicio de una corrida anterior. El servicio arranca con `START_NOT_STICKY`: si el proceso muere, el sistema no lo revive.
- **Si el motor de Flutter se destruye** (la pantalla se destruye), `MainActivity.onDestroy` detiene el servicio y quita la notificación sin pasar por Dart (`UploadServiceCleaner.kt`). Un cambio de configuración no cuenta.
- **Permiso de notificaciones** (Android 13+): `NotificationPermissionPrompt` lo pide **una sola vez**, después del login, con una explicación previa (`notification_permission_dialog.dart`). Si lo niegan, el envío funciona igual, pero la notificación no se ve.

## Conexión con el motor (M-37b, mobile#70)

`SyncForegroundBridge` (`lib/infra/sync/foreground/sync_foreground_bridge.dart`) lee los avisos de avance del motor (`SyncProgressPort`, hoy `BroadcastSyncProgress` armado en `ServiceLocator._startSyncRuntime`) y maneja el servicio. Solo en Android.

| Aviso del motor | Qué hace el servicio |
|---|---|
| Ciclo corriendo, pendientes > 0 y una transferencia andando | Se enciende (o actualiza la notificación). |
| Entre un trabajo y el siguiente (sin transferencia) | Sigue encendido, sin cambios: no parpadea y no pide arrancar desde segundo plano. |
| Ciclo sin nada que enviar (todo espera su reintento) | No se enciende. |
| Terminó la última subida, sin conexión, sin sesión o en espera del servidor | Se apaga y la notificación desaparece. |

La notificación cuenta **solo fotos** (decisión del orquestador, 21/12/2026, #106). `SyncProgress.pendingPhotos` (paquete `sync_engine`) dice cuántas fotos faltan, la que sube incluida. El puente lleva la cuenta de las ya terminadas en la tanda (`_photosDone`) y dice «Foto N de M» con N = terminadas + 1 y M = terminadas + faltan:
- **N nunca retrocede**: si a mitad de la subida se encola otro reporte con fotos, M crece («Foto 2 de 3» pasa a «Foto 2 de 4») pero nunca vuelve a «Foto 1». La barra mide el avance sobre M, así que puede bajar un poco cuando M crece (hay más trabajo).
- Mientras viaja un dato (reporte, visita o producto), o si la tanda no tiene fotos, dice «Enviando datos…», sin número.
- La tanda empieza con el primer aviso de subida y termina cuando la cola deja de subir (la notificación se apaga); la siguiente cuenta desde «Foto 1».
- El motor no sabe el nombre del reporte, así que el título es «Enviando reporte».

**Atrás en la pantalla principal** (`KeepUploadingOnBack` en `HomeView`): con el servicio encendido, Atrás llama a `MainActivity.moveTaskToBack` (canal `com.gustagua.gpg/app_back`) y la app queda en segundo plano con la subida andando; sin servicio, cierra como siempre. Si el sistema no puede, cierra (y `onDestroy` apaga el servicio).

### Configurable y vuelta a lo seguro (decisión de Cristian, 21/12/2026)

- `BackgroundUploadPreference` (`SharedPreferences`, clave `sync_background_upload_enabled`, **por defecto con segundo plano**). Sin segundo plano no se enciende nada y la subida corre solo con la app abierta; se respeta aunque lo cambien a mitad de una subida.
- El **ajuste visible** (mobile#90) es «Subir en segundo plano» en Configuración, sección «Sincronización», **solo en Android** (`BackgroundUploadTile`, `lib/presentation/features/settings/`): un interruptor que usa `setEnabled`, con el texto de lo que hace cada posición. Cambiarlo rige ya, también a mitad de una subida. Si no se puede guardar, el interruptor queda en lo guardado y avisa.
- El **aviso** de que la app lo apagó sola (`showPendingBackgroundUploadNotice`, `lib/presentation/widgets/background_upload_notice_dialog.dart`) sale en Home en el momento (por `sl.backgroundUploadFallbacks`, que reenvía `fallbacks` del puente) y, si pasó con la app cerrada, al abrirla (`takePendingNotice`). Dice qué pasó, que se sube solo con la app abierta y cómo volver a probar. El interruptor del ajuste también pasa a apagado en el momento.
- El **lugar** del ajuste es Configuración (local, del teléfono). Un interruptor remoto para apagarlo a todos no se hizo: no se pidió.
- **Si el servicio falla** `maxConsecutiveFailures` (3) tandas seguidas, el puente lo apaga, deja la preferencia en «sin segundo plano», lo registra (`sync_foreground_fallback`), emite en `fallbacks` y deja el aviso pendiente. Cuenta como falla: (a) el sistema no deja iniciarlo con la app a la vista, (b) se corta solo por 5 minutos sin avance con la cola subiendo. No cuenta que no arranque con la app en segundo plano (Android 12+ no lo permite). Una tanda que termina bien corta la racha. Tras una falla no se reintenta hasta el próximo ciclo.

## Por qué un servicio en primer plano y no un trabajo de transferencia iniciado por el usuario

La guía de Android recomienda, para una subida que inicia el usuario y muestra progreso, los *trabajos de transferencia iniciados por el usuario* (`JobScheduler`, Android 14+), y deja el servicio en primer plano para cuando lo demás no sirve. Acá se usa el servicio por tres motivos:

1. **Cubre Android 13 y anteriores.** Los trabajos de transferencia existen desde Android 14; los teléfonos de los pileteros no son todos de esa versión.
2. **La cola no corre en el sistema, corre en el motor de Flutter.** Decisión del 18/12/2026: el motor habla solo con Supabase y corre en el proceso principal con la app abierta. Lo único que hace falta es que Android no congele ese proceso al cambiar de app. Un trabajo de transferencia correría el trabajo dentro del propio trabajo, lo que obligaría a un segundo camino de subida.
3. **Ya está en la app.** El plugin de notificaciones lo trae; los trabajos de transferencia exigirían código nativo propio.

Queda como alternativa a evaluar si Google Play objeta la declaración del tipo `dataSync`.

## Prueba en dos teléfonos (pendiente)

Desde la decisión del 21/12/2026 la prueba **ya no es condición para publicar** (la vuelta automática a «sin segundo plano» cubre el riesgo). Quién la hace y la declaración del servicio en Google Play son una pendiente de Cristian (P1 §3, `estado/pendientes/gustagua-0-aud-261220-1758.md`). Para hacerla:

1. Un APK de prueba con la simulación sin motor: `flutter build apk --debug -t lib/dev/upload_service_probe.dart` (o `flutter run -t …` con el teléfono conectado).
2. En cada teléfono: abrir, tocar **Iniciar** (acepta el permiso de notificaciones), apagar la pantalla 10 minutos, volver.
3. Anotar: ¿la notificación seguía?, ¿los avisos emitidos son ~20 (uno cada 30 s)? Probar también con la batería en ahorro y con la app sacada de «optimización de batería».
4. Si en algún teléfono se corta con la pantalla apagada, se suma un bloqueo de CPU parcial (el permiso `WAKE_LOCK` ya está declarado).
5. Probar además: Atrás en la pantalla principal (la app queda en segundo plano y la subida sigue) y cerrar la app desde el selector de apps con el servicio activo (la notificación tiene que desaparecer).

| Teléfono | Android | Fabricante agresivo con la batería | Sigue con pantalla apagada (10 min) | Notificación al volver | Cierre desde el selector |
|---|---|---|---|---|---|
| (sin probar) | | | | | |
| (sin probar) | | | | | |

La declaración del servicio en Play Console (tipo `dataSync`, con un video del piletero iniciando una subida) es un trámite del publicador (`sync-mobile.md` §5.11).
