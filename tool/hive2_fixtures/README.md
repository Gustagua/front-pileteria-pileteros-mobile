# hive2_fixtures

Genera con **Hive 2.2.3** los boxes de `test/fixtures/hive2/`, que usa `test/infra/storage/migracion_hive_ce_test.dart` para probar que la app, con `hive_ce`, abre lo que dejó una versión anterior. Ver `docs/migracion-hive-ce.md`.

No es parte de la app ni del check. `lib/` es una copia de los adaptadores de antes de mobile#45 (con `package:hive`): no se actualiza.

```
dart pub get && dart run bin/generar.dart ../../test/fixtures/hive2
```
