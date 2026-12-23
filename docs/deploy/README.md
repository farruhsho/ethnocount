# EthnoLogistics: развёртывание в Кыргызстане (runbook)

Пошаговая инструкция: аренда сервера в КР, DNS, установка self-hosted
Supabase, перенос из облака Supabase, RU-релеи, бэкапы, мониторинг,
проверка и запуск. Файлы конфигурации лежат в [`deploy/`](../../deploy/).
Обоснование архитектуры и источники собраны в разделе «Источники» в конце.

```
 Пользователи РФ ──► ru.<домен> ──► RU-релей ×2 (HAProxy L4, TLS не расшифровывается)
                                        │ TCP → origin:8443 + PROXY v2
 УЗ/КЗ/КГ/ТУР/ОАЭ/КНР ──► app.<домен> :443 ──┐  │
                                             ▼  ▼
              ORIGIN, Бишкек (Tier III): Caddy ── / → Flutter web (без Google CDN)
                                                └─ /rest /auth /realtime /storage /functions → kong:8000
                                         Supabase (docker compose) · Postgres + WAL-G
                                         бэкапы → S3 №1 (КЗ) + S3 №2 (вне СНГ)
```

Все команды выполняются от root на Ubuntu 24.04 LTS, если не сказано иное.
Время на серверах — UTC (Бишкек = UTC+6).

---

## 0. Решения до начала работ

- [ ] Юрист дал письменное заключение по персональным данным (152-ФЗ для
      клиентов в РФ, законы КР/РК/УЗ). От этого зависит, можно ли хранить
      всё в КР (infra.md §3).
- [ ] Домен в нейтральной зоне (`.com`, `.app`, `.kg`) оформлен на компанию.
      Хосты: `app.<домен>` (origin), `ru.<домен>` (через RU-релеи),
      `dl.<домен>` (дистрибутивы).
- [ ] Два независимых DNS-провайдера (primary + secondary NS). **Не
      Cloudflare proxy**: в РФ он деградирует. DNS-only у Cloudflare
      допустим, но лучше другой провайдер.
- [ ] Юрлицо для аренды в КР и для RU-релеев (российские хостеры требуют
      идентификации клиента).
- [ ] Решено, нужна ли саморегистрация. По умолчанию **нет**: пользователей
      создаёт администратор (edge function `admin-create-user`).

---

## 1. Аренда сервера в КР

### Основной вариант — «Дататайм» (Datatime), Бишкек

ЦОД заявлен как Tier III: два ввода 6 кВ, ДГУ 2 × 1 МВт (12 ч), ИБП,
охлаждение N+1, аплинки ЭлКат / Акнет / SkyNet (datatime.kg). Для зимних
ограничений электроэнергии в КР это принципиально: сервер в офисе ляжет.

Запросить коммерческое предложение (info@datatime.kg). Цены на сайте —
ориентир, не оферта.

| Роль | Конфигурация | Ориентир (12.2026) |
|---|---|---|
| **prod origin** | VPS 4 vCPU / 16 GB RAM / 200 GB NVMe + 1 IPv4 | ≈ 15 250 сом/мес |
| staging (restore-drill, тест обновлений) | VPS 2 vCPU / 4–8 GB / 60 GB | ≈ 5 150 сом/мес |

Попросить у ЦОД: статический IPv4, PTR-запись, доступ к консоли (KVM/VNC)
при потере SSH, снапшоты VPS (дополнительно к нашим бэкапам), SLA по
каналу. Уточнить, через какой апстрим идёт внешний трафик: с 2025 года
международный транзит КР идёт через одного оператора (ЭлКат).

### Альтернативы

* **Colocation своей 1U** в том же «Дататайм» ($65/мес за 1U + канал):
  дешевле в месяц, но нужен capex, а отказ железа означает простой до
  замены. Только вместе с резервным узлом.
* **Prohost.kg** (colocation, от 4 000 сом/мес за юнит), **NSP** (colocation,
  хостинг) — для второго узла в КР; транзит всё равно через ЭлКат.
* **VDSka (КР)** — недорогие VPS до 4 GB RAM: мало для prod, подходит под
  staging или мониторинг.
* **Резервный узел (DR) в Алматы, КЗ** — другая страна и другой внешний
  транзит, ~240 км. Рекомендуется на фазе 2 (WAL-реплика, RTO 2–4 ч).

