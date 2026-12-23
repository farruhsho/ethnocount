#!/usr/bin/env bash
# Ежедневный логический дамп (вся БД + роли), шифрование age.
# Приватный ключ age — только офлайн у владельца: на сервере дамп не
# расшифровать. Копия в два офсайт-хранилища — через restic.sh.
set -euo pipefail
. "$(dirname "$(readlink -f "$0")")/lib.sh"
require docker age curl sha256sum

fail() { log "ОШИБКА: $*"; kuma_push "${KUMA_PUSH_PGDUMP:-}" down "$*"; exit 1; }
trap 'fail "pgdump.sh упал на строке $LINENO"' ERR

dir="${PGDUMP_DIR:-/var/backups/ethno/pgdump}"
recipients="${AGE_RECIPIENTS_FILE:-/etc/ethno/age-recipients.txt}"
[ -s "$recipients" ] || fail "нет получателей age: $recipients"

stamp=$(date -u +%Y%m%dT%H%M%SZ)
out="$dir/$stamp"
umask 077
mkdir -p "$out"

log "роли"
docker exec "$DB_CONTAINER" pg_dumpall -h /var/run/postgresql -U supabase_admin --roles-only \
  | age -R "$recipients" -o "$out/roles.sql.age"

log "база postgres (custom format)"
docker exec "$DB_CONTAINER" pg_dump -h /var/run/postgresql -U supabase_admin -d postgres \
  -Fc -Z 6 \
  | age -R "$recipients" -o "$out/postgres.dump.age"

# Бухгалтерские контрольные суммы на момент дампа — для сверки после
# восстановления (docs/deploy/README.md, «Restore-drill»).
db_psql -At -F $'\t' > "$out/checksums.tsv" <<'SQL'
select 'account_balances.balance', currency, round(sum(balance)::numeric, 2)::text from public.account_balances group by currency
union all
select 'transfers.count', status::text, count(*)::text from public.transfers group by status
union all
select 'auth.users.count', '', count(*)::text from auth.users
order by 1, 2;
SQL

(cd "$out" && sha256sum ./* > SHA256SUMS)
size=$(du -sh "$out" | cut -f1)

find "$dir" -mindepth 1 -maxdepth 1 -type d -mtime +"${PGDUMP_LOCAL_KEEP_DAYS:-3}" -exec rm -rf {} +

kuma_push "${KUMA_PUSH_PGDUMP:-}" up "ok $stamp ($size)"
log "готово: $out ($size)"
