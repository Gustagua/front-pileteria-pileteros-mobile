# GPG Mobile - Sistema de subida

Cómo sube la app lo que el piletero carga: reportes, fotos, productos agregados y entradas y salidas de visitas. Es el diseño de ADR-005 (`docs-organizacion`, `docs/decisiones/ADR-005-sincronizacion-con-la-app-abierta-y-subida-visible.md`): **una sola cola persistente, que corre en el proceso principal con la app abierta**, sin tareas de fondo del sistema. La implementa el paquete `packages/sync_engine` y sus adaptadores en `lib/infra/sync/`.

Este documento es el mapa; el detalle de cada pieza está en los documentos enlazados.

> Si la app no se vuelve a abrir, lo pendiente no sale. Es el límite que se aceptó en ADR-005 y se compensa con avisos, no con tareas de fondo.

---

## 1. Visión general

```
 pantalla ──► enqueuer ──► JobStore (sync_jobs_box) ──► SyncEngine ──► JobTransport ──► Supabase
 (borrador,   (ReportJobEnqueuer,   un trabajo por cosa    un ciclo a     RPC (datos)        RPC pileteria.*
  visita,      VisitaJobEnqueuer,    que subir, con dueño   la vez         sign-upload +      Edge Function sign-upload
  producto)    ProductJobEnqueuer)                                         PUT (fotos)        PUT a la dirección firmada
```

- **Nadie sube nada por su cuenta.** Reportes, fotos, productos y visitas se **encolan** como trabajos (`SyncJob`) y el motor los saca. No hay otro camino de envío: ver [`sin-cola-vieja.md`](./sin-cola-vieja.md).
- **El motor no conoce Supabase ni R2.** Habla con puertos; el transporte real decide por tipo si llama a una RPC o sube un archivo con la dirección que firmó Supabase. La app no conoce R2 ni sus credenciales ([`cloudflare-r2.md`](./cloudflare-r2.md)).
- **Nada se da por enviado hasta que el servidor lo confirma**, y nada se borra del teléfono hasta entonces.
- **Cada trabajo tiene dueño** (el usuario que lo creó); solo se envía con la sesión de ese usuario.

Las piezas y su cableado: [`queue-architecture.md`](./queue-architecture.md) y [`cableado-del-motor.md`](./cableado-del-motor.md).

---

## 2. Qué dispara un ciclo

Un ciclo es una pasada del motor por la cola. Lo disparan, siempre con la app abierta:

| Disparador | Motivo (`SyncTriggerReason`) |
|---|---|
| Abrir la app con sesión | `appStarted` |
| Volver a primer plano | `appResumed` |
| Recuperar la red (o cambiar de red con red de por medio) | `networkRestored` |
| Encolar algo (con 2 s para agrupar una ráfaga) | `jobEnqueued` |
| Iniciar o renovar la sesión | `sessionChanged` |
| «Sincronizar ahora» o «Reintentar» | `manual` |
| Vencer la espera de un reintento (lo arma el motor) | `retryTimer` |
| Cambiar «Subir fotos solo con Wi-Fi» | `preferenceChanged` |

No hay temporizador periódico. **Un ciclo a la vez**: un disparo durante un ciclo se anota y corre un ciclo más al terminar. Un ciclo sin nada pendiente no llama a la red. El detalle de quién dispara cada uno está en [`cableado-del-motor.md`](./cableado-del-motor.md).

---

## 3. Qué hace un ciclo

1. **Recupera lo que quedó en vuelo.** El primer ciclo de la corrida devuelve a `pending` todo lo `inFlight` (el proceso arrancó); los siguientes, lo que lleva demasiado en vuelo. Cada trabajo es idempotente, así que repetirlo es seguro.
2. **Acorta esperas guardadas** que pasen del tope (reloj del teléfono retrocedido).
3. **Saca trabajos de a uno**, por orden de secuencia, solo del usuario con sesión y con sus dependencias hechas. En cada vuelta mira primero el **carril de datos** (reportes, productos, visitas) y solo si no hay nada, **una** foto; después de la foto vuelve a mirar los datos. Un dato encolado durante una tanda de fotos sale antes que la foto siguiente.
4. **Publica el avance** (`SyncProgressPort`) al empezar, después de cada trabajo y al terminar: lo lee la pantalla «Sincronización», el indicador de Home y la notificación de Android.
5. **Corre las tareas del ciclo** (`SyncCycleTask`): bajada de catálogos ([`bajada-de-catalogos.md`](./bajada-de-catalogos.md)), limpieza de reportes y de fotos ([`cambio-de-via-reportes.md`](./cambio-de-via-reportes.md)) y medición.

Cada trabajo termina en uno de cinco resultados (`JobResult`); cómo se clasifica cada falla y cuándo se reintenta está en [`retry-system.md`](./retry-system.md).

---

## 4. Los trabajos por tipo

