#!/usr/bin/env bash
# Проверка непрерывного архива WAL и свежести base backup (каждые 5 мин).
# Результат — push в Uptime Kuma (монитор «Push», интервал 10 мин).
set -euo pipefail
. "$(dirname "$(readlink -f "$0")")/lib.sh"
require docker jq curl

problems=()

# stuck_min > 0: последняя попытка архивирования неудачна; значение —
# сколько минут нет ни одного успешно заархивированного сегмента.
read -r archived failed stuck_min < <(db_psql -At -F ' ' -c "
  select archived_count, failed_count,
         case when last_failed_time is not null
                   and last_failed_time > coalesce(last_archived_time, '-infinity')
              then greatest(1, (extract(epoch from now()
                     - coalesce(last_archived_time, stats_reset, last_failed_time)) / 60)::int)
              else 0 end
  from pg_stat_archiver;") || problems+=("БД недоступна")

if [ "${#problems[@]}" -eq 0 ]; then
  mode=$(db_psql -At -c "show archive_mode;")
  [ "$mode" = on ] || problems+=("archive_mode=$mode")
  if [ "${stuck_min:-0}" -ge "${ARCHIVE_MAX_FAIL_MINUTES:-10}" ]; then
    problems+=("архив WAL не проходит ${stuck_min} мин (failed_count=$failed)")
  fi
fi

age_h=-1
latest_time=$(walg backup-list --json 2>/dev/null | jq -r 'sort_by(.time) | last | .time // empty') || true
if [ -z "$latest_time" ]; then
  problems+=("нет ни одного base backup")
else
  age_h=$(( ($(date -u +%s) - $(date -u -d "$latest_time" +%s)) / 3600 ))
  [ "$age_h" -le "${BASEBACKUP_MAX_AGE_HOURS:-26}" ] || problems+=("base backup старше ${age_h} ч")
fi

if [ "${#problems[@]}" -gt 0 ]; then
  msg=$(IFS='; '; echo "${problems[*]}")
  log "ПРОБЛЕМА: $msg"
  kuma_push "${KUMA_PUSH_ARCHIVE:-}" down "$msg"
  exit 1
fi
kuma_push "${KUMA_PUSH_ARCHIVE:-}" up "ok: archived=$archived, base ${age_h} ч"
log "ok"
