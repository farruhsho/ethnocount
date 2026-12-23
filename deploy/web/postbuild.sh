#!/usr/bin/env bash
# Пост-обработка Flutter web-сборки EthnoLogistics (Flutter 3.38).
#
#   flutter build web --release --no-web-resources-cdn --pwa-strategy=none \
#     --dart-define=SUPABASE_URL=same-origin --dart-define=SUPABASE_ANON_KEY=...
#   bash deploy/web/postbuild.sh [build/web] [BUILD_ID]
#
# Что делает (идемпотентно для свежей сборки):
#   1. BUILD_ID → version.json ("build_id") и flutter_bootstrap.js:
#      main.dart.js грузится как main.dart.js?v=<BUILD_ID> (кэш навсегда,
#      новая сборка — новый URL). В Flutter 3.38 нет --web-content-hash.
#   2. CanvasKit переносится в canvaskit/<engineRevision>/ — тоже вечный кэш,
#      путь меняется только при обновлении Flutter.
#   3. flutter_service_worker.js заменяется «kill switch» (снимает старые SW).
#   4. Вычищает из JS дефолтные адреса Google CDN (они не используются —
#      конфиг задаёт свои пути, — но так их точно не будет) и ПРОВЕРЯЕТ, что
#      в сборке не осталось gstatic.com / googleapis.com / fonts.google.com.
#   5. Предсжатие .br/.gz для Caddy `file_server { precompressed br gzip }`.
#
# Требования: bash, GNU sed, gzip; brotli — по желанию (если есть в PATH).
set -euo pipefail

BUILD_DIR="${1:-build/web}"
BUILD_ID="${2:-${ETHNO_BUILD_ID:-}}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

die() { echo "postbuild: $*" >&2; exit 1; }

[ -f "$BUILD_DIR/flutter_bootstrap.js" ] || die "нет $BUILD_DIR/flutter_bootstrap.js — сначала flutter build web"
# Неудачный flutter build web оставляет каталог без main.dart.js.
[ -s "$BUILD_DIR/main.dart.js" ] || [ -s "$BUILD_DIR/main.dart.wasm" ] \
  || die "нет $BUILD_DIR/main.dart.js — сборка Flutter не завершилась"
grep -q '@@ETHNO_BUILD_ID@@' "$BUILD_DIR/flutter_bootstrap.js" \
  || die "сборка уже обработана (нет плейсхолдеров) — пересоберите flutter build web"

if [ -z "$BUILD_ID" ]; then
  if git rev-parse --short=12 HEAD >/dev/null 2>&1; then
    BUILD_ID="$(git rev-parse --short=12 HEAD)-$(date -u +%Y%m%d%H%M%S)"
  else
    BUILD_ID="$(date -u +%Y%m%d%H%M%S)"
  fi
fi
case "$BUILD_ID" in
  *[!A-Za-z0-9._-]*) die "BUILD_ID может содержать только A-Z a-z 0-9 . _ -";;
esac

# ── 1. Ревизия движка из buildConfig ─────────────────────────────────────
ENGINE_REV="$(sed -n 's/.*"engineRevision":"\([0-9a-f]\{6,\}\)".*/\1/p' "$BUILD_DIR/flutter_bootstrap.js" | head -n1)"
[ -n "$ENGINE_REV" ] || die "не найден engineRevision в flutter_bootstrap.js"
grep -q '"useLocalCanvasKit":true' "$BUILD_DIR/flutter_bootstrap.js" \
  || die "сборка без --no-web-resources-cdn (CanvasKit пошёл бы с www.gstatic.com)"

# ── 2. CanvasKit → canvaskit/<rev>/ ──────────────────────────────────────
CK_BASE="canvaskit/"
if [ -d "$BUILD_DIR/canvaskit" ] && [ ! -d "$BUILD_DIR/canvaskit/$ENGINE_REV" ]; then
  mv "$BUILD_DIR/canvaskit" "$BUILD_DIR/.canvaskit.tmp"
  mkdir -p "$BUILD_DIR/canvaskit"
  mv "$BUILD_DIR/.canvaskit.tmp" "$BUILD_DIR/canvaskit/$ENGINE_REV"
fi
[ -d "$BUILD_DIR/canvaskit/$ENGINE_REV" ] && CK_BASE="canvaskit/$ENGINE_REV/"

# ── 1b. Штамп в bootstrap и version.json ────────────────────────────────
sed -i \
  -e "s|@@ETHNO_BUILD_ID@@|$BUILD_ID|g" \
  -e "s|@@ETHNO_CANVASKIT_BASE@@|$CK_BASE|g" \
  "$BUILD_DIR/flutter_bootstrap.js"

if [ -f "$BUILD_DIR/version.json" ]; then
  # {"app_name":..,"version":..,"build_number":..,"package_name":..} + build_id
  sed -i -e "s|}[[:space:]]*\$|,\"build_id\":\"$BUILD_ID\"}|" "$BUILD_DIR/version.json"
else
  printf '{"build_id":"%s"}\n' "$BUILD_ID" > "$BUILD_DIR/version.json"
fi

# ── 3. Service worker → kill switch ─────────────────────────────────────
cp "$SCRIPT_DIR/flutter_service_worker.js" "$BUILD_DIR/flutter_service_worker.js"

# ── 4. Без Google CDN ────────────────────────────────────────────────────
# Дефолты движка/загрузчика, которые перекрыты конфигом (canvasKitBaseUrl,
# fontFallbackBaseUrl) — заменяем на те же локальные пути.
while IFS= read -r -d '' f; do
  sed -i \
    -e 's|https://fonts\.gstatic\.com/s/|fallback-fonts/|g' \
    -e 's|https://www\.gstatic\.com/flutter-canvaskit|canvaskit|g' \
    "$f"
done < <(find "$BUILD_DIR" -type f \( -name '*.js' -o -name '*.mjs' \) ! -name '*.map' -print0)

LEFT="$(grep -rIlE 'gstatic\.com|googleapis\.com|fonts\.google\.com' "$BUILD_DIR" --exclude='*.map' || true)"
if [ -n "$LEFT" ]; then
  echo "postbuild: в сборке остались ссылки на Google CDN:" >&2
  grep -rIoE '.{0,40}(gstatic\.com|googleapis\.com|fonts\.google\.com).{0,40}' $LEFT >&2 || true
  exit 1
fi

# ── 5. Предсжатие ───────────────────────────────────────────────────────
find "$BUILD_DIR" \( -name '*.br' -o -name '*.gz' \) -type f -delete
HAVE_BROTLI=0
command -v brotli >/dev/null 2>&1 && HAVE_BROTLI=1
while IFS= read -r -d '' f; do
  size=$(wc -c < "$f")
  [ "$size" -lt 1024 ] && continue
  gzip -9 -k -f -n "$f"
  [ "$HAVE_BROTLI" = 1 ] && brotli -q 11 -k -f "$f"
done < <(find "$BUILD_DIR" -type f \( -name '*.js' -o -name '*.mjs' -o -name '*.wasm' \
  -o -name '*.json' -o -name '*.html' -o -name '*.css' -o -name '*.svg' \
  -o -name '*.ttf' -o -name '*.otf' -o -name '*.txt' -o -name '*.bin' \
  -o -name '*.frag' -o -path '*/fallback-fonts/*.woff2' \) -print0)

echo "postbuild: ok"
echo "  BUILD_ID        $BUILD_ID"
echo "  engineRevision  $ENGINE_REV"
echo "  canvaskit       $CK_BASE"
echo "  brotli          $([ "$HAVE_BROTLI" = 1 ] && echo yes || echo 'no (только .gz)')"
