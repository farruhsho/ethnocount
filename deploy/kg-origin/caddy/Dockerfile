# Caddy с DNS-плагином для ACME DNS-01 (ru.<домен> резолвится на релеи,
# поэтому HTTP-01 до origin не дойдёт).
#
# Плагин выбирается под DNS-провайдера домена (список:
# https://github.com/caddy-dns). Подойдёт любой, чей Caddyfile-синтаксис —
# `<provider> <token>` (hetzner, desec, digitalocean, cloudflare (только DNS,
# без проксирования), gandi, vultr, ...). Иначе поправьте `acme_dns` в Caddyfile.
#
#   docker compose build caddy --build-arg CADDY_DNS_MODULE=github.com/caddy-dns/desec
ARG CADDY_VERSION=2.11.9

FROM caddy:${CADDY_VERSION}-builder AS builder
ARG CADDY_DNS_MODULE=github.com/caddy-dns/desec
RUN xcaddy build --with "${CADDY_DNS_MODULE}"

FROM caddy:${CADDY_VERSION}
COPY --from=builder /usr/bin/caddy /usr/bin/caddy
