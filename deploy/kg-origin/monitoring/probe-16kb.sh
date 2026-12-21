#!/usr/bin/env bash
# Ручной/cron-замер плеча до origin: скачивает файл-пробу и проверяет
# полный размер и маркер. Запускать с RU-релеев и с машин в РФ (разные
# операторы), до запуска — 50 раз в разное время суток (runbook, шаг 2.4).
#
#   ./probe-16kb.sh https://ru.example.kg/probe/probe-256k.txt [повторов]
# Код выхода 0 — все загрузки полные; 1 — была обрезка/ошибка.
set -uo pipefail
url="${1:?URL файла-пробы}"
runs="${2:-1}"
marker="ETHNO-PROBE-END-OK"
bad=0
for i in $(seq 1 "$runs"); do
  tmp="$(mktemp)"
  stats=$(curl -sS -o "$tmp" --compressed -m 60 \
    -w '%{http_code} %{size_download} %{time_total} %{remote_ip}' "$url" 2>&1) || true
  size=$(wc -c < "$tmp")
  if tail -c 64 "$tmp" | grep -q "$marker"; then status=OK; else status=TRUNCATED; bad=$((bad+1)); fi
  printf '%s run=%d %s bytes=%s %s\n' "$(date -u +%FT%TZ)" "$i" "$status" "$size" "$stats"
  rm -f "$tmp"
  [ "$runs" -gt 1 ] && sleep 2
done
[ "$bad" -eq 0 ]
