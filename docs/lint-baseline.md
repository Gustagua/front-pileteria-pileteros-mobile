# Análisis estático: reglas y baseline (G-20)

`bin/check.sh` corre `flutter analyze lib test --no-fatal-infos`. Cortan el check los **errores y los warnings**; las infos no.

## Reglas

`analysis_options.yaml` parte de `package:flutter_lints/flutter.yaml` (`flutter_lints` 6.0.0) y trae las reglas de G-20. Las cinco están promovidas a `warning` en `analyzer.errors`, así que una violación nueva rompe el check:

| Regla | Qué evita |
|---|---|
| `avoid_print` | `print` en código de producción (usar `LoggerPort`). Donde hace falta antes de que exista el logger, `// ignore: avoid_print` con motivo. |
| `unawaited_futures` | Un `Future` suelto dentro de una función `async`. Si es a propósito, `unawaited(...)` (de `dart:async`). |
| `prefer_const_constructors` | Constructores `const` omitidos. |
| `always_declare_return_types` | Funciones y métodos sin tipo de retorno. |
| `use_build_context_synchronously` | Usar un `BuildContext` después de un `await` sin `mounted`. |

Todo `lib/` y `test/` se analiza, salvo `test/integration/**`: esos tests necesitan un Supabase real, no corren en el check (ver `test/integration/README.md`) y tienen deuda propia (`@Skip` mal ubicado, `print`, constantes sin usar).

## Baseline (infos que quedan)

Al activar las reglas, el análisis daba 73 hallazgos: 6 en `test/integration/**` (excluidos del análisis, ver arriba), 60 corregidos por ser mecánicos o seguros (28 `!` innecesarios, 10 `unawaited`, 10 `_`/`__`, 4 elementos null-aware, 4 `const`, un operador null-aware, un `catch` sin usar, un helper de test sin usar y un comentario de doc) y **7 infos que quedan**, que no cortan el check:

| Hallazgo | Dónde | Por qué no se tocó |
|---|---|---|
| `deprecated_member_use`: `anonKey` → `publishableKey` | `lib/infra/bootstrap/app_initialization_service.dart:282` | Depende de la versión de `gustagua_core`/`supabase_flutter` y de cómo se llame la clave por entorno. |
| `deprecated_member_use`: `value` → `initialValue` (5) | `reports/views/widgets/estado_piscina_card.dart:48`, `reports/views/widgets/productos_card.dart:125`, `reports/widgets/report_estado_piscina_card.dart:50`, `reports/widgets/report_productos_card.dart:85`, `presentation/widgets/product_selector.dart:174` | `initialValue` no se actualiza cuando el padre reconstruye: cambia el comportamiento del formulario. Pide un cambio con prueba de vista. |
| `use_super_parameters` | `lib/infra/sync/queue/processors/report_processor.dart:41` | Está en `lib/infra/sync/**`, que no se refactoriza hasta que cierre el rediseño de sincronización. |

Cada vez que se arregle uno, se saca de esta tabla. Cuando la tabla quede vacía se puede pasar a `--fatal-infos`.

Seguimiento: issue de cierre del baseline (propuesto en el PR de G-20).

## Cómo correrlo

```
docker compose -f compose.dev.yml run --rm flutter flutter analyze lib test
```
