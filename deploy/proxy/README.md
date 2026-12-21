# deploy/proxy — УСТАРЕЛО

> **Не использовать для новых установок.** Оставлено для истории и для
> отката, пока облачный проект Supabase не отключён.

Этот Caddy проксировал запросы на облачный Supabase
(`*.supabase.co`) и раздавал лендинг загрузки. Схема не решает проблему
доступа из РФ (облако Supabase стоит на зарубежном хостинге), зависит от
`supabase.co` и требует отдельного `api.<домен>`.

Актуальная инфраструктура:

* [`deploy/kg-origin/`](../kg-origin/) — self-hosted Supabase в Кыргызстане,
  same-origin веб + API, бэкапы, мониторинг;
* [`deploy/ru-relay/`](../ru-relay/) — RU-релеи (HAProxy L4 + PROXY v2);
* [`docs/deploy/README.md`](../../docs/deploy/README.md) — runbook.
