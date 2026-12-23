# Frecuencia programada de las tareas (#54)

Qué ve el piletero en «Tareas realizadas» del reporte y de dónde sale.

## Qué se muestra

Cada tarea con frecuencia programada lleva, debajo de su nombre, una línea con
cuándo toca y cómo se repite (`TaskScheduleLine`):

- `Atrasada 3 días · Semanal (Lun-Mié)`
- `Nunca realizada · Semanal` (nunca se hizo: atrasada, sin número de días)
- `Hoy · Diaria`
- `✓ Realizada hoy · Cada 3 días`
- `En 2 días · Mensual (día 15)`

La línea sale en los tres grupos (atrasadas, de hoy y opcionales). Una tarea sin
frecuencia (`tipo_frecuencia` nulo) no lleva línea.

Textos de la frecuencia (`TaskSchedulePresenter.describeFrequency`), uno por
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

## Cuándo vence una tarea y cuántos días de atraso lleva (#91)

El cálculo está en `TaskSchedule` (`gustagua_core`), la única fuente en Dart, compartida con el panel
de supervisores (#75). La app no calcula frecuencias: `TaskSchedulePresenter`
(`lib/presentation/features/reports/viewmodels/`) solo agrupa, ordena y arma los textos.

La app cuenta el atraso igual que el servidor (`pileteria.get_tareas_atrasadas()`,
backend-supabase#82), para que el número que ve el piletero sea el mismo que usa
el servidor para avisar. Decisión de Cristian (21/12/2026): «Días desde que venció».

Una tarea **vence** el día `última ejecución + período` y los días de atraso son
`hoy − ese día` (`TaskSchedule.dueDate` y `daysOverdueOn`):

| `tipo_frecuencia` | Vence el día… |
|---|---|
| `diaria` | última ejecución + 1 día |
| `cada_x_dias` | + `intervalo` días |
| `semanal` | + 7 días |
| `cada_x_semanas` | + `intervalo` × 7 días |
| `bisemanal` (deprecada) | + `intervalo` × 14 días |
| `mensual` | + 1 mes |
| `cada_x_meses` | + `intervalo` meses |

- «Hoy» y la última ejecución son **días de Argentina** (`argentinaDay` de `gustagua_core`; decisión de
  Cristian del 22/12/2026), esté el teléfono en la zona que esté: la app, la web y los avisos del
  servidor dicen el mismo número. Una tarea hecha a las 21:30 cuenta en ese día, no en el siguiente.
- Se cuenta por día de calendario: la hora de la última ejecución no entra. Con meses, si el mes de
  llegada no tiene ese día, vence el último (31/1 + 1 mes = 28 o 29/2), como Postgres.
- Está atrasada desde 1 día de atraso: con 0 vence hoy y se muestra como «Hoy». Una semanal hecha hace
  8 días lleva 1; una diaria hecha ayer, 0, y anteayer, 1. Las reglas de escalamiento del servidor
  (1-2, 3-6, 7+) cuentan esos días reales.
- Los días de la semana y del mes de la tarea (`dias_semana`, `dia_del_mes`) se muestran en la
  frecuencia pero **no** mueven el vencimiento: «Hoy», «Mañana» y «En N días» (hasta 7; más lejos,
  sin texto) cuentan hasta el día en que vence, aunque ese día no sea uno de los elegidos.
- Una tarea sin frecuencia o inactiva lleva 0 días de atraso y no figura como atrasada.
- Una tarea programada y activa que **nunca se hizo** (sin `ultima_ejecucion`) está **atrasada** (#129,
  decisión del orquestador 22/12/2026, por coherencia con el servidor y el dashboard de supervisores):
  va en «Atrasadas», primera del grupo, y su línea dice `Nunca realizada · Semanal`, sin «N días» ni el
  999 del servidor (ver `TaskOverdue.isNeverDone`).

## De dónde salen los datos

La app lee la frecuencia y la última ejecución de `pileteria.tareas_piscina`, que
baja con el catálogo (`get_catalog_changes`, ver `bajada-de-catalogos.md`) y guarda
en Hive (`TareaPiscinaModel`). Es la fuente de verdad: no hace falta ningún `join`.

## Alertas (`notifications.task_notification_config`)

Pendiente de decisión de Cristian: qué haría la app con las reglas de alerta
(destinatarios y canales por días de atraso). Hasta que se decida no se lee esa
tabla. El modelo `TaskAlertConfig` ya existe en `gustagua_core` y la RLS deja a un
piletero leer las configuraciones de las piscinas de sus cuentas.