### RU-релеи (2 шт.)

VPS 1–2 vCPU / 1–2 GB / 15–20 GB у **разных** российских провайдеров
(Timeweb Cloud, Yandex Cloud, Selectel), ~1 000–4 000 ₽/мес за оба. По
публичным замерам ноября 2026 года у Timeweb и Yandex Cloud соединения из
мобильных сетей не «замораживались». Выбор провайдера всё равно
подтвердите замером (шаг 6.4).

### Офсайт-хранилища для бэкапов

S3-совместимое хранилище №1 — в Казахстане (PS Cloud, Hoster.kz и др.).
№2 — вне СНГ (Backblaze B2 S3, Hetzner Object Storage). Сначала проверьте,
что оно доступно из КР.

---

## 2. Базовая настройка серверов (origin, staging, релеи)

```sh
adduser ops && usermod -aG sudo ops            # вход только этим пользователем
# SSH: только ключи, нестандартный порт
sed -i 's/^#\?PasswordAuthentication .*/PasswordAuthentication no/; s/^#\?PermitRootLogin .*/PermitRootLogin no/; s/^#\?Port .*/Port 2222/' /etc/ssh/sshd_config
systemctl restart ssh
apt update && apt -y full-upgrade
apt -y install unattended-upgrades fail2ban ufw chrony jq curl git
dpkg-reconfigure -plow unattended-upgrades
timedatectl set-timezone UTC
# Docker CE + compose plugin (>= 2.24.4) — https://docs.docker.com/engine/install/ubuntu/
```

Файрвол origin. **Docker публикует порты в обход ufw**, поэтому всё
внутреннее в compose привязано к `127.0.0.1` (это делает
`docker-compose.override.yml`). ufw закрывает остальное:

```sh
ufw default deny incoming
ufw allow 2222/tcp
ufw allow 80/tcp
ufw allow 443/tcp
ufw allow from <IP relay-1> to any port 8443 proto tcp
ufw allow from <IP relay-2> to any port 8443 proto tcp
ufw enable
```

Поскольку Docker обходит ufw, порт 8443 из контейнера Caddy дополнительно
защищён на уровне Caddy (`proxy_protocol { allow <релеи>; fallback_policy reject }`).
Чтобы правило работало и на уровне ядра, добавьте его в цепочку
`DOCKER-USER`:

```sh
iptables -I DOCKER-USER -p tcp --dport 8443 -j DROP
iptables -I DOCKER-USER -p tcp --dport 8443 -s <IP relay-1> -j ACCEPT
iptables -I DOCKER-USER -p tcp --dport 8443 -s <IP relay-2> -j ACCEPT
apt -y install iptables-persistent && netfilter-persistent save
```

---

## 3. DNS

| Запись | Значение | TTL |
|---|---|---|
| `app.<домен>` A | IP origin | 300 |
| `ru.<домен>` A | IP relay-1, IP relay-2 (две записи) | 300 |
| `dl.<домен>` A | IP origin (или GeoDNS: РФ → релеи, остальные → origin) | 300 |
| CAA `<домен>` | `0 issue "letsencrypt.org"` | 3600 |

TTL 300 нужен для быстрого переключения при отказе релея или origin.
Если DNS-провайдер умеет GeoDNS, можно обойтись одним именем
(`app.<домен>`: РФ → релеи, остальные → origin). Сертификат при этом не
меняется.

Для ACME DNS-01 создайте у DNS-провайдера API-токен с правом менять
TXT-записи зоны. Он понадобится в `.env` (`ACME_DNS_TOKEN`).

---

## 4. Установка Supabase на origin (сначала на staging)

### 4.1 Официальный docker compose, закреплённый коммит

Используем официальный каталог `docker/` из репозитория supabase/supabase
**на конкретном коммите** (не `master`): обновления — только осознанно
(раздел 11). Проверенный коммит: `9a003b4ac08434d9b2cdce9d024ebf3785f653ca`
(образы от 2026-12-21: Postgres `supabase/postgres:17.6.1.136`, GoTrue v2.200.0,
шлюз Envoy с алиасом `kong`).

