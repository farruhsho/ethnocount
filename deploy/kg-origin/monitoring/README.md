# Мониторинг: Uptime Kuma

Экземпляры Uptime Kuma (`docker-compose.yml` в этой папке):

* **на каждом RU-релее** — точка обзора из российской сети. Здесь видно
  то же, что видят бухгалтеры в РФ;
* **на origin (КР)** — push-мониторы бэкапов и проверки для прямых клиентов.

Интерфейс слушает только `127.0.0.1:3001`, вход через SSH-туннель
(`ssh -L 3001:127.0.0.1:3001 <сервер>`). При первом входе создайте
администратора с длинным паролем и включите 2FA (Settings → Security).
Уведомления: Telegram-бот администратора + e-mail (SMTP). SMS — резерв:
Telegram в РФ ограничен.

## Файл-проба (детектор «заморозки 16 КБ»)

ТСПУ у ряда операторов РФ обрывает ответы зарубежных хостингов после
~16 КБ. Обычная проверка «HTTP 200» этого не видит: заголовки и начало
ответа проходят. Поэтому проверяем **загрузку файла >100 КБ целиком**.

```sh
# на origin
./make-probe-file.sh /srv/ethno/probe      # 256 КБ несжимаемых данных + маркер в конце
curl -s https://app.<домен>/probe/probe-256k.txt | tail -c 40   # …ETHNO-PROBE-END-OK
```

Ручной замер с любой машины в РФ: `./probe-16kb.sh https://ru.<домен>/probe/probe-256k.txt 50`.

## Мониторы на RU-релее

| Имя | Тип | Цель | Настройки |
|---|---|---|---|
| ru: web | HTTP(s) — Keyword | `https://ru.<домен>/` | keyword `EthnoLogistics`, интервал 60 с, 3 повтора |
| **ru: 256 КБ целиком** | HTTP(s) — Keyword | `https://ru.<домен>/probe/probe-256k.txt` | keyword `ETHNO-PROBE-END-OK`, таймаут 30 с, интервал 120 с. **Главный монитор**: ловит заморозку 16 КБ на плече релей→КР |
| ru: auth health | HTTP(s) — Json Query | `https://ru.<домен>/auth/v1/health` | заголовок `apikey: <ANON_KEY>`, expression `$exists(version)` или статус 200 |
| ru: rest | HTTP(s) | `https://ru.<домен>/rest/v1/` | заголовок `apikey: <ANON_KEY>`, ожидаемые коды 200 |
| ru: realtime | HTTP(s) | `https://ru.<домен>/realtime/v1/websocket?apikey=<ANON_KEY>&vsn=1.0.0` | ожидаемые коды `101`, `400`, `426` (сервер ответил на upgrade) |
| ru: app напрямую | HTTP(s) — Keyword | `https://app.<домен>/probe/probe-256k.txt` | keyword как выше — путь РФ → КР без релея (для сравнения) |
| ru: TLS-сертификат | (галочка в любом HTTPS-мониторе) | — | «Certificate Expiry Notification», порог 14 дней |
| ru: соседний релей | TCP Port | `<IP второго релея>:443` | интервал 60 с |

На ru-хостах запрос к `ru.<домен>` с самого релея проходит через его же
HAProxy, то есть проверяет именно плечо релей → origin.

## Мониторы на origin

| Имя | Тип | Цель |
|---|---|---|
| app: web / 256 КБ / auth / rest | как на релее | `https://app.<домен>/…` |
| backup: WAL-G base backup | Push | интервал 26 ч; URL → `KUMA_PUSH_WALG` в `/etc/ethno/backup.env` |
| backup: pg_dump | Push | интервал 26 ч → `KUMA_PUSH_PGDUMP` |
| backup: restic | Push | интервал 26 ч → `KUMA_PUSH_RESTIC` |
| backup: архив WAL | Push | интервал 10 мин → `KUMA_PUSH_ARCHIVE` (`check-archive.sh` каждые 5 мин) |
| relay-1 / relay-2 | TCP Port | `<IP релея>:443` |
| диск | Push или Netdata | алерты при 70/85 % заполнения тома `volumes/db` |

Push-монитор сам становится DOWN, если скрипт не отчитался за интервал
(сервер выключен, таймер не сработал), и сразу DOWN при `status=down`.

## Внешние пробы из сетей РФ

Uptime Kuma на релее стоит в дата-центре и не видит мобильные сети. Раз
в неделю и при жалобах проверяйте `https://ru.<домен>/probe/probe-256k.txt`
через check-host.net (HTTP, узлы в РФ) или ping-admin.ru, а также с SIM-карт
МТС / МегаФон / Билайн / T2 (`probe-16kb.sh` или загрузка в браузере).

## Бизнес-алерт

Ежедневная сверка `ethnocount_daily_reconciliation` (pg_cron, 02:00 UTC,
`080_reconcile_schedule.sql`) пишет расхождения в `public.reconciliation_alerts`.
Проверяйте, что задание выполняется (после каждого восстановления и
обновления — обязательно):

```sql
select status, start_time, return_message from cron.job_run_details
 where jobid = (select jobid from cron.job where jobname = 'ethnocount_daily_reconciliation')
 order by start_time desc limit 5;
select * from public.reconciliation_alerts order by detected_at desc limit 20;
```
