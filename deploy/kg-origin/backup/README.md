# Бэкапы origin (КР)

Три независимых слоя (infra.md §5.4). Цель: **RPO ≤ 5 мин, RTO ≤ 2–4 ч**.

| Слой | Скрипт / таймер | Когда (UTC / Бишкек) | Куда |
|---|---|---|---|
| WAL непрерывно (PITR) | `archive_command` в `db` (docker-compose.override.yml) | каждые ≤ 60 с | S3 №1 (`walg.yaml`), зеркало S3 №2 (rclone) |
| Base backup WAL-G | `walg-basebackup.sh` · `ethno-walg-basebackup.timer` | 20:30 / 02:30 | то же; 7 daily + воскресные 28 дн. + 1-е число 365 дн. |
| Логический дамп | `pgdump.sh` · `ethno-pgdump.timer` | 21:00 / 03:00 | `/var/backups/ethno/pgdump` (3 дня) → restic |
| Конфиги и секреты | `restic.sh` · `ethno-restic.timer` | 21:40 / 03:40 | все репозитории `/etc/ethno/restic-*.env` |
| Контроль | `check-archive.sh` · `ethno-backup-check.timer` | каждые 5 мин | push-монитор Uptime Kuma |

Шифрование: WAL-G — OpenPGP (`walg-pgp.asc`), дампы — `age` (на сервере
только **публичный** ключ), restic — пароль репозитория. Офлайн-копию ключа
WAL-G с паролем, приватного ключа age и паролей restic хранит владелец
(сейф и/или зашифрованная флешка). Без них бэкапы бесполезны.

## Установка

```sh
apt install -y jq age restic rclone curl
install -d -m 700 /etc/ethno /etc/ethno/walg
install -d -m 700 /var/backups/ethno/pgdump
cp backup/ethno-backup.env.example /etc/ethno/backup.env            # заполнить
cp backup/restic-repo.env.example  /etc/ethno/restic-1.env          # и restic-2.env
cp backup/walg.yaml.example        /etc/ethno/walg/walg.yaml        # заполнить
# ключ WAL-G (на сервере, с паролем) и получатели age:
gpg --batch --passphrase '<пароль>' --quick-gen-key ethno-walg rsa4096 sign,encr never
gpg --batch --pinentry-mode loopback --passphrase '<пароль>' \
    --armor --export-secret-keys ethno-walg > /etc/ethno/walg/walg-pgp.asc
echo 'age1…публичный ключ владельца…' > /etc/ethno/age-recipients.txt
openssl rand -base64 32 > /etc/ethno/restic-1.pass   # и restic-2.pass
chown -R 100:101 /etc/ethno/walg && chmod 640 /etc/ethno/walg/*   # postgres в контейнере
chmod 600 /etc/ethno/*.env /etc/ethno/*.pass
cp backup/systemd/ethno-* /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now ethno-walg-basebackup.timer ethno-pgdump.timer \
                       ethno-restic.timer ethno-backup-check.timer
systemctl start ethno-walg-basebackup.service   # первый base backup сразу
```

Без systemd — `cron.example`.

## Восстановление на момент времени (PITR)

Выполняется на **staging** (restore-drill ежемесячно) или на новом сервере.

```sh
cd /opt/supabase/docker
docker compose stop                       # все сервисы
mv volumes/db/data volumes/db/data.broken # не удалять до конца проверки
install -d -o 100 -g 101 -m 700 volumes/db/data
# base backup → пустой PGDATA (контейнер db с теми же томами, без запуска postgres)
docker compose run --rm --no-deps --entrypoint sh -u postgres db -c \
  'wal-g --config /etc/wal-g/walg.yaml backup-fetch /var/lib/postgresql/data LATEST'
# параметры восстановления
docker compose run --rm --no-deps --entrypoint sh -u postgres db -c '
  touch /var/lib/postgresql/data/recovery.signal
  cat >> /var/lib/postgresql/data/postgresql.auto.conf <<CONF
restore_command = '"'"'wal-g --config /etc/wal-g/walg.yaml wal-fetch %f %p'"'"'
recovery_target_time = '"'"'2026-12-21 09:15:00+06'"'"'
recovery_target_action = '"'"'promote'"'"'
CONF'
docker compose up -d db && docker compose logs -f db   # ждать "database system is ready"
# убрать recovery_target_* и restore_command из postgresql.auto.conf, затем:
docker compose up -d
```

`LATEST` заменить на имя бэкапа (`wal-g backup-list`), предшествующего
целевому моменту. Без `recovery_target_time` — восстановление до последнего
заархивированного сегмента.

## Восстановление из логического дампа

Ключ age нужен только здесь (на машине администратора):

```sh
age -d -i ethno-backup.key postgres.dump.age > postgres.dump
pg_restore --list postgres.dump | less                 # что внутри
pg_restore -h 127.0.0.1 -U supabase_admin -d postgres \
  --no-owner --schema=public --table=transfers --data-only postgres.dump
```

## Проверка восстановления (обязательно для финансов)

После любого восстановления, до открытия доступа пользователям:

1. `select private.run_reconciliation();` — сверка без расхождений.
2. Сравнить с `checksums.tsv` того же дня (`pgdump.sh` сохраняет суммы
   `account_balances` по валютам, число переводов по статусам и `auth.users`).
3. Выборочно 20 последних переводов, `\dp public.*` (RLS и гранты).
