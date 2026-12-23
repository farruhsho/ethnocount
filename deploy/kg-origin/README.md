# kg-origin — основной сервер EthnoLogistics (Кыргызстан)

Инфраструктура как код для origin: self-hosted Supabase (официальный
docker compose, закреплённый коммит) + надстройка EthnoLogistics.
Пошаговая установка, миграция из облака и эксплуатация —
[docs/deploy/README.md](../../docs/deploy/README.md).

| Файл | Назначение |
|---|---|
| `docker-compose.override.yml` | надстройка над официальным compose: порты только на 127.0.0.1, Postgres с WAL-G, Caddy |
| `.env.example` | какие переменные добавить/изменить в официальном `.env` (без секретов) |
| `Caddyfile` | TLS (DNS-01), same-origin: `/` — веб, `/rest/v1 /auth/v1 /realtime/v1 /storage/v1 /functions/v1` — `kong:8000`; заголовки безопасности и кэширования; `:8443` с PROXY v2 от релеев; `dl.<домен>` |
| `caddy/Dockerfile` | Caddy + DNS-плагин для ACME DNS-01 |
| `db/Dockerfile` | `supabase/postgres` + WAL-G (сборка без cgo — образ на Alpine) |
| `backup/` | WAL-G (PITR), ежедневный `pg_dump` + `age`, `restic`, проверка архива, systemd/cron |
| `monitoring/` | Uptime Kuma, файл-проба и замер «заморозки 16 КБ» |

Раскладка на сервере:

```
/opt/supabase/docker/                         официальный docker/ (коммит из runbook)
/opt/supabase/docker/.env                     официальный .env + блок из .env.example
/opt/supabase/docker/docker-compose.override.yml
/opt/supabase/docker/ethno/                   копия этой папки
/etc/ethno/                                   секреты бэкапов (0700)
/srv/ethno/web | dl | probe                   веб-сборка, дистрибутивы, файл-проба
```

Наружу открыты только `22` (нестандартный порт), `80`, `443` и `8443`
(только с IP релеев). Postgres, Supavisor, шлюз и Studio — на 127.0.0.1.
