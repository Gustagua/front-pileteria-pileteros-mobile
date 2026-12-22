# Cada borrador de reporte tiene dueño (mobile#102)

Seguimiento del QA de #35 (PR #101). Regla de la org: **nunca se envía nada a nombre de otro usuario**. Un borrador es de quien lo creó y solo esa persona lo ve, lo edita y lo envía, aunque otra use el mismo teléfono.

## Qué hace

- `ReportDraftModel.ownerId` (`HiveField(16)`, `auth.users.id`) guarda el usuario que creó el borrador. Los borradores guardados antes de esta versión leen `null` (el `.g.dart` se editó a mano: `fields[16] as String?`).
- Todo lo que muestra o toca borradores filtra por el usuario de la sesión (`AuthRepository.currentUserId`):
  - `ReportDraftService` (estado de cada piscina, contadores de Home y de las listas, formulario, guardado, borrado y marcas): solo los suyos. Un borrador de otro no se ve, no se pisa y no se borra. Sin sesión no hay borradores a la vista y guardar falla.
  - `ReportLocalDataSourceImpl` (lista de reportes locales, borrador por piscina, productos, tareas y fotos por id): solo los suyos.
  - `JobQueueRepository.enqueue`: un borrador con otro dueño se trata como inexistente; no se encola nada a nombre de la sesión.
- **Cerrar sesión no borra los borradores**: quedan guardados y los vuelve a ver el mismo usuario al entrar. El cierre sigue bloqueándose solo por reportes y fotos sin enviar (decisión «Cerrar ses.»): los borradores no lo bloquean.

## Borradores que ya existían sin dueño

`ReportDraftService.adoptUnowned()` se los asigna al **primer usuario que inicia sesión después de la actualización** y los deja visibles para él. Corre en `AppInitializationService.initForHome` (arranque con sesión y login), después de abrir los almacenes y antes de mostrar Home. Es seguro repetirla: no toca los que ya tienen dueño ni cambia `updatedAt`. Sin sesión no asigna nada. Hoy la app no tiene usuarios en producción, así que no se pierde ni se mezcla nada.

## Lo que no cambia

- La limpieza por antigüedad (`draft_cleanup`) y la de fotos siguen mirando todos los borradores: borran por estado y por confirmación del servidor, no muestran nada.
- La reconciliación de reportes ya era por dueño (marca de quien encoló y dueño del trabajo).

## Tests

`test/data/services/borradores_con_dueno_test.dart` (A guarda, cierra sesión, entra B y no lo ve, vuelve A y sí; herencia de los sin dueño; el dueño sobrevive a reabrir el almacén), `test/data/repositories/job_queue_repository_owner_test.dart` y `test/infra/storage/borradores_con_dueno_cableado_test.dart`.
