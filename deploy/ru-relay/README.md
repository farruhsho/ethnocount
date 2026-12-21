# ru-relay — точка входа для пользователей в РФ

Зачем: соединения из сетей РФ к зарубежным хостингам (в том числе КР)
бывают «заморожены» после ~16 КБ. Вход через VPS в российской AS (Timeweb
Cloud, Yandex Cloud, Selectel) обходит деградацию маршрута. Это обычный
хостинг собственного сайта, а не средство обхода блокировок.

* **L4, без расшифровки**: HAProxy смотрит только SNI и пересылает TCP на
  origin:8443. Ключи TLS и данные есть только в КР.
* **PROXY v2**: origin видит реальный IP клиента (аудит, rate-limit GoTrue).
* **Не открытый прокси**: пропускаются только имена из `sni.lst`.
* Два релея у разных провайдеров, A-записи `ru.<домен>` на оба, TTL 300.

```sh
# Ubuntu 24.04, Docker CE + compose plugin
mkdir -p /opt/ethno-relay && cd /opt/ethno-relay
# скопировать сюда haproxy.cfg, sni.lst, docker-compose.yml, healthcheck.sh, .env.example
cp .env.example .env && nano .env sni.lst       # IP origin, свой домен
ufw allow 443/tcp && ufw allow <ssh-порт>/tcp && ufw enable
docker compose up -d
./healthcheck.sh ru.<домен>
```

На origin IP релея добавляется в `RELAY_IPS` (`.env`) и в правило
файрвола для порта 8443 — см. [docs/deploy/README.md](../../docs/deploy/README.md).

Логи (`docker logs ethno-relay`): IP клиента, SNI, байты, длительность.
Содержимое трафика релей не видит и не хранит.
