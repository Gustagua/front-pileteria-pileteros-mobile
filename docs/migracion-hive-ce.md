# Migración de Hive 2 a `hive_ce`

SYNC-43 (mobile#45, G-28). `hive` 2.2.3 no tiene versiones desde 2022. La app pasó a `hive_ce`, su sucesor mantenido: mismo formato de archivo y misma API, otro nombre de paquete.

## Qué cambió

| Antes | Ahora |
|---|---|
| `hive: ^2.2.3` | `hive_ce: ^2.11.0` (resuelve 2.26.1) |
| `hive_flutter: ^1.1.0` | `hive_ce_flutter: ^2.3.0` |
| `hive_generator: ^2.0.1` (dev) | `hive_ce_generator: ^1.9.0` (dev) |
| `import 'package:hive/hive.dart'` | `import 'package:hive_ce/hive.dart'` |
| `import 'package:hive_flutter/hive_flutter.dart'` | `import 'package:hive_ce_flutter/hive_ce_flutter.dart'` |

Los adaptadores (`*.g.dart`) se regeneraron con `dart run build_runner build --delete-conflicting-outputs`. Cambian por estilo y por tolerancia (un campo que falta en un registro viejo toma su valor por defecto en vez de lanzar), no por formato: los `typeId` y los números de campo son los mismos. `build.yaml` apaga el generador del registro (`lib/hive_registrar.g.dart`): la app registra sus adaptadores a mano en `lib/core/di/hive_adapters.dart`. `packages/sync_engine` sigue sin importar Hive (su `boundaries_test` ahora prohíbe también `hive_ce` y `hive_ce_flutter`).

## Los datos del teléfono no se tocan

El formato de los boxes (`.hive`, `.hivec`) y el del cifrado AES no cambiaron: tras actualizar la app, los boxes que ya estaban abren tal cual, sin paso de migración, sin copiar ni reescribir nada. Eso incluye la cola pendiente (`sync_jobs_box`), los borradores, el estado de los catálogos, las marcas y los ajustes.

La prueba es `test/infra/storage/migracion_hive_ce_test.dart`. Abre con `hive_ce` boxes que escribió Hive 2.2.3 (con los adaptadores de antes del cambio), guardados en `test/fixtures/hive2/`:

- borradores con sus ítems anidados (mediciones, tareas, productos), enums y fechas;
- el estado de catálogos con cursor y dueño;
- la cola del motor, con un reporte, su foto dependiente y un trabajo de otro usuario: abre sin aviso, conserva cada trabajo, la secuencia sigue donde estaba y se puede seguir enviando;
- los boxes sin tipo (`mappings`, `settings_box`);
- un box cifrado: abre con la clave y, con otra, falla sin tocar el archivo.

Además, cada box se edita, se compacta y se reabre para ver que lo viejo y lo nuevo conviven.

## Cómo regenerar los fixtures

Solo hace falta si se quiere probar otro caso. Se corre en Docker, con el cupo, desde la raíz del repo:

```
docker compose -f compose.dev.yml run --rm flutter bash -c \
  "cd tool/hive2_fixtures && dart pub get && dart run bin/generar.dart ../../test/fixtures/hive2"
```

`tool/hive2_fixtures` es un paquete aparte (no entra en `flutter analyze` ni en el check) que depende de `hive` 2.2.3 y trae copia de los adaptadores de antes de este cambio.

## Para quien toque el almacén

- Un modelo nuevo se declara con `@HiveType`/`@HiveField` como siempre y se regenera con `build_runner`.
- `hive_ce` permite además adaptadores sin anotaciones y `IsolatedHive`; la app no los usa. Los `typeId` 15, 17, 18, 60, 64, 69 y 70 siguen reservados (colas viejas).
- Hive 2 no sabía guardar un `Duration`: `SyncStateModel.lastSyncDuration` siempre se guardó en `null`. Sigue igual; no se agregó un adaptador.
