#!/usr/bin/env bash
# flutter-ios.sh — Compilar/ejecutar GPG Mobile en simulador iOS
# Uso interactivo: ./scripts/flutter-ios.sh
# Uso directo:     ./scripts/flutter-ios.sh --env production --mode debug
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_PATH="$REPO_ROOT/apps/pileteria/gpg-mobile"
ENV_FILE="$SCRIPT_DIR/env.local.json"

# --- Colores ---
CYAN='\033[0;36m'
YELLOW='\033[1;33m'
GREEN='\033[0;32m'
RED='\033[0;31m'
GRAY='\033[0;90m'
NC='\033[0m'

# --- Argumentos CLI ---
ARG_ENV=""
ARG_MODE=""
ARG_DEVICE=""
ARG_ACTION=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --env)        ARG_ENV="$2"; shift 2 ;;
    --mode)       ARG_MODE="$2"; shift 2 ;;
    --device)     ARG_DEVICE="$2"; shift 2 ;;
    --action)     ARG_ACTION="$2"; shift 2 ;;
    -h|--help)
      echo "Uso: $0 [--env local|staging|production] [--mode debug|release] [--device UUID] [--action run|build]"
      exit 0 ;;
    *) echo -e "${RED}Argumento desconocido: $1${NC}"; exit 1 ;;
  esac
done

# --- Funciones de selección interactiva ---
select_option() {
  local title="$1"
  shift
  local options=("$@")

  echo ""
  echo -e "${CYAN}$title${NC}"
  for i in "${!options[@]}"; do
    echo "  [$((i + 1))] ${options[$i]}"
  done

  while true; do
    read -rp "Selecciona una opcion: " choice
    if [[ "$choice" =~ ^[0-9]+$ ]] && (( choice >= 1 && choice <= ${#options[@]} )); then
      echo "${options[$((choice - 1))]}"
      return
    fi
    echo -e "${YELLOW}Opcion invalida.${NC}"
  done
}

select_yes_no() {
  local title="$1"
  local default="${2:-n}"

  while true; do
    read -rp "$title [y/n] (default: $default): " answer
    answer="${answer:-$default}"
    case "${answer,,}" in
      y|yes|s|si) echo "yes"; return ;;
      n|no)       echo "no"; return ;;
      *) echo -e "${YELLOW}Usa y o n.${NC}" ;;
    esac
  done
}

# --- Leer JSON sin jq (usa python3 que viene con macOS) ---
json_get() {
  local file="$1" key="$2"
  python3 -c "import json; d=json.load(open('$file')); print(d.get('$key',''))"
}

# --- 1. Selección de ambiente ---
if [[ -z "$ARG_ENV" ]]; then
  ARG_ENV=$(select_option "Selecciona el ambiente" "local" "staging" "production")
fi
echo -e "${GREEN}Ambiente: $ARG_ENV${NC}"

# --- 2. Selección de modo (debug/release) ---
if [[ -z "$ARG_MODE" ]]; then
  ARG_MODE=$(select_option "Selecciona el modo" "debug" "release")
fi
echo -e "${GREEN}Modo: $ARG_MODE${NC}"

# --- 3. Selección de acción ---
if [[ -z "$ARG_ACTION" ]]; then
  ARG_ACTION=$(select_option "Selecciona la accion" "run" "build")
fi

# --- 4. Selección de simulador iOS ---
get_ios_simulators() {
  xcrun simctl list devices available -j | python3 -c "
import json, sys
data = json.load(sys.stdin)
seen = set()
for runtime, devs in sorted(data['devices'].items(), reverse=True):
    for d in devs:
        if d.get('isAvailable') and 'iPhone' in d['name']:
            key = d['name']
            if key not in seen:
                seen.add(key)
                state = ' (Booted)' if d['state'] == 'Booted' else ''
                ver = runtime.split('.')[-1].replace('-', '.') if 'SimRuntime' in runtime else ''
                print(f'{d[\"udid\"]}|{d[\"name\"]} - {ver}{state}')
" | head -8
}

