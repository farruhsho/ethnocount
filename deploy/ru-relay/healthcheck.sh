#!/usr/bin/env bash
# Проверка релея целиком: HAProxy жив, origin доступен, TLS-рукопожатие с
# нужным SNI проходит СКВОЗЬ релей, файл 256 КБ скачивается полностью.
#
#   ./healthcheck.sh ru.example.kg
# Код выхода 0 — всё в порядке. Удобно для cron + Uptime Kuma Push:
#   */5 * * * * /opt/ethno-relay/healthcheck.sh ru.example.kg && curl -fsS "<push-url>?status=up&msg=OK"
set -uo pipefail
host="${1:?имя хоста, например ru.example.kg}"
fail=0
ok()  { printf 'OK    %s\n' "$*"; }
bad() { printf 'FAIL  %s\n' "$*"; fail=1; }

if out=$(curl -fsS -m 5 http://127.0.0.1:8404/healthz 2>&1); then ok "haproxy: $out"
else bad "haproxy/origin: $out"; fi

# Через этот же релей (127.0.0.1:443), без участия DNS.
code=$(curl -sS -m 15 -o /dev/null -w '%{http_code}' --resolve "$host:443:127.0.0.1" "https://$host/" 2>&1)
[ "$code" = 200 ] && ok "https://$host/ → $code" || bad "https://$host/ → $code"

tmp=$(mktemp)
curl -sS -m 60 -o "$tmp" --resolve "$host:443:127.0.0.1" "https://$host/probe/probe-256k.txt" || true
size=$(wc -c < "$tmp")
if tail -c 64 "$tmp" | grep -q ETHNO-PROBE-END-OK; then ok "проба 256 КБ целиком ($size байт)"
else bad "проба оборвана: $size байт (заморозка на плече релей → КР?)"; fi
rm -f "$tmp"

# Релей не должен пропускать чужие имена.
if curl -sS -m 5 -o /dev/null --resolve "example.com:443:127.0.0.1" https://example.com/ 2>/dev/null; then
  bad "релей пропустил чужой SNI (проверьте sni.lst)"
else ok "чужой SNI отклонён"; fi

exit "$fail"