```sh
mkdir -p /opt/supabase && cd /opt/supabase
git clone --filter=blob:none --no-checkout https://github.com/supabase/supabase.git src
cd src && git sparse-checkout set --cone docker \
  && git checkout 9a003b4ac08434d9b2cdce9d024ebf3785f653ca && cd ..
cp -a src/docker /opt/supabase/docker
cd /opt/supabase/docker
cp .env.example .env && chmod 600 .env
sh utils/generate-keys.sh --update-env
sh utils/add-new-auth-keys.sh --update-env
```

### 4.2 Надстройка EthnoLogistics

```sh
# из репозитория приложения (git clone или scp)
cp -a <репозиторий>/deploy/kg-origin /opt/supabase/docker/ethno
cp /opt/supabase/docker/ethno/docker-compose.override.yml /opt/supabase/docker/
cat /opt/supabase/docker/ethno/.env.example   # что добавить и изменить в .env
nano /opt/supabase/docker/.env
```

В `.env` обязательно:

* `SUPABASE_PUBLIC_URL`, `API_EXTERNAL_URL=https://app.<домен>/auth/v1`,
  `SITE_URL=https://app.<домен>`, иначе письма сброса пароля поведут на localhost;
* `ADDITIONAL_REDIRECT_URLS=https://ru.<домен>`;
* **`DISABLE_SIGNUP=true`** — публичная регистрация выключена;
* `SMTP_*` — провайдер, доставляющий на mail.ru, yandex и gmail (Yandex 360,
  Unisender, Postmark);
* `DASHBOARD_PASSWORD` — длинный, без спецсимволов (ограничение Studio);
* `COMPOSE_FILE=docker-compose.yml:docker-compose.override.yml`;
* блок `ETHNO_*`, `ACME_*`, `RELAY_IPS` из `ethno/.env.example`.

Проверка и запуск:

```sh
mkdir -p /srv/ethno/web /srv/ethno/dl /srv/ethno/probe   # web заменится symlink-ом (раздел 5)
install -d -m 700 /etc/ethno /etc/ethno/walg    # конфиг WAL-G — раздел 8
docker compose config >/dev/null                 # синтаксис и переменные
docker compose build db caddy
docker compose up -d
docker compose ps                                # все healthy
ss -ltnp | grep -E ':(5432|6543|8000|3000)\b'    # только 127.0.0.1
```

Studio — только через SSH-туннель:
`ssh -p 2222 -L 8000:127.0.0.1:8000 ops@<origin>` → `http://localhost:8000`
(basic auth `DASHBOARD_USERNAME`/`DASHBOARD_PASSWORD`).

### 4.3 Что сделано в надстройке

* шлюз (`api-gw`, алиасы `kong`/`envoy`) и Supavisor — только `127.0.0.1`;
* `db` собран из `ethno/db/Dockerfile`: тот же `supabase/postgres` +
  WAL-G, `archive_mode=on`, `archive_timeout=60`;
* `caddy` из `ethno/caddy/Dockerfile` (DNS-плагин): TLS Let's Encrypt
  через DNS-01, same-origin маршрутизация, заголовки безопасности и
  кэширования, `:8443` с PROXY v2 только от релеев.

---

## 5. Выкладка веба

Сборка: `.github/workflows/web.yml` (артефакт `web.zip`) или вручную по
[deploy/web/README.md](../../deploy/web/README.md):

```sh
flutter build web --release --no-web-resources-cdn --pwa-strategy=none --csp \
  --dart-define=SUPABASE_URL=same-origin --dart-define=SUPABASE_ANON_KEY=<ANON_KEY из .env>
bash deploy/web/postbuild.sh build/web
```

На origin — атомарная замена каталога:

```sh
cd /srv/ethno
rel=web-releases/$(date -u +%Y%m%d%H%M%S)
mkdir -p "$rel" && unzip -q /tmp/web.zip -d "$rel"
ln -sfn "$rel" web.next && mv -T web.next web          # относительный symlink, атомарно
ls -dt web-releases/* | tail -n +6 | xargs -r rm -rf    # хранить 5 сборок
```

Откат — тот же `ln -sfn web-releases/<прошлая> web.next && mv -T web.next web`.
В контейнер Caddy смонтирован весь `/srv/ethno`, поэтому новая сборка видна
сразу, без перезапуска.

