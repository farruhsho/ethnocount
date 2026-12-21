# Общие функции бэкап-скриптов EthnoLogistics (подключается через source).
# shellcheck shell=bash

ETHNO_BACKUP_ENV="${ETHNO_BACKUP_ENV:-/etc/ethno/backup.env}"
if [ -f "$ETHNO_BACKUP_ENV" ]; then
  # shellcheck disable=SC1090
  . "$ETHNO_BACKUP_ENV"
fi
DB_CONTAINER="${DB_CONTAINER:-supabase-db}"
WALG_CONFIG="${WALG_CONFIG:-/etc/wal-g/walg.yaml}"

log() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

# kuma_push <url> <up|down> <сообщение>
kuma_push() {
  local url="$1" status="$2" msg="$3"
  [ -n "$url" ] || return 0
  curl -fsS -m 15 -G "$url" \
    --data-urlencode "status=$status" \
    --data-urlencode "msg=$msg" \
    --data-urlencode "ping=" >/dev/null || log "kuma push не удался: $url"
}

# Запуск wal-g внутри контейнера БД от пользователя postgres.
walg() {
  docker exec -u postgres "$DB_CONTAINER" wal-g --config "$WALG_CONFIG" "$@"
}

# psql внутри контейнера БД (суперпользователь supabase_admin, unix-сокет).
db_psql() {
  docker exec -i "$DB_CONTAINER" psql -X -v ON_ERROR_STOP=1 -h /var/run/postgresql \
    -U supabase_admin -d postgres "$@"
}

require() {
  local cmd
  for cmd in "$@"; do
    command -v "$cmd" >/dev/null 2>&1 || { log "не найдено: $cmd"; exit 2; }
  done
}
