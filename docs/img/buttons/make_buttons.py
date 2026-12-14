# Draws the controller glyphs used in README.md (simple geometric SVGs, made for this project).
#   python make_buttons.py
import os

here = os.path.dirname(os.path.abspath(__file__))
BG = '<circle cx="16" cy="16" r="15" fill="#1d1d24" stroke="#5a5a66" stroke-width="1.5"/>'
PILL = '<rect x="1" y="5" width="{w}" height="22" rx="11" fill="#1d1d24" stroke="#5a5a66" stroke-width="1.5"/>'
TEXT = ('<text x="{x}" y="20.5" font-family="Arial, Helvetica, sans-serif" font-size="{s}" '
        'font-weight="bold" fill="#e8e8ee" text-anchor="middle">{t}</text>')


def svg(w, body):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="32" viewBox="0 0 {w} 32">'
            f'{body}</svg>\n')


def save(name, w, body):
    with open(os.path.join(here, name + ".svg"), "w", encoding="utf-8") as f:
        f.write(svg(w, body))


save("cross", 32, BG + '<path d="M10 10 L22 22 M22 10 L10 22" stroke="#7cb2e8" stroke-width="2.6" stroke-linecap="round"/>')
save("circle", 32, BG + '<circle cx="16" cy="16" r="6.5" fill="none" stroke="#ff6b6b" stroke-width="2.6"/>')
save("square", 32, BG + '<rect x="10" y="10" width="12" height="12" fill="none" stroke="#e3a0ff" stroke-width="2.6"/>')
save("triangle", 32, BG + '<path d="M16 8.5 L23 21 L9 21 Z" fill="none" stroke="#40e2a0" stroke-width="2.4" stroke-linejoin="round"/>')

for n, t in (("l", "L"), ("r", "R")):
    save(n, 44, PILL.format(w=42) + TEXT.format(x=22, s=13, t=t))
for n, t in (("start", "START"), ("select", "SELECT")):
    w = 62 if n == "start" else 70
    save(n, w, PILL.format(w=w - 2) + TEXT.format(x=w / 2, s=10, t=t))

# Sticks: a knob with the side marked
for n, t in (("lstick", "L"), ("rstick", "R")):
    save(n, 32, BG + '<circle cx="16" cy="16" r="9" fill="#33333d" stroke="#8a8a96" stroke-width="1.2"/>'
         + TEXT.format(x=16, s=10, t=t).replace('y="20.5"', 'y="19.5"'))

# D-pad: a cross of four arrows
dpad = BG + '<path d="M13 6 h6 v7 h7 v6 h-7 v7 h-6 v-7 h-7 v-6 h7 Z" fill="#33333d" stroke="#8a8a96" stroke-width="1.2"/>'
save("dpad", 32, dpad)

# Touch screen and rear touch pad
save("touch", 32, BG + '<rect x="7" y="10" width="18" height="12" rx="2" fill="none" stroke="#e8e8ee" stroke-width="1.6"/>'
     '<circle cx="16" cy="16" r="2.4" fill="#7cb2e8"/>')
save("rear", 32, BG + '<rect x="7" y="10" width="18" height="12" rx="2" fill="none" stroke="#8a8a96" stroke-width="1.6" stroke-dasharray="2.5 2"/>'
     '<circle cx="16" cy="16" r="2.4" fill="#e3a0ff"/>')
