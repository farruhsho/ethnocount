#!/usr/bin/env bash
# Файл-проба для детектора «заморозки 16 КБ» (ТСПУ отдаёт только первые
# ~16 384 байт ответа от зарубежных хостингов).
#
# 256 КБ несжимаемых данных (base64 из /dev/urandom — сжатие gzip/zstd не
# уменьшит ответ ниже порога), В КОНЦЕ — маркер. Монитор Uptime Kuma
# «HTTP(s) — Keyword» ищет маркер: если ответ оборван, маркера нет → DOWN.
# Обычная проверка «HTTP 200» такую заморозку не ловит.
#
#   ./make-probe-file.sh /srv/ethno/probe   → https://dl.<домен>/probe/probe-256k.txt
set -euo pipefail
dir="${1:-/srv/ethno/probe}"
size_kb="${2:-256}"
marker="ETHNO-PROBE-END-OK"
mkdir -p "$dir"
tmp="$(mktemp "$dir/.probe.XXXXXX")"
head -c $(( size_kb * 1024 * 3 / 4 )) /dev/urandom | base64 -w 76 > "$tmp"
printf '\n%s\n' "$marker" >> "$tmp"
chmod 644 "$tmp"
mv "$tmp" "$dir/probe-${size_kb}k.txt"
echo "готово: $dir/probe-${size_kb}k.txt ($(wc -c < "$dir/probe-${size_kb}k.txt") байт), маркер $marker"
