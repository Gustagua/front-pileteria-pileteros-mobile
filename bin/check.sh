#!/usr/bin/env bash
# Check del repo, DENTRO del contenedor: dependencias + análisis de lib/ + tests unitarios.
#   docker compose -f compose.dev.yml run --rm flutter ./bin/check.sh
set -euo pipefail
cd "$(dirname "$0")/.."

# DEUDA CONOCIDA (al migrar del monorepo, 2026-12-18), excluida hasta que se arregle:
#  - test/integration/*: necesitan un Supabase real o local levantado (fallan en setUpAll).
#  - test/contrato/*: carril de contrato contra el backend (Postgres + PostgREST); corre aparte con `bash bin/contrato.sh`.
#  - estos cinco tests no compilan contra el código actual (mocks desactualizados):
BROKEN=(
  test/application/usecases/catalog_usecases_test.dart
  test/application/usecases/sync_usecases_test.dart
  test/domain/entities/report_test.dart
  test/data/repositories/queue_repository_impl_test.dart
  test/data/repositories/queue_repository_refresh_test.dart
)

# Una sola versión de Flutter (.flutter-version): imagen, Codemagic y pubspec tienen que coincidir.
V="$(tr -d '[:space:]' < .flutter-version)"
actual="$(flutter --version --machine | sed -n 's/.*"frameworkVersion": *"\([^"]*\)".*/\1/p')"
[ "$actual" = "$V" ] || { echo "Flutter $actual no coincide con .flutter-version ($V)"; exit 1; }
grep -q "^FROM ghcr.io/cirruslabs/flutter:$V\$" dockerfile.dev || { echo "dockerfile.dev no usa Flutter $V"; exit 1; }
if grep -E '^\s+flutter:' codemagic.yaml | grep -vqE "flutter: $V\$"; then echo "codemagic.yaml tiene una versión de Flutter distinta de $V"; exit 1; fi
grep -q "xcode: latest" codemagic.yaml && { echo "codemagic.yaml: fijar xcode"; exit 1; }
grep -qE "^  flutter: \">=$V <" pubspec.yaml || { echo "pubspec.yaml: environment.flutter no acorde a $V"; exit 1; }

flutter pub get
flutter analyze lib --no-fatal-infos --no-fatal-warnings

TESTS=()
while IFS= read -r f; do
  skip=0
  for b in "${BROKEN[@]}"; do [ "$f" = "$b" ] && skip=1; done
  [ "$skip" = 0 ] && TESTS+=("$f")
done < <(find test -name '*_test.dart' -not -path 'test/integration/*' -not -path 'test/contrato/*' | sort)
flutter test "${TESTS[@]}"

# Paquete de Dart puro packages/sync_engine (sin Flutter): análisis y tests con `dart test`, sin emulador.
( cd packages/sync_engine && dart pub get && dart analyze --fatal-infos && dart test )
