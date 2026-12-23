# deploy/

| Папка | Что это |
|---|---|
| [`kg-origin/`](kg-origin/) | основной сервер в КР: self-hosted Supabase + Caddy (same-origin), WAL-G/pg_dump/restic, Uptime Kuma |
| [`ru-relay/`](ru-relay/) | релеи для пользователей в РФ: HAProxy L4 SNI passthrough + PROXY v2 |
| [`web/`](web/) | сборка Flutter web без Google CDN: `postbuild.sh`, kill-switch service worker, генераторы шрифтов и знака |
| [`proxy/`](proxy/) | **устарело** — прокси на облачный Supabase |

Пошаговый runbook (аренда сервера, DNS, установка, миграция из облака,
проверка, чек-лист запуска, действия при блокировках) —
[docs/deploy/README.md](../docs/deploy/README.md).
