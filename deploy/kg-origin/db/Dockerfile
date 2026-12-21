# Образ Postgres Supabase + WAL-G (непрерывный архив WAL и base backup, PITR).
#
# Официальный supabase/postgres собран на Alpine (musl), а релизные бинарники
# WAL-G слинкованы с glibc, поэтому WAL-G собирается из исходников без cgo:
# сжатие lz4/zstd и шифрование OpenPGP работают на чистом Go (libsodium/brotli
# требуют cgo и здесь не нужны).
#
# SUPABASE_POSTGRES_IMAGE должен совпадать с `services.db.image` закреплённого
# релиза supabase/docker (см. docs/deploy/README.md, «Обновления»).
ARG SUPABASE_POSTGRES_IMAGE=supabase/postgres:17.6.1.136
ARG GO_IMAGE=golang:1.27.5-alpine

FROM ${GO_IMAGE} AS walg
ARG WALG_VERSION=v3.0.10
RUN apk add --no-cache git
RUN git clone --depth 1 --branch "${WALG_VERSION}" https://github.com/wal-g/wal-g.git /src
WORKDIR /src
RUN CGO_ENABLED=0 go build -trimpath \
      -tags "disable_grpc_modules grpcnotrace" \
      -ldflags "-s -w -X github.com/wal-g/wal-g/cmd/pg.walgVersion=${WALG_VERSION}" \
      -o /out/wal-g ./main/pg \
 && /out/wal-g --version

FROM ${SUPABASE_POSTGRES_IMAGE}
COPY --from=walg /out/wal-g /usr/local/bin/wal-g
# Каталог конфигурации WAL-G монтируется из ./ethno/walg (только чтение).
RUN mkdir -p /etc/wal-g && chown postgres:postgres /etc/wal-g