Перед первой выкладкой: `mkdir -p /srv/ethno/web-releases && rmdir /srv/ethno/web`
(вместо каталога из шага 4.2 будет symlink). Открытые вкладки увидят
баннер «Доступна новая версия» в течение 10 минут или при возврате на
вкладку.

`SUPABASE_URL=same-origin`: веб берёт адрес сервера из адреса страницы, поэтому
одна сборка работает и на `app.<домен>`, и на `ru.<домен>`.

Desktop/Android собираются с несколькими адресами, клиент при старте
проверяет `/auth/v1/health` (таймаут 3 с) и выбирает первый живой:

```
--dart-define=SUPABASE_URLS=https://ru.<домен>,https://app.<домен>
--dart-define=SUPABASE_ANON_KEY=<ANON_KEY>
```

Для клиентов в РФ первым ставьте `ru.`, для остальных — `app.`. Сессия
сохраняется при переключении адреса.

---

## 6. RU-релеи

### 6.1 Установка (на каждом релее)

По [deploy/ru-relay/README.md](../../deploy/ru-relay/README.md):
`haproxy.cfg` (L4, SNI из `sni.lst`, `send-proxy-v2`, `timeout tunnel 1h`
для WebSocket), `docker compose up -d`.

### 6.2 На origin

IP релеев добавить в `RELAY_IPS` (`.env`), в ufw и `DOCKER-USER` (раздел 2),
затем `docker compose up -d caddy`.

### 6.3 Проверка

```sh
# на релее
./healthcheck.sh ru.<домен>
# в логах GoTrue/аудите на origin должен быть реальный IP клиента, а не IP релея
docker logs supabase-auth 2>&1 | tail -5
```

### 6.4 Замер плеча РФ → КР (обязательно до запуска)

Главный технический риск: деградация (ТСПУ) на транзите релей → КР.

```sh
# origin: файл-проба 256 КБ
/opt/supabase/docker/ethno/monitoring/make-probe-file.sh /srv/ethno/probe
# с каждого релея: 50 загрузок в разное время суток
./probe-16kb.sh https://ru.<домен>/probe/probe-256k.txt 50 | tee probe-$(date +%F-%H).log
# WebSocket 30 минут: войти в веб-приложение через ru.<домен> и оставить
# открытым «Обзор» — балансы должны обновляться в реальном времени.
```

Плюс замер с SIM-карт МТС / МегаФон / Билайн / T2 и домашнего интернета
(загрузка `https://ru.<домен>/probe/probe-256k.txt` в браузере, полный
вход в приложение). Если есть обрывы — раздел 13.

---

## 7. Миграция данных из облака Supabase

Официальный runbook: «Restore a Platform Project to Self-Hosted»
(supabase.com/docs/guides/self-hosting/restore-from-platform). Сначала
весь цикл на **staging**, со сверкой. Затем окно на prod (2–4 ч,
выходные).

### 7.1 Подготовка

1. Убедиться, что облачный проект не на паузе, узнать версию:
   `select version();`. Self-hosted по умолчанию работает на PG17. Для PG15
   есть `docker-compose.pg15.yml`.
2. Проверить, какие миграции применены в облаке (журнал
   `supabase_migrations.schema_migrations` или наличие ключевых функций
   и guard-ов из 067–099). Недостающие применить **по одной, по номерам**
   из `supabase/migrations/`, до дампа.
   **Не прогонять папку миграций целиком** на новой базе: перенос идёт
   дампом. Файлы `part1_tables.sql`, `part2_rls.sql`, `part3_functions.sql`
   вынесены в `supabase/_legacy_bootstrap/`. Это устаревшая первичная
   инициализация, на перенос **не применять**.
3. Список расширений облака: `select extname, extversion from pg_extension;`.
4. Объявить окно, остановить работу пользователей. Облако — read-only:
   отозвать ключи клиентов или включить maintenance в приложении.

### 7.2 Дамп (Supabase CLI на машине администратора)

```sh
DB_URL='postgresql://postgres.<ref>:<пароль>@aws-0-<регион>.pooler.supabase.com:5432/postgres'
supabase db dump --db-url "$DB_URL" -f roles.sql --role-only
supabase db dump --db-url "$DB_URL" -f schema.sql
supabase db dump --db-url "$DB_URL" -f data.sql --use-copy --data-only \
  -x "storage.buckets_vectors" -x "storage.vector_indexes" -x "storage.buckets_analytics"
```

