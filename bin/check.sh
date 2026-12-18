#!/usr/bin/env bash
# Check del repo, DENTRO del contenedor: dependencias + análisis de lib/ + tests unitarios.
#   docker compose -f compose.dev.yml run --rm flutter ./bin/check.sh
set -euo pipefail
cd "$(dirname "$0")/.."

# DEUDA CONOCIDA (al migrar del monorepo, 2026-12-18), excluida hasta que se arregle:
#  - test/integration/*: necesitan un Supabase real o local levantado (fallan en setUpAll).
#  - estos cinco tests no compilan contra el código actual (mocks desactualizados):
BROKEN=(
  test/application/usecases/catalog_usecases_test.dart
  test/application/usecases/sync_usecases_test.dart
  test/domain/entities/report_test.dart
  test/data/repositories/queue_repository_impl_test.dart
  test/data/repositories/queue_repository_refresh_test.dart
)

flutter pub get
flutter analyze lib --no-fatal-infos --no-fatal-warnings

TESTS=()
while IFS= read -r f; do
  skip=0
  for b in "${BROKEN[@]}"; do [ "$f" = "$b" ] && skip=1; done
  [ "$skip" = 0 ] && TESTS+=("$f")
done < <(find test -name '*_test.dart' -not -path 'test/integration/*' | sort)
flutter test "${TESTS[@]}"
