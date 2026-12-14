"""Bundle the SDK's Roboto and a compact, redistributable CJK font with Flutter web."""
import json
import shutil
import sys
from pathlib import Path


def subset_chinese():
    from fontTools import subset

    # Cover simplified Chinese, punctuation and every translated label.
    chars = Path("app_zh.arb").read_text()
    for lead in range(0xA1, 0xF8):
        chars += b"".join(bytes([lead, trail]) for trail in range(0xA1, 0xFF)).decode("gb2312", "ignore")
    Path("chars").write_text(chars)
    subset.main([
        "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc", "--font-number=2",
        "--text-file=chars", "--unicodes=U+2000-206F,U+2190-21FF,U+3000-303F,U+FF00-FFEF",
        "--output-file=/fonts/NotechondriaCJK.otf",
    ])
    shutil.copy("/usr/share/doc/fonts-noto-cjk/copyright", "/fonts/Noto-LICENSE.txt")


def install(assets):
    fonts = assets / "fonts"
    sdk = Path("/sdks/flutter/bin/cache/artifacts/material_fonts")
    manifest = assets / "FontManifest.json"
    entries = json.loads(manifest.read_text())
    roboto = []
    for face, weight in [("Regular", 400), ("Medium", 500), ("Bold", 700)]:
        name = f"Roboto-{face}.ttf"
        shutil.copy(sdk / name, fonts / name)
        roboto.append({"asset": f"fonts/{name}", "weight": weight})
    shutil.copy(sdk / "Roboto_LICENSE.txt", fonts)
    entries.extend([
        {"family": "Roboto", "fonts": roboto},
        {"family": "Notechondria CJK", "fonts": [{"asset": "fonts/NotechondriaCJK.otf"}]},
    ])
    manifest.write_text(json.dumps(entries))


if __name__ == "__main__":
    if len(sys.argv) == 1:
        subset_chinese()
    else:
        install(Path(sys.argv[1]))
