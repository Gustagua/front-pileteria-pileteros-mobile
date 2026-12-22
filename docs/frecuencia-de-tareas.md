# Frecuencia programada de las tareas (#54)

Qué ve el piletero en «Tareas realizadas» del reporte y de dónde sale.

## Qué se muestra

Cada tarea con frecuencia programada lleva, debajo de su nombre, una línea con
cuándo toca y cómo se repite (`TaskScheduleLine`):

- `Atrasada 3 días · Semanal (Lun-Mié)`
- `Hoy · Diaria`
- `✓ Realizada hoy · Cada 3 días`
- `En 2 días · Mensual (día 15)`

La línea sale en los tres grupos (atrasadas, de hoy y opcionales). Una tarea sin
frecuencia (`tipo_frecuencia` nulo) no lleva línea.

Textos de la frecuencia (`TaskSchedulingService.describeFrequency`), uno por
valor de `tipo_frecuencia`:

| `tipo_frecuencia` | Texto |
|---|---|
| `diaria` | `Diaria` |
| `semanal` | `Semanal (Lun-Mié-Vie)` o `Semanal` si no hay días |
| `cada_x_dias` | `Cada 3 días` (con 1: `Cada día`) |
| `cada_x_semanas` | `Cada 2 semanas (Lun-Jue)` (con 1: `Cada semana`) |
| `mensual` | `Mensual (día 15)` o `Mensual` si no hay día |
| `cada_x_meses` | `Cada 6 meses (día 31)` (con 1: `Cada mes`) |
| `bisemanal` (deprecada) | `Bisemanal (Lun)`; el servidor la migró a `cada_x_semanas` con intervalo 2, pero puede quedar en un teléfono con datos viejos |

Los días vienen como 0 = domingo … 6 = sábado, igual que `pileteria.tareas_piscina`, y se muestran de lunes a domingo (el domingo al final).

El estado (atrasada, realizada hoy) se marca con el tinte y el borde de la fila; el texto de la línea y el título usan el color del tema para cumplir contraste 4,5:1 en tema claro y oscuro.

## De dónde salen los datos

La app lee la frecuencia y la última ejecución de `pileteria.tareas_piscina`, que
baja con el catálogo (`get_catalog_changes`, ver `bajada-de-catalogos.md`) y guarda
en Hive (`TareaPiscinaModel`). Es la fuente de verdad: no hace falta ningún `join`.

## Alertas (`notifications.task_notification_config`)

Pendiente de decisión de Cristian: qué haría la app con las reglas de alerta
(destinatarios y canales por días de atraso). Hasta que se decida no se lee esa
tabla. El modelo `TaskAlertConfig` ya existe en `gustagua_core` y la RLS deja a un
piletero leer las configuraciones de las piscinas de sus cuentas.