if [[ -z "$ARG_DEVICE" ]]; then
  echo ""
  echo -e "${CYAN}Detectando simuladores iOS...${NC}"

  sim_lines=()
  while IFS= read -r line; do
    sim_lines+=("$line")
  done < <(get_ios_simulators)
  
  if [[ ${#sim_lines[@]} -eq 0 ]]; then
    echo -e "${RED}No se encontraron simuladores iPhone disponibles.${NC}"
    exit 1
  fi

  sim_uuids=()
  sim_names=()
  for line in "${sim_lines[@]}"; do
    sim_uuids+=("${line%%|*}")
    sim_names+=("${line#*|}")
  done

  selected=$(select_option "Selecciona el simulador iOS" "${sim_names[@]}")

  for i in "${!sim_names[@]}"; do
    if [[ "${sim_names[$i]}" == "$selected" ]]; then
      ARG_DEVICE="${sim_uuids[$i]}"
      break
    fi
  done
fi
echo -e "${GREEN}Dispositivo: $ARG_DEVICE${NC}"

# --- 5. Arrancar simulador si no está corriendo ---
sim_state=$(xcrun simctl list devices -j | python3 -c "
import json, sys
data = json.load(sys.stdin)
for devs in data['devices'].values():
    for d in devs:
        if d['udid'] == '$ARG_DEVICE':
            print(d['state'])
            sys.exit()
")

if [[ "$sim_state" != "Booted" ]]; then
  echo -e "${CYAN}Arrancando simulador...${NC}"
  xcrun simctl boot "$ARG_DEVICE" 2>/dev/null || true
fi

# --- 6. Construir argumentos de flutter ---
FLUTTER_ARGS=()

if [[ "$ARG_ACTION" == "run" ]]; then
  FLUTTER_ARGS+=("run" "-d" "$ARG_DEVICE")
else
  FLUTTER_ARGS+=("build" "ios" "--simulator")
fi

if [[ "$ARG_MODE" == "release" ]]; then
  FLUTTER_ARGS+=("--release")
fi

# dart-define: ambiente
FLUTTER_ARGS+=("--dart-define=GUSTAGUA_ENV=$ARG_ENV")

# dart-define: variables de Supabase según ambiente
if [[ "$ARG_ENV" == "staging" || "$ARG_ENV" == "production" ]]; then
  if [[ ! -f "$ENV_FILE" ]]; then
    echo -e "${RED}Falta $ENV_FILE${NC}"
    echo -e "Copia el ejemplo y completa tus keys:"
    echo -e "  cp scripts/env.local.example.json scripts/env.local.json"
    exit 1
  fi

  if [[ "$ARG_ENV" == "staging" ]]; then
    url=$(json_get "$ENV_FILE" "SUPABASE_URL_STAGING")
    anon=$(json_get "$ENV_FILE" "SUPABASE_ANON_KEY_STAGING")
    pub=$(json_get "$ENV_FILE" "SUPABASE_PUBLISHABLE_KEY_STAGING")

    [[ -n "$url" ]]  && FLUTTER_ARGS+=("--dart-define=SUPABASE_URL_STAGING=$url")
    [[ -n "$anon" ]] && FLUTTER_ARGS+=("--dart-define=SUPABASE_ANON_KEY_STAGING=$anon")
    [[ -n "$pub" ]]  && FLUTTER_ARGS+=("--dart-define=SUPABASE_PUBLISHABLE_KEY_STAGING=$pub")
  fi

  if [[ "$ARG_ENV" == "production" ]]; then
    url=$(json_get "$ENV_FILE" "SUPABASE_URL_PROD")
    anon=$(json_get "$ENV_FILE" "SUPABASE_ANON_KEY_PROD")
    pub=$(json_get "$ENV_FILE" "SUPABASE_PUBLISHABLE_KEY_PROD")

    [[ -n "$url" ]]  && FLUTTER_ARGS+=("--dart-define=SUPABASE_URL_PROD=$url")
    [[ -n "$anon" ]] && FLUTTER_ARGS+=("--dart-define=SUPABASE_ANON_KEY_PROD=$anon")
    [[ -n "$pub" ]]  && FLUTTER_ARGS+=("--dart-define=SUPABASE_PUBLISHABLE_KEY_PROD=$pub")
  fi
fi

# --- 7. Aviso de seguridad ---
if [[ "$ARG_ENV" == "production" && "$ARG_MODE" == "debug" ]]; then
  echo ""
  echo -e "${YELLOW}⚠  DEBUG contra endpoint de PRODUCTION${NC}"
fi

# --- 8. Ejecutar ---
echo ""
echo -e "${CYAN}Ejecutando en apps/pileteria/gpg-mobile${NC}"
echo -e "${CYAN}Ambiente: $ARG_ENV | Modo: $ARG_MODE | Accion: $ARG_ACTION${NC}"
echo -e "${GRAY}flutter ${FLUTTER_ARGS[*]}${NC}"
echo ""

cd "$APP_PATH"
exec flutter "${FLUTTER_ARGS[@]}"