Сырой `pg_dump` не использовать: он тянет внутренности Supabase и даёт
ошибки прав.

### 7.3 Восстановление на self-hosted

```sh
scp -P 2222 roles.sql schema.sql data.sql ops@<origin>:/tmp/
# на origin
cd /opt/supabase/docker
docker compose stop auth rest realtime storage functions   # db и шлюз работают
PSQL='docker exec -i supabase-db psql -X -h /var/run/postgresql -U supabase_admin -d postgres'
$PSQL -c "create extension if not exists pg_cron; create extension if not exists pg_net;"
# + остальные расширения из списка облака
{
  echo 'BEGIN;'
  cat /tmp/roles.sql
  cat /tmp/schema.sql
  echo 'SET session_replication_role = replica;'
  cat /tmp/data.sql
  echo 'COMMIT;'
} | $PSQL -v ON_ERROR_STOP=1
docker compose up -d
```

### 7.4 Что не переносится автоматически

* **pg_cron**: схема `cron` в дамп не входит. Пересоздать задание сверки
  (как в `supabase/migrations/080_reconcile_schedule.sql`):

  ```sql
  select cron.schedule('ethnocount_daily_reconciliation', '0 2 * * *',
                       $$ SELECT private.run_reconciliation(); $$);
  select jobname, schedule, command from cron.job;
  ```
* **Edge functions** (`supabase/functions/`):

  ```sh
  cp -a <репозиторий>/supabase/functions/_shared \
        <репозиторий>/supabase/functions/admin-* \
        /opt/supabase/docker/volumes/functions/
  docker compose restart functions
  ```
  Функции импортируют `@supabase/supabase-js` с `esm.sh`. При первом запуске
  нужен доступ в интернет, дальше модули лежат в томе `deno-cache`.
  Рекомендуется перейти на `npm:@supabase/supabase-js@<версия>` и сузить
  CORS в `_shared/cors.ts` до `https://app.<домен>`, `https://ru.<домен>`.
  `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`, `SUPABASE_ANON_KEY` функции
  получают из официального compose.
* **Секреты**: Telegram-токен лежит в `private` (через `private.get_secret`) и
  переносится с данными. Проверьте его. Vault-секреты пересоздайте вручную.
* **Пароли ролей с LOGIN** (если такие заводились) теряются: `ALTER ROLE … PASSWORD`.
* **SMTP** настраивается в `.env` (раздел 4.2).

### 7.5 Сессии и ключи

Пользователи и хэши паролей переносятся (`auth.users`). JWT-секрет новый,
поэтому старые токены недействительны:

```sql
delete from auth.sessions;
delete from auth.refresh_tokens;
```

Все пользователи входят заново со своими паролями.

### 7.6 Сверка до/после (обязательно)

Выполнить в облаке **до** дампа и на self-hosted **после** восстановления,
сравнить построчно:

```sql
-- число строк во всех таблицах public
select relname, n_live_tup from pg_stat_user_tables where schemaname = 'public' order by 1;
-- точные числа по деньгам
select currency, round(sum(balance)::numeric, 2) from public.account_balances group by 1 order by 1;
select status, count(*) from public.transfers group by 1 order by 1;
select count(*) from auth.users;
select private.run_reconciliation();
```

Затем: `\dp public.*` (RLS и гранты), выборочно 20 последних переводов в
интерфейсе, вход бухгалтером, тестовый перевод в тестовом филиале.

### 7.7 Переключение клиентов

1. Веб: выложить сборку (раздел 5). Он сразу работает на `app.` и `ru.`.
2. Desktop/Android: выпустить сборки с `SUPABASE_URLS` и новым ключом,
   опубликовать на `dl.<домен>`.
3. Облачный проект держать read-only 30 дней как точку отката, затем
   удалить.

---

## 8. Бэкапы

Установка и восстановление: [deploy/kg-origin/backup/README.md](../../deploy/kg-origin/backup/README.md).

* WAL-G: непрерывный архив WAL (RPO ≤ 1–5 мин), base backup ежедневно в
  02:30 по Бишкеку, хранение 7 daily + 4 weekly + 12 monthly, шифрование
  OpenPGP, зеркало во второе хранилище;
