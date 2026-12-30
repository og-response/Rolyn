#!/usr/bin/env python3
"""Makes the pictures in docs/assets from the attachments of ReadmePicturesTests, with headless Chrome.

  TEST_RUNNER_README_PICTURES=1 xcodebuild test -project ios/Rolyn.xcodeproj -scheme Rolyn \\
    -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \\
    -only-testing:RolynUITests/ReadmePicturesTests -resultBundlePath pictures.xcresult
  xcrun xcresulttool export attachments --path pictures.xcresult --output-path pictures
  ios/Tools/readme-pictures.py pictures
"""
import json
import pathlib
import subprocess
import sys
import tempfile

root = pathlib.Path(__file__).resolve().parents[2]
if len(sys.argv) != 2:
    sys.exit(__doc__)
exported, out = pathlib.Path(sys.argv[1]).resolve(), root / "docs/assets"
out.mkdir(parents=True, exist_ok=True)
SHOTS = {a["suggestedHumanReadableName"].rsplit("_", 2)[0]: exported / a["exportedFileName"]
         for test in json.loads((exported / "manifest.json").read_text()) for a in test["attachments"]}
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
CSS = f"""@font-face{{font-family:Inter;src:url("{(root/'ios/Rolyn/Resources/Fonts/Inter-Variable.ttf').as_uri()}");font-weight:100 900}}
*{{box-sizing:border-box}} body{{margin:0;font-family:Inter;-webkit-font-smoothing:antialiased;letter-spacing:-.03em}}"""

def render(body, name, w, h, scale=1):
    with tempfile.TemporaryDirectory() as d:
        page = pathlib.Path(d) / "p.html"; page.write_text(f"<!doctype html><meta charset=utf-8><style>{CSS}</style>{body}")
        subprocess.run([CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars", "--no-first-run", f"--user-data-dir={d}/profile",
                        "--default-background-color=00000000", f"--force-device-scale-factor={scale}", f"--window-size={w},{h}",
                        f"--screenshot={out/name}.png", page.as_uri()], check=True, capture_output=True, timeout=120)

def phone(shot, width, style="", dark=False):
    s = width / 420  # 402 pt screen + 9 pt bezel on each side
    rim = "#6d6e75" if dark else "#3a3b40"
    return (f'<div style="width:{width}px;height:{892*s:.1f}px;padding:{9*s:.1f}px;border-radius:{69*s:.1f}px;background:#08080a;flex:none;'
            f'box-shadow:0 0 0 {2.2*s:.1f}px {rim},0 0 0 {3.4*s:.1f}px #17181b,0 {26*s:.0f}px {56*s:.0f}px rgba(10,14,30,{.55 if dark else .26});{style}">'
            f'<img src="{SHOTS[shot].as_uri()}" style="display:block;width:100%;height:100%;border-radius:{60*s:.1f}px"></div>')

CARDS = [("1", "Know what is<br>free to spend", "light-home"), ("2", "The whole month<br>on one screen", "light-plan"),
         ("3", "See where<br>it went", "light-statistics"), ("4", "Saved in<br>seconds", "light-add"),
         ("5", "Ask Olyn<br>about your money", "dark-olyn"), ("6", "Every operation,<br>easy to find", "dark-operations"),
         ("7", "Goals you<br>can reach", "dark-goals")]

def cards():
    for name, title, shot in CARDS:
        dark = shot.startswith("dark")
        bg, ink = ("#0b0b0f", "#fff") if dark else ("#f2f2f6", "#0b0b0f")
        render(f'<div style="width:520px;height:1120px;border-radius:44px;background:{bg};color:{ink};overflow:hidden;display:flex;flex-direction:column;align-items:center">'
               f'<div style="font-size:41px;line-height:1.14;font-weight:680;text-align:center;padding:52px 0 40px">{title}</div>{phone(shot, 412, dark=dark)}</div>',
               name, 520, 1120)

def hero():
    render(f'''<div style="width:1240px;height:1000px;border-radius:56px;overflow:hidden;position:relative;background:#f2f2f6;perspective:2600px">
      <div style="position:absolute;left:92px;top:64px;transform-origin:50% 50%;transform:rotateY(16deg) rotateX(6deg) rotateZ(-9deg)">{phone("light-home", 452)}</div>
      <div style="position:absolute;left:706px;top:392px;transform:rotateY(-14deg) rotateX(6deg) rotateZ(8deg)">{phone("dark-plan", 420, dark=True)}</div>
      <div style="position:absolute;right:76px;top:122px;text-align:right;color:#0b0b0f;font-size:66px;line-height:1.08;font-weight:700;letter-spacing:-.045em">
        Know what you<br>can spend <span style="color:#2f6bff">today.</span></div></div>''', "hero", 1240, 1000)

if __name__ == "__main__":
    cards()
    hero()
