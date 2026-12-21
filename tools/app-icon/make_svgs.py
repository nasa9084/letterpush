# App icon sources: a serif "T" (the main line) with a branch that leaves its foot,
# passes a commit and ends in an upward arrow (push), printed on paper.
# Writes light.svg, dark.svg and tinted.svg into the directory given as the argument;
# render.js turns them into the 1024x1024 PNGs of the asset catalog.
import os
import sys

out = sys.argv[1]
PAPER, INK, RED = "#F3EEE3", "#232D42", "#C4472F"
DARK_BG, DARK_INK, DARK_RED = "#18202F", "#EDE6D6", "#E0664B"

# The T: a crossbar with dropped serifs, a stem whose foot runs right into the branch
T = ("M168,270 H548 V392 H532 Q526,334 476,330 H428 V682 Q428,716 462,716 H606 V760 H254 V716 "
     "Q288,716 288,682 V330 H240 Q190,334 184,392 H168 Z")
# The branch: leaves the foot, turns up and ends in the arrow head
BRANCH = ("M600,716 H638 Q664,716 664,690 V420 H574 L688,252 L802,420 H712 V700 "
          "Q712,760 652,760 H600 Z")
MOVE = 'transform="translate(-11,8)"'  # optical centering

# Letterpress look: paper grain, slightly uneven ink edges, a faint impression
PRESS_DEFS = """
<filter id="paper" x="0" y="0" width="100%" height="100%">
 <feTurbulence type="fractalNoise" baseFrequency="0.9" numOctaves="3" seed="4"/>
 <feColorMatrix values="0 0 0 0 0.45  0 0 0 0 0.40  0 0 0 0 0.30  0 0 0 0.10 0"/></filter>
<filter id="press" x="-10%" y="-10%" width="120%" height="120%">
 <feTurbulence type="fractalNoise" baseFrequency="0.035" numOctaves="2" seed="7" result="n"/>
 <feDisplacementMap in="SourceGraphic" in2="n" scale="5" result="d"/>
 <feTurbulence type="fractalNoise" baseFrequency="0.6" numOctaves="2" seed="2" result="g"/>
 <feColorMatrix in="g" values="0 0 0 0 0  0 0 0 0 0  0 0 0 0 0  0 0 0 -0.35 1.12" result="ga"/>
 <feComposite in="d" in2="ga" operator="in" result="inkd"/>
 <feMorphology in="d" operator="dilate" radius="2" result="halo"/>
 <feOffset in="halo" dx="3" dy="3" result="ho"/>
 <feFlood flood-color="#fffaf0" flood-opacity="0.7"/><feComposite in2="ho" operator="in" result="hl"/>
 <feOffset in="d" dx="-2" dy="-2" result="so"/>
 <feFlood flood-color="#000" flood-opacity="0.18"/><feComposite in2="so" operator="in" result="sh"/>
 <feMerge><feMergeNode in="hl"/><feMergeNode in="sh"/><feMergeNode in="inkd"/></feMerge></filter>"""


def svg(body, bg, defs=""):
    return ('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">'
            f'<defs>{defs}</defs><rect width="1024" height="1024" fill="{bg}"/>{body}</svg>\n')


def shape(d, color):
    return f'<path d="{d}" fill="{color}" stroke="{color}" stroke-width="6" stroke-linejoin="round" {MOVE}/>'


def commit(color, hole):
    return (f'<g {MOVE}><circle cx="688" cy="566" r="98" fill="{color}"/>'
            f'<circle cx="688" cy="566" r="43" fill="{hole}"/></g>')


icons = {
    "light": svg('<rect width="1024" height="1024" filter="url(#paper)"/>'
                 f'<g filter="url(#press)">{shape(T, INK)}{shape(BRANCH, RED)}{commit(RED, PAPER)}</g>',
                 PAPER, PRESS_DEFS),
    "dark": svg(shape(T, DARK_INK) + shape(BRANCH, DARK_RED) + commit(DARK_RED, DARK_BG), DARK_BG),
    # Tinted: iOS colors the whole icon itself, so one shade for everything
    "tinted": svg(shape(T, "#FFFFFF") + shape(BRANCH, "#FFFFFF") + commit("#FFFFFF", "#000000"), "#000000"),
}
for name, text in icons.items():
    with open(os.path.join(out, f"{name}.svg"), "w") as f:
        f.write(text)
