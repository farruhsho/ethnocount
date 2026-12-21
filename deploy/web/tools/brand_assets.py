"""Генератор брендовых ассетов сплэша EthnoLogistics.

Один источник геометрии для трёх мест запуска:
  * assets/icons/splash_mark.png       — нативный сплэш (flutter_native_splash, @4x: 384 px = 96 dp)
  * assets/icons/splash_mark_a12.png   — Android 12+ (1152 px = 288 dp, знак 96 dp в центре)
  * lib/presentation/splash/brand_wordmark_paths.dart — контуры «ETHNO / LOGISTICS» для Flutter
  * web/index.html — атрибуты d у <path id="wm-ethno"> и <path id="wm-logistics"> (лоадер)

Знак: скруглённый квадрат 96x96 (r=24, фон #1A2138, обводка #2A3352 1.5)
и две встречные стрелки: верхняя #00D1A0 (вправо), нижняя #4C7CF5 (влево),
штрих 7, круглые концы. Та же геометрия — в assets/icons/ethno_mark.svg и
lib/presentation/splash/brand_mark.dart.

Wordmark рисуется контурами глифов Inter (OFL) из assets/google_fonts, чтобы
HTML-лоадер и Flutter показывали буквы одинаково и без загрузки шрифтов.

Запуск из корня репозитория (нужны Pillow и fontTools):
    python -I deploy/web/tools/brand_assets.py .
"""
import math
import os
import sys

from fontTools.pens.basePen import BasePen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont
from PIL import Image, ImageDraw

# ─── Знак ────────────────────────────────────────────────────────────────
BG_FILL = (0x1A, 0x21, 0x38, 255)
BORDER = (0x2A, 0x33, 0x52, 255)
PRIMARY = (0x00, 0xD1, 0xA0, 255)
SECONDARY = (0x4C, 0x7C, 0xF5, 255)
RADIUS, BORDER_W, STROKE = 24.0, 1.5, 7.0
TOP_LINE, TOP_HEAD = [(26, 37), (66, 37)], [(56, 27), (66, 37), (56, 47)]
BOTTOM_LINE, BOTTOM_HEAD = [(70, 59), (30, 59)], [(40, 49), (30, 59), (40, 69)]
SUPERSAMPLE = 8


def _stroke(draw, pts, width, color, k):
    r = width * k / 2
    p = [(x * k, y * k) for x, y in pts]
    for (x1, y1), (x2, y2) in zip(p, p[1:]):
        dx, dy = x2 - x1, y2 - y1
        length = math.hypot(dx, dy)
        nx, ny = -dy / length * r, dx / length * r
        draw.polygon([(x1 + nx, y1 + ny), (x2 + nx, y2 + ny),
                      (x2 - nx, y2 - ny), (x1 - nx, y1 - ny)], fill=color)
    for x, y in p:
        draw.ellipse([x - r, y - r, x + r, y + r], fill=color)


def render_mark(size):
    s = size * SUPERSAMPLE
    k = s / 96.0
    im = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    d.rounded_rectangle([0, 0, s - 1, s - 1], radius=RADIUS * k, fill=BORDER)
    b = BORDER_W * k
    d.rounded_rectangle([b, b, s - 1 - b, s - 1 - b], radius=(RADIUS - BORDER_W) * k, fill=BG_FILL)
    for line, head, color in ((TOP_LINE, TOP_HEAD, PRIMARY), (BOTTOM_LINE, BOTTOM_HEAD, SECONDARY)):
        _stroke(d, line, STROKE, color, k)
        _stroke(d, head, STROKE, color, k)
    return im.resize((size, size), Image.LANCZOS)


# ─── Wordmark ────────────────────────────────────────────────────────────
# (текст, файл шрифта, кегль px, трекинг px, базовая линия px)
WORDMARK_LINES = [
    ("ETHNO", "Inter-SemiBold.ttf", 20.0, 4.0, 15.0),
    ("LOGISTICS", "Inter-Medium.ttf", 10.5, 3.2, 29.0),
]
WORDMARK_HEIGHT = 32.0


class _Recorder(BasePen):
    """Пишет контур в список команд (координаты уже в px, ось Y вниз)."""

    def __init__(self, glyph_set):
        super().__init__(glyph_set)
        self.ops = []

    def _moveTo(self, p):
        self.ops.append(("M", p))

    def _lineTo(self, p):
        self.ops.append(("L", p))

    def _qCurveToOne(self, p1, p2):
        self.ops.append(("Q", p1, p2))

    def _curveToOne(self, p1, p2, p3):
        self.ops.append(("C", p1, p2, p3))

    def _closePath(self):
        self.ops.append(("Z",))

    def _endPath(self):
        pass


