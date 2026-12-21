#!/usr/bin/env bash
# Ежедневный base backup WAL-G + хранение 7 daily / 4 weekly / 12 monthly
# + зеркало во второе хранилище. Запуск: systemd ethno-walg-basebackup.timer.
set -euo pipefail
. "$(dirname "$(readlink -f "$0")")/lib.sh"
require docker jq curl

fail() { log "ОШИБКА: $*"; kuma_push "${KUMA_PUSH_WALG:-}" down "$*"; exit 1; }
trap 'fail "walg-basebackup.sh упал на строке $LINENO"' ERR

dow=$(date -u +%u)   # 7 = воскресенье
dom=$(date -u +%d)
keep=daily
[ "$dow" = 7 ] && keep=weekly
[ "$dom" = 01 ] && keep=monthly

log "base backup (keep=$keep)"
walg backup-push /var/lib/postgresql/data \
  --add-user-data "{\"keep\":\"$keep\",\"host\":\"$(hostname -s)\"}"

backups_json=$(walg backup-list --detail --json)
latest=$(printf '%s' "$backups_json" | jq -r 'sort_by(.time) | last | .backup_name')
[ -n "$latest" ] && [ "$latest" != null ] || fail "backup-list пуст после backup-push"
log "создан $latest"

# Еженедельные и ежемесячные — постоянные до истечения срока.
if [ "$keep" != daily ]; then
  walg backup-mark "$latest"
fi

now=$(date -u +%s)
printf '%s' "$backups_json" | jq -r '.[] | select(.is_permanent == true)
  | [.backup_name, (.user_data.keep // "monthly"), .time] | @tsv' |
while IFS=$'\t' read -r name kind time; do
  [ "$name" = "$latest" ] && continue
  ts=$(date -u -d "$time" +%s)
  age_days=$(( (now - ts) / 86400 ))
  limit=${WALG_KEEP_MONTHLY_DAYS:-365}
  [ "$kind" = weekly ] && limit=${WALG_KEEP_WEEKLY_DAYS:-28}
  if [ "$age_days" -gt "$limit" ]; then
    log "снять постоянство: $name ($kind, $age_days дн.)"
    walg backup-mark -i "$name"
  fi
done

walg delete retain FULL "${WALG_RETAIN_FULL:-7}" --confirm
walg delete garbage --confirm || true

if [ -n "${RCLONE_MIRROR_SRC:-}" ] && [ -n "${RCLONE_MIRROR_DST:-}" ]; then
  require rclone
  log "зеркало: $RCLONE_MIRROR_SRC → $RCLONE_MIRROR_DST"
  rclone sync --fast-list --transfers 4 "$RCLONE_MIRROR_SRC" "$RCLONE_MIRROR_DST"
fi

count=$(walg backup-list --json | jq length)
kuma_push "${KUMA_PUSH_WALG:-}" up "ok $latest ($keep), всего $count"
log "готово"