* `pg_dump` всей базы и ролей в 03:00, шифрование `age` (приватный ключ
  только офлайн у владельца), контрольные суммы балансов рядом с дампом;
* `restic`: `.env`, override, `ethno/`, `/etc/ethno`, edge functions,
  Storage, дампы — в два репозитория;
* `check-archive.sh` каждые 5 минут → push-монитор Uptime Kuma.

**Первый restore-drill — на staging до переноса prod-данных.** Далее
ежемесячно: восстановление на момент T, `private.run_reconciliation()`,
сверка с `checksums.tsv` того же дня.

---

## 9. Мониторинг

[deploy/kg-origin/monitoring/README.md](../../deploy/kg-origin/monitoring/README.md):
Uptime Kuma на каждом релее (вид из РФ) и на origin. Главная проверка —
**загрузка файла 256 КБ целиком** через `ru.<домен>`: она ловит
«заморозку 16 КБ», которую обычный HTTP 200 не видит. Также проверяются
health Auth/REST/Realtime, сертификаты и push-мониторы бэкапов.
Уведомления: Telegram + e-mail, SMS как резерв.

Метрики (по желанию): `node_exporter` + `postgres_exporter` → Prometheus +
Grafana или Netdata. Алерты: диск 70/85 %, лаг архива WAL, возраст base
backup > 26 ч, сертификат < 14 дней, рестарты контейнеров.

---

## 10. Безопасность

* Публичная регистрация выключена: `DISABLE_SIGNUP=true`, затем
  `docker compose up -d auth`. Проверка:
  `curl -s -X POST https://app.<домен>/auth/v1/signup -H "apikey: <ANON_KEY>" -H 'content-type: application/json' -d '{"email":"x@example.com","password":"xxxxxxxx"}'`
  → ответ `Signups not allowed`.
* Анонимные пользователи, телефон, OAuth — выключены (`.env`).
* Studio, Postgres, Supavisor, шлюз снаружи недоступны. Проверка с
  внешней машины: `nmap -Pn -p 22,80,443,3000,5432,6543,8000,8443 <IP origin>`
  → открыты только SSH, 80, 443 (8443 — только с IP релеев).
* CSP, HSTS, `X-Frame-Options`, `nosniff`, `Referrer-Policy` — Caddyfile.
  Проверка: securityheaders.com, SSL Labs (ожидается A/A+).
* `service_role`/`SUPABASE_SECRET_KEY` никогда не попадают в клиентские
  сборки (`DART_DEFINES` содержит только anon/publishable).

### Ротация ключей

Плановая — раз в год. Внеплановая — при утечке или увольнении
администратора.

1. Бэкап (`systemctl start ethno-walg-basebackup ethno-restic`).
2. Новые ключи: `sh utils/generate-keys.sh --update-env` (JWT-секрет,
   ANON/SERVICE_ROLE) и `sh utils/add-new-auth-keys.sh --update-env`
   (publishable/secret, JWKS). Сохранить старый `.env` для отката.
3. `docker compose up -d --force-recreate` — все сервисы получают новые ключи.
4. `delete from auth.sessions; delete from auth.refresh_tokens;` — все
   входят заново.
5. Пересобрать и выложить веб (`DART_DEFINES` с новым ANON_KEY), выпустить
   desktop/Android. Старые клиентские сборки перестанут работать: план
   выпуска нужно согласовать заранее.
6. Отдельно, по своему графику: пароль Studio (`DASHBOARD_PASSWORD`),
   токен DNS (`ACME_DNS_TOKEN`), ключи S3, пароли restic. Ключ WAL-G при
   смене: старый ключ хранить, пока живы зашифрованные им бэкапы.

---

## 11. Обновления

Self-hosted Supabase примерно раз в месяц публикует снапшот версий образов
(`docker/versions.md`, `CHANGELOG.md`).

1. Прочитать changelog. Обновить коммит в разделе 4.1 и
   `ETHNO_SUPABASE_POSTGRES_IMAGE` (= `services.db.image` нового
   `docker-compose.yml`).
2. Staging: `sh update.sh --dry-run`, `sh update.sh`, `docker compose build db`,
   `sh run.sh pull && sh run.sh recreate`.
3. Smoke-тест: вход, тестовый перевод в тестовом филиале, realtime,
   `private.run_reconciliation()`.
