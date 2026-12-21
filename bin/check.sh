#!/usr/bin/env bash
# Check del repo, DENTRO del contenedor: dependencias + análisis de lib/ y test/ + tests unitarios.
#   docker compose -f compose.dev.yml run --rm flutter ./bin/check.sh
set -euo pipefail
cd "$(dirname "$0")/.."

# Excluidos del check (fuera de alcance, no son tests rotos):
#  - test/integration/*: necesitan un Supabase real o local levantado (fallan en setUpAll).
#  - test/contrato/*: carril de contrato contra el backend (Postgres + PostgREST); corre aparte con `bash bin/contrato.sh`.

# Una sola versión de Flutter (.flutter-version): imagen, Codemagic y pubspec tienen que coincidir.
V="$(tr -d '[:space:]' < .flutter-version)"
actual="$(flutter --version --machine | sed -n 's/.*"frameworkVersion": *"\([^"]*\)".*/\1/p')"
[ "$actual" = "$V" ] || { echo "Flutter $actual no coincide con .flutter-version ($V)"; exit 1; }
grep -q "^FROM ghcr.io/cirruslabs/flutter:$V\$" dockerfile.dev || { echo "dockerfile.dev no usa Flutter $V"; exit 1; }
if grep -E '^\s+flutter:' codemagic.yaml | grep -vqE "flutter: $V\$"; then echo "codemagic.yaml tiene una versión de Flutter distinta de $V"; exit 1; fi
grep -q "xcode: latest" codemagic.yaml && { echo "codemagic.yaml: fijar xcode"; exit 1; }
grep -qE "^  flutter: \">=$V <" pubspec.yaml || { echo "pubspec.yaml: environment.flutter no acorde a $V"; exit 1; }

flutter pub get
# Warnings fatales (G-20). Las infos no cortan: el baseline está en docs/lint-baseline.md.
flutter analyze lib test --no-fatal-infos

TESTS=()
while IFS= read -r f; do
  TESTS+=("$f")
done < <(find test -name '*_test.dart' -not -path 'test/integration/*' -not -path 'test/contrato/*' | sort)
flutter test "${TESTS[@]}"

# Paquete de Dart puro packages/sync_engine (sin Flutter): análisis y tests con `dart test`, sin emulador.
( cd packages/sync_engine && dart pub get && dart analyze --fatal-infos && dart test )
