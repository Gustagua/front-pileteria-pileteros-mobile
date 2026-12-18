#!/usr/bin/env bash
# Carril de contrato (en el HOST, no dentro del contenedor): corre test/contrato/ contra
# Postgres de Supabase + PostgREST con las migraciones de backend-supabase.
#
#   bash bin/contrato.sh                       # migraciones de origin/develop de backend-supabase
#   CONTRATO_BACKEND_REF=origin/feature/x bash bin/contrato.sh
#   CONTRATO_BACKEND_REPO=/ruta/a/backend-supabase bash bin/contrato.sh
#
# Con la cola de la PC:  docker-slot.sh <carril> -- bash bin/contrato.sh
# Sin credenciales: el secreto JWT y la clave de la base se generan en cada corrida; la base solo vive dentro de la red de compose.
set -euo pipefail
cd "$(dirname "$0")/.."

# Repo de backend (hermano de este repo). El worktree de un agente cuelga de <repo>/.claude/worktrees/<n>.
repo_raiz="$(git rev-parse --show-toplevel)"
repo_comun="$(git rev-parse --path-format=absolute --git-common-dir)"
base="$(dirname "$(dirname "$repo_comun")")"
BACKEND_REPO="${CONTRATO_BACKEND_REPO:-$base/backend-supabase}"
BACKEND_REF="${CONTRATO_BACKEND_REF:-origin/develop}"
[ -d "$BACKEND_REPO/.git" ] || { echo "No encuentro backend-supabase en $BACKEND_REPO (CONTRATO_BACKEND_REPO)"; exit 1; }

# Se extrae del ref (git archive): no depende de qué rama tenga checkouteada el repo de backend ni lo modifica.
tmp="$(mktemp -d)"
CONTRATO_JWT_SECRET="$(od -An -N32 -tx1 /dev/urandom | tr -d ' \n')"
CONTRATO_DB_PASSWORD="$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
export CONTRATO_JWT_SECRET CONTRATO_DB_PASSWORD
CONTRATO_BACKEND_DIR="$tmp/backend"
export CONTRATO_BACKEND_DIR
mkdir -p "$CONTRATO_BACKEND_DIR"
git -C "$BACKEND_REPO" archive "$BACKEND_REF" scripts supabase/migrations | tar -x -C "$CONTRATO_BACKEND_DIR"
echo "contrato: migraciones de $BACKEND_REF ($(git -C "$BACKEND_REPO" rev-parse --short "$BACKEND_REF"))"

C="docker compose -f compose.dev.yml -f compose.contrato.yml"
# Nada de `down -v`: borraría también las cachés compartidas (pub_cache, gradle_cache). `rm -sfv` baja solo
# los servicios de este carril y sus volúmenes anónimos (los datos de Postgres).
bajar() { $C rm -sfv postgrest preparar db >/dev/null 2>&1 || true; }
trap 'bajar; $C down --remove-orphans >/dev/null 2>&1 || true; rm -rf "$tmp"' EXIT
bajar
$C run --rm flutter bash -c "flutter pub get >/dev/null 2>&1 && flutter test --reporter expanded ${*:-test/contrato}"
