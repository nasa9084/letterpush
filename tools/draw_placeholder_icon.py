# Placeholder app icon (1024x1024, no alpha): a letterpress-style "L" with an upward arrow (push) on paper.
# Replace with the real design later.
import sys
from PIL import Image, ImageDraw, ImageFont

size = 1024
paper, ink = (243, 238, 227), (35, 45, 66)
image = Image.new("RGB", (size, size), paper)
draw = ImageDraw.Draw(image)
font = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSerif-Bold.ttf", 720)
box = draw.textbbox((0, 0), "L", font=font)
x = (size - (box[2] - box[0])) / 2 - box[0] - 70
y = (size - (box[3] - box[1])) / 2 - box[1] + 20
draw.text((x, y), "L", font=font, fill=ink)
# Arrow on the right, above the foot of the L
cx, top, bottom, half = 700, 250, 640, 95
draw.rectangle([cx - 32, top + 110, cx + 32, bottom], fill=ink)
draw.polygon([(cx, top), (cx - half - 40, top + 150), (cx + half + 40, top + 150)], fill=ink)
image.save(sys.argv[1])
