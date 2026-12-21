"""Static instances of OFL variable fonts for google_fonts asset bundling.

Usage: python -I make_fonts.py <src_dir> <out_dir>
"""
import sys, os
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont
from fontTools import subset

src, out = sys.argv[1], sys.argv[2]
os.makedirs(out, exist_ok=True)

NAMES = {400: "Regular", 500: "Medium", 600: "SemiBold", 700: "Bold", 800: "ExtraBold", 900: "Black"}
JOBS = [
    ("Inter-VF.ttf", "Inter", {"opsz": 14}, [400, 500, 600, 700, 800, 900]),
    ("JetBrainsMono-VF.ttf", "JetBrainsMono", {}, [400, 500, 600, 700, 800]),
]

def instance(path, axes):
    f = TTFont(path)
    try:
        return instantiateVariableFont(f, axes, updateFontNames=True)
    except Exception as e:  # noqa
        print("  updateFontNames failed:", e)
        f = TTFont(path)
        return instantiateVariableFont(f, axes)

for fname, family, fixed, weights in JOBS:
    for w in weights:
        axes = dict(fixed); axes["wght"] = w
        f = instance(os.path.join(src, fname), axes)
        dst = os.path.join(out, f"{family}-{NAMES[w]}.ttf")
        f.save(dst)
        print(dst, os.path.getsize(dst))

# Default fallback font for Flutter web engine ("Roboto" slot): Inter Regular, subset.
f = instance(os.path.join(src, "Inter-VF.ttf"), {"opsz": 14, "wght": 400})
tmp = os.path.join(out, "_inter_regular_full.ttf"); f.save(tmp)
opts = subset.Options()
opts.layout_features = opts.layout_features + ["tnum", "case", "zero"]
opts.name_IDs = ["*"]
opts.name_languages = ["*"]
opts.notdef_outline = True
opts.glyph_names = False
opts.hinting = False
ranges = [
    (0x0020, 0x024F),  # Basic Latin .. Latin Extended-B (tr, uz-Latn)
    (0x02B0, 0x02FF),  # Spacing modifiers (uz: U+02BB)
    (0x0300, 0x036F),  # combining diacritics
    (0x0400, 0x052F),  # Cyrillic + Supplement (ru, kk, uz-Cyrl, ky)
    (0x2000, 0x206F),  # General Punctuation
    (0x20A0, 0x20CF),  # Currency Symbols
    (0x2100, 0x214F),  # Letterlike (No)
    (0x2190, 0x21FF),  # Arrows
    (0x2200, 0x22FF),  # Math Operators
    (0x25A0, 0x25FF),  # Geometric shapes
    (0xFFFD, 0xFFFD),
]
unicodes = [u for a, b in ranges for u in range(a, b + 1)]
sub = subset.Subsetter(opts)
font = TTFont(tmp)
sub.populate(unicodes=unicodes)
sub.subset(font)
dst = os.path.join(out, "fallback_default.ttf")
font.save(dst)
os.remove(tmp)
print(dst, os.path.getsize(dst), "glyphs:", len(font.getGlyphOrder()))