| Tipo | Carril | Cómo sale | Documento |
|---|---|---|---|
| `report` | datos | RPC `pileteria.submit_reporte_v2`, idempotente por `client_local_id` | [`cambio-de-via-reportes.md`](./cambio-de-via-reportes.md) |
| `photo` | fotos | `sign-upload` v3: firmar, `PUT`, confirmar. Espera a su reporte (`dependsOn`) | [`subidor-de-fotos.md`](./subidor-de-fotos.md) |
| `product` | datos | RPC `pileteria.add_product_to_report` | [`cambio-de-via-productos.md`](./cambio-de-via-productos.md) |
| `visitEntry` / `visitExit` | datos | RPC `pileteria.registrar_ingreso`; la salida espera a su entrada | [`cambio-de-via-visitas.md`](./cambio-de-via-visitas.md) |

**Primero el reporte y después las fotos** (ADR-006). El reporte declara los ids de sus fotos y no espera a que lleguen; la web de supervisores muestra «faltan N fotos» mientras tanto.

### La foto, en tres pasos

1. **Firmar** (`accion: "subir"`): el servidor responde `subir` con la dirección y los encabezados, o `ya_subida` (el trabajo queda hecho aunque el archivo ya no exista).
2. **Subir**: un `PUT` a la dirección firmada, leyendo el archivo por partes (memoria constante). Corta si no avanza ningún byte en 30 s.
3. **Confirmar** (`accion: "confirmar"`): el servidor verifica el objeto. **Acá el trabajo queda hecho.**

Las fotos suben a calidad plena, sin comprimir en el teléfono. El trabajo de subida nunca borra el archivo: lo hace solo el barrido de [`limpieza-de-fotos.md`](./limpieza-de-fotos.md) (foto vinculada y más de 72 h).

---

## 5. Qué ve y qué puede hacer el piletero

- **Al enviar un reporte**, la app dice «Reporte guardado. Se está enviando.»: quedó guardado en el teléfono, no que llegó.
- **Pantalla «Sincronización»** y **indicador de Home**: qué falta, cuánto pesa, por qué está trabado, con «Sincronizar ahora» y, por trabajo, «Reintentar», «Descartar» y «Sacar de nuevo» ([`pantalla-sincronizacion.md`](./pantalla-sincronizacion.md)). La lista de reportes muestra el estado real de cada reporte encolado.
- **Lo rechazado nunca se omite en silencio**: queda `invalid`, visible y con motivo. Una foto sin archivo se resuelve con «Volver a sacarla» o «Enviar sin esa foto» (con constancia para el supervisor).
- **Cerrar sesión** se bloquea mientras haya reportes, fotos, productos o visitas sin enviar ([`cierre-de-sesion.md`](./cierre-de-sesion.md)).
- **Fotos solo con Wi-Fi** (opcional): las fotos esperan sin gastar intentos; los datos salen con cualquier red ([`fotos-solo-wifi.md`](./fotos-solo-wifi.md)).
- **Sesión**: sin sesión no es un error del trabajo, es un estado de la cola; la falta de red nunca cierra la sesión. La renueva solo el SDK de Supabase; ya no hay credenciales prestadas a un proceso de fondo.

---

## 6. Fuera de la pantalla

La subida corre en el proceso principal. Lo que se hace para que siga mientras el piletero cambia de app:

| Plataforma | Qué hay | Documento |
|---|---|---|
| Android | Servicio en primer plano (`dataSync`) con notificación «Enviando reporte» / «Foto N de M». No sube nada: mantiene vivo el proceso. Ajuste «Subir en segundo plano» (por defecto activo) y vuelta automática a «solo con la app abierta» si falla 3 tandas seguidas | [`servicio-primer-plano-android.md`](./servicio-primer-plano-android.md) |
| iOS | Prórroga corta de unos 30 s al salir (`beginBackgroundTask`), corte limpio del envío en curso y aviso local «Quedan N fotos por enviar». **No hay fase 2** (seguir subiendo con la app cerrada): se vuelve a preguntar con las mediciones | [`prorroga-ios.md`](./prorroga-ios.md) |

---

## 7. Qué ya no existe

Para quien lea código o commits viejos: Workmanager y su punto de entrada, el orquestador y los procesadores de cola, las colas por tipo en Hive, `ImageUploader`, `ConnectivityWaiter`, los «worker tokens» y las notificaciones del worker se retiraron (SYNC-40, mobile#44). El reintento ya no tiene máximo de intentos y un error de una foto ya no la «omite». La lista completa y qué pasa con lo que había en un teléfono: [`sin-cola-vieja.md`](./sin-cola-vieja.md).

---

## 8. Archivos

| Qué | Dónde |
|---|---|
| Motor, modelo y puertos | `packages/sync_engine/lib/` |
| Armado y disparadores | `lib/infra/sync/runtime/` |
| Almacén persistente | `lib/infra/sync/store/hive_job_store.dart` |
| Transportes y clasificadores | `lib/infra/sync/adapters/` |
| Encolado por tipo | `lib/infra/sync/jobs/` |
| Pedir un ciclo desde la UI | `lib/infra/sync/sync_requester.dart` (`sl.syncRequester`) |
| Servicio de Android / prórroga de iOS | `lib/infra/sync/foreground/`, `lib/infra/sync/background_grace/` |
| Contrato con el servidor | `docs/contrato-sync.md` en `docs-organizacion`; `sign-upload` v3 en `backend-supabase` |