4. Prod — в окно (вс 02:00–04:00 по Бишкеку), после свежего бэкапа.

Теги образов всегда закреплены, `latest` не используется.

---

## 12. Чек-лист перед запуском

- [ ] Заключение юриста по ПДн получено
- [ ] `.env` без плейсхолдеров, ключи сгенерированы, офлайн-копия ключей
      (WAL-G + пароль, age, restic) у владельца
- [ ] `nmap` снаружи: открыты только SSH, 80, 443, 8443 (с IP релеев)
- [ ] PROXY v2: в логах GoTrue и аудите — реальные IP клиентов из РФ
- [ ] SSL Labs A/A+, HSTS, автопродление DNS-01 проверено
      (`docker logs ethno-caddy | grep -i renew`)
- [ ] Веб собран с `--no-web-resources-cdn`, шрифты в бандле. В DevTools →
      Network **ни одного** запроса к `*.gstatic.com`, `*.googleapis.com`
- [ ] Замеры из РФ (3+ оператора, мобильный и домашний): загрузка веба,
      проба 256 КБ, WebSocket 30 минут без «заморозки»
- [ ] Замеры из УЗ, КЗ, Турции, ОАЭ, КНР (коллеги, check-host)
- [ ] WAL-G архивирует (лаг < 5 мин), base backup есть в обоих
      хранилищах, restore-drill пройден со сверкой балансов
- [ ] `ethnocount_daily_reconciliation` запланирован и выполняется
- [ ] SMTP: письмо сброса пароля доходит на mail.ru, yandex, gmail и ведёт
      на `app.<домен>`
- [ ] Саморегистрация выключена (`Signups not allowed`)
- [ ] Миграции 067–099 присутствуют в схеме, `part*.sql` не применялись
- [ ] Uptime Kuma на релеях и origin, тестовый «отказ» дошёл в Telegram и
      на почту
- [ ] Runbook проверен на staging: «origin упал», «релей заблокирован»,
      «восстановление из бэкапа», «ротация ключей»
- [ ] Облачный проект read-only, план отката записан

---

## 13. Что делать при блокировках и деградации в РФ

**Симптомы:** веб «висит» на загрузке (лоадер показывает «Медленное
соединение…»), в приложении «Нет соединения с сервером», балансы не
обновляются, монитор «ru: 256 КБ целиком» — DOWN.

1. **Определить плечо.** Uptime Kuma на релее: если `ru:` DOWN, а
   `app:` на origin UP — проблема между релеем и КР или на релее. Если
   проба с внешних RU-точек (check-host) до релея проходит, а релей → КР
   нет — деградация транзита.
2. **Отказал или заблокирован один релей.** Удалить его A-запись из
   `ru.<домен>` (TTL 300 — переключение за ~5 минут), поднять новый
   релей у другого провайдера (раздел 6, ~30 минут), добавить его IP в
   `RELAY_IPS`, ufw и `DOCKER-USER`.
3. **Деградирует плечо релей → КР.**
   * запросить у «Дататайм» адрес из другого блока или другого апстрима
     (шанс небольшой: внешний транзит КР идёт через ЭлКат);
   * поднять site-to-site туннель WireGuard релей ↔ origin (HAProxy шлёт
     трафик в туннель) и подать адреса на исключение как корпоративную
     сеть. Порядок и адрес подачи заявки сначала проверить у юриста;
   * перенести основной узел для РФ-сегмента в РФ (вариант B из infra.md
     §3.6, решение владельца и юриста).
4. **Мобильный интернет в режиме «белых списков»** (точечно по регионам).
   Внутренний сервис в список не попадёт: на мобильном не работает
   ничего, включая релей. Только Wi-Fi или проводной интернет. Сообщите
   бухгалтерам заранее.
5. **Клиенты desktop/Android** сами переключаются между `ru.` и `app.`
   (health-probe при старте). Если оба недоступны, приложение показывает
   «Нет соединения с сервером» и «Повторить». Денежные операции без связи
   недоступны: это норма, не дефект.
6. **Не использовать** Cloudflare proxy, публичные VPN и «обходы» для
   пользователей. Это ломает работу в РФ и создаёт юридические риски.

**Отказ origin:** восстановление на резервном узле (staging в КР или
standby в Алматы) из WAL-G (раздел 8, PITR), затем DNS `app.` → новый
IP и `ORIGIN_ADDR` на релеях. Цель RTO — 2–4 часа.

