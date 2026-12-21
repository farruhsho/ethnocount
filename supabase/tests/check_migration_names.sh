#!/bin/sh
# Проверка имён файлов миграций Supabase.
#
#   sh supabase/tests/check_migration_names.sh [каталог]   (по умолчанию supabase/migrations)
#
# Правила:
#   1. Каждый файл каталога — NNN_snake_case.sql: ^[0-9]{3}_[a-z0-9_]+\.sql$
#      (CLI применяет миграции в лексикографическом порядке имён; файл
#      «part1_tables.sql» сортируется ПОСЛЕ всех NNN_* и ломает свежий
#      `supabase start` — logic.md C7).
#   2. Никаких part*.sql (бутстрап вынесен в supabase/_legacy_bootstrap/).
#   3. Номера NNN не повторяются (две миграции с одним номером применяются
#      в порядке, зависящем от имени, — легко перепутать порядок).
# Код выхода: 0 — всё в порядке, 1 — нарушения (список в stderr).

set -eu

dir="${1:-supabase/migrations}"

if [ ! -d "$dir" ]; then
  echo "Каталог миграций не найден: $dir" >&2
  exit 1
fi

status=0

for path in "$dir"/*; do
  [ -e "$path" ] || continue
  name=$(basename "$path")
  if [ -d "$path" ]; then
    echo "ОШИБКА: в каталоге миграций не должно быть подкаталогов: $name" >&2
    status=1
    continue
  fi
  case "$name" in
    part*.sql)
      echo "ОШИБКА: $name — part*.sql запрещены (перенесите в supabase/_legacy_bootstrap/)" >&2
      status=1
      continue
      ;;
  esac
  if ! printf '%s\n' "$name" | grep -Eq '^[0-9]{3}_[a-z0-9_]+\.sql$'; then
    echo "ОШИБКА: $name — имя должно соответствовать ^[0-9]{3}_[a-z0-9_]+\\.sql\$" >&2
    status=1
  fi
done

dups=$(ls "$dir" | grep -Eo '^[0-9]{3}_' | sort | uniq -d || true)
if [ -n "$dups" ]; then
  for d in $dups; do
    echo "ОШИБКА: номер миграции ${d%_} используется несколько раз:" >&2
    ls "$dir" | grep "^$d" | sed 's/^/  /' >&2
  done
  status=1
fi

if [ "$status" -eq 0 ]; then
  count=$(ls "$dir" | wc -l | tr -d ' ')
  echo "OK: $count файлов миграций, имена корректны"
fi

exit "$status"