def _line_ops(fonts_dir, text, font_file, size, tracking, baseline, width_total):
    font = TTFont(os.path.join(fonts_dir, font_file))
    gs = font.getGlyphSet()
    cmap = font.getBestCmap()
    scale = size / font["head"].unitsPerEm
    names = [cmap[ord(ch)] for ch in text]
    advances = [gs[n].width * scale for n in names]
    width = sum(advances) + tracking * (len(names) - 1)
    x = (width_total - width) / 2.0
    rec = _Recorder(gs)
    for name, adv in zip(names, advances):
        gs[name].draw(TransformPen(rec, (scale, 0, 0, -scale, x, baseline)))
        x += adv + tracking
    return rec.ops, width


def wordmark(fonts_dir):
    widths = []
    for text, font_file, size, tracking, baseline in WORDMARK_LINES:
        _, w = _line_ops(fonts_dir, text, font_file, size, tracking, baseline, 0)
        widths.append(w)
    total = math.ceil(max(widths)) + 2.0
    lines = []
    for text, font_file, size, tracking, baseline in WORDMARK_LINES:
        ops, _ = _line_ops(fonts_dir, text, font_file, size, tracking, baseline, total)
        lines.append(ops)
    return total, lines


def _f(v):
    s = f"{v:.2f}".rstrip("0").rstrip(".")
    return "0" if s in ("-0", "") else s


def to_svg_path(ops):
    out = []
    for op in ops:
        if op[0] == "Z":
            out.append("Z")
        else:
            out.append(op[0] + " ".join(f"{_f(x)} {_f(y)}" for x, y in op[1:]))
    return "".join(out)


def to_dart_list(ops):
    # 0 moveTo(x,y) · 1 lineTo(x,y) · 2 quadTo(x1,y1,x,y) · 3 cubicTo(...) · 4 close
    code = {"M": 0, "L": 1, "Q": 2, "C": 3, "Z": 4}
    vals = []
    for op in ops:
        vals.append(str(code[op[0]]))
        for x, y in op[1:]:
            vals.append(_f(x))
            vals.append(_f(y))
    lines, cur = [], "  "
    for v in vals:
        piece = v + ", "
        if len(cur) + len(piece) > 78:
            lines.append(cur.rstrip())
            cur = "  "
        cur += piece
    if cur.strip():
        lines.append(cur.rstrip())
    return "\n".join(lines)


DART_TEMPLATE = """// Сгенерировано deploy/web/tools/brand_assets.py — не редактировать вручную.
// Контуры wordmark «ETHNO / LOGISTICS» (Inter SemiBold / Medium, OFL) в
// логических пикселях макета {w}x{h}. Те же контуры — в web/index.html.
//
// Кодировка команд: 0 moveTo(x, y) · 1 lineTo(x, y) · 2 quadraticBezierTo(
// x1, y1, x, y) · 3 cubicTo(x1, y1, x2, y2, x, y) · 4 close.

/// Ширина макета wordmark, px.
const double kWordmarkDesignWidth = {w};

/// Высота макета wordmark, px.
const double kWordmarkDesignHeight = {h};

/// Строка «ETHNO».
const List<double> kWordmarkLine1 = <double>[
{l1}
];

/// Строка «LOGISTICS».
const List<double> kWordmarkLine2 = <double>[
{l2}
];
"""


def update_index_html(root, line1_ops, line2_ops, width):
    import re
    path = os.path.join(root, "web", "index.html")
    with open(path, encoding="utf-8", newline="") as fh:
        html = fh.read()
    for el_id, ops in (("wm-ethno", line1_ops), ("wm-logistics", line2_ops)):
        html, n = re.subn(r'(<path id="%s"[^>]*?\sd=")[^"]*(")' % el_id,
                          lambda m: m.group(1) + to_svg_path(ops) + m.group(2), html)
        if n != 1:
            raise SystemExit(f"web/index.html: не найден <path id=\"{el_id}\" d=...>")
    html = re.sub(r'(<svg class="wordmark" viewBox=")[^"]*(")',
                  lambda m: m.group(1) + f"0 0 {_f(width)} {_f(WORDMARK_HEIGHT)}" + m.group(2), html)
    with open(path, "w", encoding="utf-8", newline="") as fh:
        fh.write(html)


def main(root):
    icons = os.path.join(root, "assets", "icons")
    mark = render_mark(384)
    mark.save(os.path.join(icons, "splash_mark.png"), optimize=True)
    a12 = Image.new("RGBA", (1152, 1152), (0, 0, 0, 0))
    a12.alpha_composite(mark, (384, 384))
    a12.save(os.path.join(icons, "splash_mark_a12.png"), optimize=True)

    total, (l1, l2) = wordmark(os.path.join(root, "assets", "google_fonts"))
    dart = DART_TEMPLATE.format(w=_f(total), h=_f(WORDMARK_HEIGHT), l1=to_dart_list(l1), l2=to_dart_list(l2))
    out = os.path.join(root, "lib", "presentation", "splash", "brand_wordmark_paths.dart")
    with open(out, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(dart)
    update_index_html(root, l1, l2, total)
    print(f"ok: splash_mark*.png, brand_wordmark_paths.dart, web/index.html (wordmark {_f(total)}x{_f(WORDMARK_HEIGHT)})")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else ".")
