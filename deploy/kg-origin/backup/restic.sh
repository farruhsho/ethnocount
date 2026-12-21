#!/usr/bin/env bash
# Офсайт-копия конфигов, секретов, edge functions, Storage и зашифрованных
# дампов в каждый репозиторий restic (/etc/ethno/restic-*.env).
set -euo pipefail
. "$(dirname "$(readlink -f "$0")")/lib.sh"
require restic curl

fail() { log "ОШИБКА: $*"; kuma_push "${KUMA_PUSH_RESTIC:-}" down "$*"; exit 1; }
trap 'fail "restic.sh упал на строке $LINENO"' ERR

shopt -s nullglob
envs=( ${RESTIC_ENV_GLOB:-/etc/ethno/restic-*.env} )
[ "${#envs[@]}" -gt 0 ] || fail "нет файлов репозиториев restic (${RESTIC_ENV_GLOB:-/etc/ethno/restic-*.env})"

read -r -a paths <<< "${RESTIC_PATHS:-/etc/ethno}"
existing=()
for p in "${paths[@]}"; do [ -e "$p" ] && existing+=("$p"); done

dow=$(date -u +%u)
for env in "${envs[@]}"; do
  (
    set -a; . "$env"; set +a
    log "restic → $RESTIC_REPOSITORY"
    restic snapshots --latest 1 >/dev/null 2>&1 || restic init
    restic backup --tag ethno --host "$(hostname -s)" "${existing[@]}"
    restic forget --tag ethno --keep-daily 30 --keep-weekly 8 --keep-monthly 12
    if [ "$dow" = 7 ]; then
      restic prune
      restic check --read-data-subset=2%
    fi
  )
done

kuma_push "${KUMA_PUSH_RESTIC:-}" up "ok: ${#envs[@]} репоз."
log "готово"