---

## Источники

- Supabase self-hosting (Docker): https://supabase.com/docs/guides/self-hosting/docker
- Перенос облачного проекта: https://supabase.com/docs/guides/self-hosting/restore-from-platform
- WAL-G в Supabase: https://supabase.com/blog/continuous-postgresql-backup-walg ;
  потребление ресурсов: https://www.github.com/supabase/supabase/discussions/26159
- pgBackRest без сопровождения (почему WAL-G): https://dev.to/jtorchia/pgbackrest-is-unmaintained-what-im-doing-with-my-postgres-backups-in-production-now-59ei
- Flutter web: инициализация https://docs.flutter.dev/platform-integration/web/initialization ;
  устаревание service worker https://groups.google.com/g/flutter-announce/c/0Vv-j_TyrdI
- «Заморозка 16 КБ» и блокировки хостингов в РФ:
  https://blog.cloudflare.com/russian-internet-users-are-unable-to-access-the-open-internet/ ;
  https://kod.ru/mts-hostingi-16-kb ; https://www.securitylab.ru/news/584969.php ;
  https://www.mentoday.ru/technics/news/11-11-2026/saity-zagrujayutsya-napolovinu-v-rossii-nachalas-blokirovka-zarubejnyh-hostingov-celymi-podsetyami/ ;
  https://publish.obsidian.md/zapretwiki/DPI/vps-full-ip-block-tspu-november-2026
- Cloudflare в РФ: https://heise.de/-10012537 ; https://therecord.media/cloudflare-russia-restricting-access-crackdown
- QUIC в РФ: https://www.petsymposium.org/foci/2026/foci-2026-0010.php
- Белые списки мобильного интернета: https://news.mail.ru/society/70273671/ ; https://rozetked.me/articles/43447
- Блокировки supabase.co (ОАЭ, Индия): https://supabase.com/blog/navigating-regional-network-blocks ;
  https://status.supabase.com/incidents/spyxwjqn7d2f ;
  https://www.techcrunch.com/2026/02/27/india-disrupts-access-to-popular-developer-platform-supabase-with-blocking-order/
- Корпоративные сети и белый список ЦМУ ССОП: https://www.securitylab.ru/analytics/558483.php ;
  https://3dnews.ru/1121422/roskomnadzor-vklyuchil-v-beliy-spisok-75-tis-ipadresov-s-inostrannimi-protokolami-shifrovaniya
- Дататайм: https://datatime.kg ; https://www.rackcorp.com/network/datacenters/kyrgyzstan/ ;
  https://economist.kg/biznes/2024/06/11/v-kyrghyzstanie-otkryli-piervyi-kommierchieskii-tsientr-obrabotki-dannykh/
- ЭлКат и транзит КР: https://elcat.kg/en/corporative-clients/ ;
  https://economist.kg/vlast/2026/11/20/elkat-stal-edinstvennym-operatorom-mezhdunarodnogo-internet-trafika-v-kyrgyzstane/
- Prohost: https://www.whtop.com/plans/prohost.kg/165321 ; VDSka КР: https://www.pq.hosting/vps-vds/kyrgyzstan
- Энергетика КР зимой: https://24.kg/article/potreblenie-bet-rekordy-transformatory-goryat-limity-na-svet-ne-snimut
- VPS в РФ (цены): https://tproger.ru/articles/oblachnye-servery-v-rossii-sravnivaem-provajderov-na-odinakovoj ;
  https://www.whtop.com/plans/timeweb.com/140383
- VPS в КЗ: https://vc.ru/top-raiting/2628053-luchshie-vds-dlya-arendy-servera-v-kazahstane
- ПДн (для юриста): https://www.consultant.ru/document/cons_doc_LAW_490308/ ;
  https://www.icnl.org/post/news/kyrgyzstans-digital-code-understanding-and-complying-with-personal-data-provisions ;
  https://astanahub.com/ru/blog/server-v-kazakhstane-gde-khraniatsia-rezervnye-kopii-i-zhurnaly ;
  https://www.spot.uz/ru/2026/08/04/personal-data-abroad/

Цены и состояние блокировок — на декабрь 2026 года. Перед закупкой и
запуском перепроверьте их.
