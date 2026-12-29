"""Range les images de sprites.py (dossier spr/) dans les deux planches de l'application."""
from PIL import Image, ImageEnhance

def clean(im, low=10):
    r, g, b, a = im.convert('RGBA').split()
    return Image.merge('RGBA', (r, g, b, a.point(lambda v: 0 if v < low else v)))

def soft_shadow(im):
    """L'ombre au sol, noire et transparente, devient bleutée et plus légère, comme celle des chaises."""
    im = im.convert('RGBA')
    im.putdata([(31, 47, 87, max(0, round((a - 26) * .62))) if a < 235 and max(r, g, b) < 40 else (r, g, b, a) for r, g, b, a in im.getdata()])
    return im

chairs = Image.new('RGBA', (1280, 1280))
for i in range(32):
    at = (i % 8 * 160, i // 8 * 160)
    r, g, b, a = clean(Image.open(f'spr/c{i:02d}.png')).split()
    # Des ombres douces : la couleur posée dessus reste vive
    soft = lambda v: round(255 * (v / 255) ** .55) if v > 110 else v
    chairs.paste(Image.merge('RGBA', (r.point(soft), g.point(soft), b.point(soft), a)), at)
    shade = Image.new('RGBA', (160, 160), '#fff')
    shade.putalpha(clean(Image.open(f'spr/s{i:02d}.png')).getchannel('A'))
    chairs.paste(shade, (at[0], at[1] + 640))
chairs.save('spr/chairs.webp', quality=88, method=6, exact=True)

plants = Image.new('RGBA', (544, 384))
plants.paste(soft_shadow(Image.open('spr/plant.png')), (0, 0))
plants.paste(ImageEnhance.Brightness(soft_shadow(Image.open('spr/bush.png'))).enhance(1.35), (384, 0))
plants.save('spr/plants.webp', quality=88, method=6)
