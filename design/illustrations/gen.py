# Illustrations Mhasbi des articles (512 x 512), dessinées en SVG puis rendues en WebP.
import os
OUT = os.path.dirname(os.path.abspath(__file__)) + '/svg'
os.makedirs(OUT, exist_ok=True)

def frame(bg1, bg2, body, shadow_w=170, shadow_y=410):
    return f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512" width="512" height="512">
<defs>
 <radialGradient id="bg" cx="50%" cy="38%" r="75%"><stop offset="0" stop-color="{bg1}"/><stop offset="1" stop-color="{bg2}"/></radialGradient>
 <radialGradient id="sh" cx="50%" cy="50%" r="50%"><stop offset="0" stop-color="#3C2814" stop-opacity=".28"/><stop offset="1" stop-color="#3C2814" stop-opacity="0"/></radialGradient>
 <linearGradient id="gloss" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="#fff" stop-opacity=".55"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></linearGradient>
</defs>
<rect width="512" height="512" fill="url(#bg)"/>
<circle cx="430" cy="90" r="120" fill="#fff" opacity=".18"/>
<circle cx="70" cy="470" r="140" fill="#fff" opacity=".10"/>
<ellipse cx="256" cy="{shadow_y}" rx="{shadow_w}" ry="{shadow_w*0.16:.0f}" fill="url(#sh)"/>
{body}
</svg>'''

CREAM = ('#FFF6E6', '#F3DDB8')
items = {}

# 1. Expresso : petite tasse blanche, soucoupe, café et crème
items['expresso'] = frame('#FBE9D2', '#E9B98A', '''
<ellipse cx="256" cy="380" rx="150" ry="34" fill="#F4EFE8"/><ellipse cx="256" cy="374" rx="150" ry="30" fill="#fff"/><ellipse cx="256" cy="372" rx="92" ry="16" fill="#EEE6DB"/>
<path d="M346 262c52-6 62 60 6 74" fill="none" stroke="#fff" stroke-width="20" stroke-linecap="round"/>
<path d="M346 262c52-6 62 60 6 74" fill="none" stroke="#E9E1D6" stroke-width="6" stroke-linecap="round" opacity=".6"/>
<path d="M160 236h192c0 74-30 136-96 136s-96-62-96-136z" fill="#fff"/>
<path d="M160 236h192c0 74-30 136-96 136-30 0-52-13-68-34 70 8 110-40 118-102z" fill="#EFE7DC"/>
<ellipse cx="256" cy="236" rx="96" ry="22" fill="#F7F2EB"/><ellipse cx="256" cy="238" rx="84" ry="17" fill="#5B3420"/>
<ellipse cx="256" cy="238" rx="70" ry="12" fill="#B77845"/><ellipse cx="242" cy="236" rx="34" ry="5" fill="#D9A06A" opacity=".8"/>
<path d="M222 150c-14 18 14 28 0 50M256 136c-14 20 14 30 0 56M290 150c-14 18 14 28 0 50" stroke="#fff" stroke-width="7" fill="none" stroke-linecap="round" opacity=".75"/>
<rect x="176" y="250" width="14" height="70" rx="7" fill="url(#gloss)" opacity=".8"/>''')

# 2. Cappuccino / café crème : grande tasse, art latte
items['cappuccino'] = frame('#FCEBD8', '#E2B48C', '''
<ellipse cx="256" cy="392" rx="168" ry="36" fill="#F4EFE8"/><ellipse cx="256" cy="386" rx="168" ry="32" fill="#fff"/>
<path d="M372 250c64-8 72 78 4 92" fill="none" stroke="#fff" stroke-width="22" stroke-linecap="round"/>
<path d="M130 220h252c0 96-40 166-126 166S130 316 130 220z" fill="#fff"/>
<path d="M382 220c0 96-40 166-126 166-40 0-70-16-90-42 96 12 152-46 162-124z" fill="#EDE4D7"/>
<ellipse cx="256" cy="220" rx="126" ry="28" fill="#F7F2EB"/><ellipse cx="256" cy="222" rx="112" ry="22" fill="#9C5F35"/>
<ellipse cx="256" cy="222" rx="100" ry="17" fill="#C68A55"/>
<path d="M256 236c-30-14-40-26-28-34 10-6 22 2 28 10 6-8 18-16 28-10 12 8 2 20-28 34z" fill="#FFF5E8"/>
<path d="M210 222c10-8 24-10 30-6M302 222c-10-8-24-10-30-6" stroke="#FFF5E8" stroke-width="4" fill="none" stroke-linecap="round"/>
<rect x="148" y="236" width="16" height="84" rx="8" fill="url(#gloss)" opacity=".8"/>''')

# 3. Thé à la menthe tunisien : verre ambré, feuilles de menthe
def tea(top):
    return frame('#E5F2E4', '#9CCB9B', f'''
<path d="M190 160h132l-14 226c-1 12-11 20-23 20h-58c-12 0-22-8-23-20z" fill="#fff" opacity=".55"/>
<path d="M196 200h120l-11 184c-1 9-8 16-17 16h-64c-9 0-16-7-17-16z" fill="#B8571F"/>
<path d="M196 200h120l-3 40H199z" fill="#D9792F"/>
<ellipse cx="256" cy="200" rx="60" ry="9" fill="#E89A4E"/>
{top}
<path d="M190 160h132l-14 226c-1 12-11 20-23 20h-58c-12 0-22-8-23-20z" fill="none" stroke="#fff" stroke-width="5" opacity=".9"/>
<rect x="206" y="210" width="12" height="160" rx="6" fill="url(#gloss)" opacity=".9"/>
<path d="M174 160h164" stroke="#C9A227" stroke-width="10" stroke-linecap="round"/>''')
items['the-menthe'] = tea('''
<path d="M250 200c-34-40-10-78 30-82-4 40-6 62-30 82z" fill="#3E9B4F"/><path d="M250 200c10-30 20-50 30-82" stroke="#2C7A3B" stroke-width="3" fill="none"/>
<path d="M262 196c20-44 60-52 86-34-26 26-44 40-86 34z" fill="#53B463"/><path d="M262 196c30-16 56-26 86-34" stroke="#2C7A3B" stroke-width="3" fill="none"/>
<path d="M246 198c-30-26-70-20-84 6 32 12 52 10 84-6z" fill="#46A858"/>''')
items['the-pignons'] = tea('''
<g fill="#F3E2B8" stroke="#D9BE85" stroke-width="2">
<ellipse cx="222" cy="194" rx="11" ry="6" transform="rotate(-20 222 194)"/><ellipse cx="244" cy="190" rx="11" ry="6" transform="rotate(15 244 190)"/>
<ellipse cx="266" cy="194" rx="11" ry="6" transform="rotate(-10 266 194)"/><ellipse cx="288" cy="190" rx="11" ry="6" transform="rotate(25 288 190)"/>
<ellipse cx="234" cy="200" rx="11" ry="6" transform="rotate(5 234 200)"/><ellipse cx="276" cy="201" rx="11" ry="6" transform="rotate(-25 276 201)"/></g>
<path d="M290 186c16-30 44-34 62-20-18 18-32 26-62 20z" fill="#53B463"/>''')

# 4. Chocolat chaud : mug, chantilly
items['chocolat'] = frame('#F6E3D6', '#C99478', '''
<path d="M362 236c66-6 70 92 0 98" fill="none" stroke="#7A3F2A" stroke-width="24" stroke-linecap="round"/>
<path d="M150 212h212v150c0 26-20 44-46 44H196c-26 0-46-18-46-44z" fill="#8B4A31"/>
<path d="M362 212v150c0 26-20 44-46 44h-60c90-10 96-120 106-194z" fill="#743B26"/>
<path d="M150 214c10-40 40-30 52-44 16-20 40-30 64-18 24-14 52-4 60 16 26 2 40 20 36 46z" fill="#FFF8EE"/>
<path d="M214 186c20-8 40-6 52 6M262 174c18 4 30 14 34 28" stroke="#F0E2CF" stroke-width="6" fill="none" stroke-linecap="round"/>
<g fill="#6B3A22"><circle cx="230" cy="196" r="4"/><circle cx="262" cy="188" r="3"/><circle cx="296" cy="198" r="4"/><circle cx="278" cy="204" r="3"/></g>
<rect x="168" y="236" width="16" height="130" rx="8" fill="url(#gloss)" opacity=".5"/>''')

# 5. Jus (orange, citronnade, fraise) : grand verre
def juice(bg, c1, c2, garnish):
    return frame(bg[0], bg[1], f'''
<path d="M180 140h152l-18 250c-1 14-12 22-26 22h-64c-14 0-25-8-26-22z" fill="#fff" opacity=".5"/>
<path d="M186 190h140l-14 198c-1 10-9 16-19 16h-74c-10 0-18-6-19-16z" fill="{c1}"/>
<path d="M186 190h140l-4 50H190z" fill="{c2}" opacity=".7"/>
<ellipse cx="256" cy="190" rx="70" ry="10" fill="{c2}"/>
<g fill="#fff" opacity=".6"><circle cx="232" cy="270" r="6"/><circle cx="270" cy="320" r="4"/><circle cx="250" cy="350" r="5"/><circle cx="286" cy="250" r="3"/></g>
<path d="M290 70l-30 200" stroke="#fff" stroke-width="12" stroke-linecap="round"/><path d="M290 70l-30 200" stroke="#E36A5A" stroke-width="12" stroke-dasharray="14 14" stroke-linecap="round"/>
{garnish}
<path d="M180 140h152l-18 250c-1 14-12 22-26 22h-64c-14 0-25-8-26-22z" fill="none" stroke="#fff" stroke-width="5" opacity=".9"/>
<rect x="198" y="200" width="12" height="170" rx="6" fill="url(#gloss)"/>''')
items['jus-orange'] = juice(('#FFF0D9', '#F6B657'), '#F39C1F', '#FFC55A', '''
<circle cx="326" cy="150" r="46" fill="#F39C1F"/><circle cx="326" cy="150" r="38" fill="#FFD37A"/>
<g stroke="#F39C1F" stroke-width="4"><path d="M326 114v72M290 150h72M301 125l50 50M351 125l-50 50"/></g>''')
items['citronnade'] = juice(('#FBF7D8', '#D9DA7A'), '#F2E27A', '#FFF3A8', '''
<circle cx="326" cy="150" r="44" fill="#E8CF2E"/><circle cx="326" cy="150" r="36" fill="#FFF2A0"/>
<g stroke="#E8CF2E" stroke-width="4"><path d="M326 116v68M292 150h68M302 126l48 48M350 126l-48 48"/></g>
<path d="M214 186c-24-30-6-60 24-62-2 30-4 48-24 62z" fill="#46A858"/>''')
items['smoothie'] = juice(('#FDE7EA', '#EE9AA8'), '#E8546E', '#F48A9C', '''
<path d="M316 118c-30 0-44 26-40 52 6 30 30 44 40 44s34-14 40-44c4-26-10-52-40-52z" fill="#E23D55"/>
<path d="M298 112c8-12 28-12 36 0-10 6-26 6-36 0z" fill="#46A858"/>
<g fill="#FFE3A3"><circle cx="304" cy="150" r="3"/><circle cx="326" cy="142" r="3"/><circle cx="314" cy="176" r="3"/><circle cx="336" cy="170" r="3"/></g>''')

# 6. Eau : bouteille
items['eau'] = frame('#E4F1FA', '#8FC2E6', '''
<rect x="226" y="70" width="60" height="34" rx="8" fill="#2F6FB5"/>
<path d="M232 104h48v30c40 24 56 56 56 100v150c0 18-14 30-30 30H206c-16 0-30-12-30-30V234c0-44 16-76 56-100z" fill="#CFE8F8" opacity=".9"/>
<path d="M180 250h152v130c0 16-12 28-28 28H208c-16 0-28-12-28-28z" fill="#8CC6EE" opacity=".8"/>
<rect x="176" y="240" width="160" height="70" fill="#2F6FB5"/><rect x="176" y="254" width="160" height="10" fill="#fff" opacity=".5"/>
<path d="M232 104h48v30c40 24 56 56 56 100v150c0 18-14 30-30 30H206c-16 0-30-12-30-30V234c0-44 16-76 56-100z" fill="none" stroke="#fff" stroke-width="4" opacity=".8"/>
<rect x="196" y="320" width="12" height="70" rx="6" fill="url(#gloss)"/><rect x="200" y="160" width="10" height="60" rx="5" fill="url(#gloss)"/>''')

# 7. Soda : canette
items['soda'] = frame('#FBE3E1', '#E58F86', '''
<path d="M196 110h120l10 22v240l-10 22H196l-10-22V132z" fill="#D7362C"/>
<rect x="186" y="132" width="140" height="240" fill="#E5483D"/>
<rect x="186" y="236" width="140" height="44" fill="#F39C1F"/><rect x="186" y="246" width="140" height="8" fill="#FFD37A"/><circle cx="256" cy="320" r="20" fill="#fff" opacity=".85"/>
<path d="M196 110h120l10 22H186z" fill="#C9CDD3"/><path d="M186 372h140l-10 22H196z" fill="#B7BCC4"/>
<ellipse cx="256" cy="110" rx="60" ry="8" fill="#DADDE2"/><rect x="236" y="104" width="34" height="8" rx="4" fill="#9AA1AB"/>
<rect x="198" y="140" width="16" height="226" rx="8" fill="url(#gloss)"/>
<g fill="#fff" opacity=".8"><circle cx="350" cy="160" r="6"/><circle cx="364" cy="200" r="4"/><circle cx="150" cy="190" r="5"/></g>''')

# 8. Croissant
items['croissant'] = frame('#FFF1D6', '#F0C27A', '''
<ellipse cx="256" cy="360" rx="190" ry="40" fill="#fff" opacity=".9"/>
<path d="M90 320c10-60 60-120 166-126s156 66 166 126c-30 20-60 10-78-10-24 30-62 40-88 40s-64-10-88-40c-18 20-48 30-78 10z" fill="#D98B2B"/>
<path d="M150 310c10-56 50-96 106-100 56 4 96 44 106 100-24 22-58 26-106 26s-82-4-106-26z" fill="#E9A443"/>
<path d="M200 300c4-46 26-74 56-78 30 4 52 32 56 78-18 14-36 16-56 16s-38-2-56-16z" fill="#F2BC5E"/>
<path d="M180 240c20 30 18 60 10 84M332 240c-20 30-18 60-10 84M120 296c30 0 50 10 64 28M392 296c-30 0-50 10-64 28" stroke="#B8701F" stroke-width="6" fill="none" stroke-linecap="round" opacity=".7"/>
<path d="M220 240c20-10 50-10 72 0" stroke="#FFE1A3" stroke-width="8" fill="none" stroke-linecap="round"/>''')

# 9. Bambalouni (beignet tunisien)
items['bambalouni'] = frame('#FFF1DC', '#EBBE86', '''
<ellipse cx="256" cy="360" rx="180" ry="40" fill="#fff" opacity=".9"/>
<path d="M256 170c-100 0-160 60-160 120s60 92 160 92 160-32 160-92-60-120-160-120zm0 88c38 0 56 12 56 26s-18 22-56 22-56-8-56-22 18-26 56-26z" fill="#D4943F" fill-rule="evenodd"/>
<path d="M256 182c-90 0-144 52-144 104 0 8 2 14 6 20 10-50 66-86 138-86s128 36 138 86c4-6 6-12 6-20 0-52-54-104-144-104z" fill="#E8B062"/>
<g fill="#fff"><circle cx="170" cy="250" r="5"/><circle cx="200" cy="222" r="4"/><circle cx="240" cy="206" r="5"/><circle cx="292" cy="210" r="4"/><circle cx="330" cy="228" r="5"/><circle cx="352" cy="262" r="4"/>
<circle cx="150" cy="290" r="4"/><circle cx="362" cy="300" r="5"/><circle cx="220" cy="240" r="3"/><circle cx="310" cy="244" r="3"/><circle cx="186" cy="330" r="4"/><circle cx="330" cy="334" r="4"/></g>''')

# 10. Gâteau : part en couches
items['gateau'] = frame('#FCE6EE', '#E7A3BC', '''
<ellipse cx="256" cy="372" rx="180" ry="34" fill="#fff"/>
<path d="M110 250l250-90 50 40v150H110z" fill="#6B3A22"/>
<path d="M110 250h300v140H110z" fill="#F7E3C4"/>
<rect x="110" y="282" width="300" height="20" fill="#E04F7A"/><rect x="110" y="334" width="300" height="20" fill="#E04F7A"/>
<path d="M110 250l250-90 50 40-300 50z" fill="#FFF6F0"/>
<path d="M110 250h300v12c-20 18-36-4-52 10-16 14-30-6-48 6-18 12-30-8-50 4-20 12-34-6-52 6-20 12-34-8-50 2-18 10-34-6-48 2z" fill="#FFF6F0"/>
<circle cx="330" cy="168" r="24" fill="#D7263D"/><path d="M330 144c4-20 18-30 30-30" stroke="#3E9B4F" stroke-width="5" fill="none"/>
<path d="M410 200v190" stroke="#E7CFAE" stroke-width="6"/>''', shadow_w=200, shadow_y=392)

# 11. Crêpe pliée au chocolat
items['crepe'] = frame('#FBEBD9', '#E2B585', '''
<ellipse cx="256" cy="350" rx="200" ry="56" fill="#fff"/>
<path d="M90 330c40-110 140-170 300-150-20 60-80 130-180 160-50 14-90 8-120-10z" fill="#E9B260"/>
<path d="M120 334c50-90 130-130 250-130-30 50-90 100-160 120-40 12-66 14-90 10z" fill="#F3CB80"/>
<path d="M150 300c30-16 50-4 80-20s40-30 80-34 40-8 50-20" stroke="#5B2E18" stroke-width="12" fill="none" stroke-linecap="round"/>
<path d="M170 318c40-6 70-20 100-30" stroke="#5B2E18" stroke-width="8" fill="none" stroke-linecap="round"/>
<g fill="#D98B2B" opacity=".5"><circle cx="230" cy="260" r="6"/><circle cx="300" cy="240" r="5"/><circle cx="200" cy="300" r="5"/></g>
<circle cx="380" cy="300" r="18" fill="#7B4A2A"/><circle cx="404" cy="312" r="14" fill="#8D5A36"/>''')

# 12. Sandwich / chapati / baguette
items['sandwich'] = frame('#FDF0D8', '#E9C07E', '''
<ellipse cx="256" cy="360" rx="200" ry="40" fill="#fff"/>
<path d="M80 300c0-40 40-70 176-70s176 30 176 70c0 26-40 46-176 46S80 326 80 300z" fill="#D69A45"/>
<path d="M86 292c10-14 40-24 60-18 20-14 50-10 64 0 20-12 50-12 64 0 20-12 50-12 64 0 20-8 50-2 64 10 10 4 18 8 22 14-10-24-60-52-170-52S96 266 86 292z" fill="#E2B060"/>
<path d="M96 282c30 10 50 0 70 8s40-6 60 2 40-6 60 2 40-8 60 0 40-6 60 4" stroke="#4FAE5B" stroke-width="14" fill="none" stroke-linecap="round"/>
<path d="M110 270c20 6 34-2 50 4M300 266c20 4 36-4 52 2" stroke="#E2463A" stroke-width="12" fill="none" stroke-linecap="round"/>
<path d="M90 268c0-44 50-80 166-80s166 36 166 80c-60-10-110-14-166-14s-106 4-166 14z" fill="#E8AE52"/>
<path d="M150 214l20 30M230 200l14 34M310 202l8 34M380 222l-6 30" stroke="#C58A33" stroke-width="7" stroke-linecap="round"/>''')

# 13. Pizza
items['pizza'] = frame('#FCE7DA', '#E69E72', '''
<circle cx="256" cy="268" r="160" fill="#D99A4E"/><circle cx="256" cy="268" r="138" fill="#E0452F"/>
<circle cx="256" cy="268" r="130" fill="#F7D27A"/>
<g fill="#C9302C"><circle cx="200" cy="220" r="20"/><circle cx="300" cy="210" r="18"/><circle cx="320" cy="300" r="20"/><circle cx="220" cy="320" r="18"/><circle cx="256" cy="268" r="16"/></g>
<g fill="#3E9B4F"><ellipse cx="240" cy="200" rx="10" ry="6"/><ellipse cx="290" cy="340" rx="10" ry="6"/><ellipse cx="180" cy="280" rx="10" ry="6"/><ellipse cx="340" cy="250" rx="10" ry="6"/></g>
<g fill="#2B2B2B"><circle cx="270" cy="236" r="6"/><circle cx="196" cy="350" r="5"/><circle cx="350" cy="214" r="5"/></g>
''', shadow_w=160, shadow_y=440)

# 14. Glace
items['glace'] = frame('#EFE6F7', '#B99AD8', '''
<path d="M200 250l56 170 56-170z" fill="#E0A85A"/>
<path d="M214 280l60 0M222 310l44 0M232 340l28 0M220 260l48 140M292 260l-48 140" stroke="#C98A3B" stroke-width="5"/>
<circle cx="226" cy="220" r="50" fill="#F7C6D9"/><circle cx="290" cy="222" r="48" fill="#FFF3D9"/>
<circle cx="258" cy="168" r="52" fill="#9B6A4C"/>
<path d="M214 252c14 10 26 0 36 8 12 8 24-4 36 4 10 6 22-2 30-8" stroke="#fff" stroke-width="10" fill="none" stroke-linecap="round" opacity=".7"/>
<circle cx="270" cy="114" r="14" fill="#D7263D"/>
<g fill="#fff" opacity=".7"><rect x="236" y="150" width="10" height="4" rx="2"/><rect x="266" y="172" width="10" height="4" rx="2"/><rect x="250" y="190" width="10" height="4" rx="2"/></g>''', shadow_w=80, shadow_y=430)

# 15. Chicha
items['chicha'] = frame('#E7ECF3', '#9DADC4', '''
<path d="M206 300c-30 20-40 50-30 80 10 30 40 40 80 40s70-10 80-40c10-30 0-60-30-80z" fill="#3A6EA5" opacity=".85"/>
<path d="M190 360c20 30 110 30 132 0" stroke="#fff" stroke-width="6" fill="none" opacity=".5"/>
<rect x="244" y="140" width="24" height="170" rx="6" fill="#C9A227"/>
<rect x="236" y="200" width="40" height="14" rx="6" fill="#B08A1A"/><rect x="236" y="250" width="40" height="14" rx="6" fill="#B08A1A"/>
<path d="M222 140h68l-10-40h-48z" fill="#B5512F"/><ellipse cx="256" cy="100" rx="30" ry="8" fill="#C9C9C9"/>
<g fill="#E8562F"><circle cx="246" cy="94" r="6"/><circle cx="266" cy="96" r="5"/></g>
<path d="M276 230c60 0 100 20 110 70s-20 90-60 100" stroke="#5A5F69" stroke-width="9" fill="none" stroke-linecap="round"/>
<path d="M210 120c-10-20 10-30 0-50M300 116c10-20-10-32 4-52" stroke="#fff" stroke-width="6" fill="none" stroke-linecap="round" opacity=".7"/>''', shadow_w=120, shadow_y=424)

# 16. Salade
items['salade'] = frame('#E6F3E2', '#9FCD93', '''
<path d="M100 250h312c0 90-70 150-156 150S100 340 100 250z" fill="#fff"/>
<path d="M412 250c0 90-70 150-156 150-50 0-90-20-118-54 130 20 220-30 274-96z" fill="#EDE7DE"/>
<ellipse cx="256" cy="250" rx="156" ry="30" fill="#F4F0EA"/>
<g><path d="M130 250c10-50 50-70 90-50-30 10-50 30-60 60z" fill="#53B463"/><path d="M380 250c-10-50-50-70-90-50 30 10 50 30 60 60z" fill="#46A858"/>
<path d="M190 240c10-60 70-80 110-40-40 0-70 20-90 50z" fill="#6CC46F"/>
<circle cx="230" cy="236" r="20" fill="#E2463A"/><circle cx="300" cy="230" r="18" fill="#E2463A"/><circle cx="264" cy="214" r="12" fill="#F2C94C"/>
<path d="M170 236c20-6 40-6 56 4" stroke="#7B2D8B" stroke-width="8" fill="none" stroke-linecap="round"/>
<g fill="#2B2B2B"><circle cx="330" cy="244" r="7"/><circle cx="200" cy="250" r="6"/></g></g>''')

# 17. Omelette / petit-déjeuner
items['omelette'] = frame('#FFF5D6', '#F2D27A', '''
<ellipse cx="256" cy="290" rx="190" ry="110" fill="#fff"/><ellipse cx="256" cy="286" rx="160" ry="88" fill="#F4EFE8"/>
<path d="M160 290c0-50 60-80 110-70 50 8 90 30 90 70 0 40-60 60-110 56s-90-16-90-56z" fill="#FFFDF7"/>
<circle cx="250" cy="280" r="38" fill="#F5A623"/><circle cx="240" cy="270" r="12" fill="#FFD27A"/>
<g fill="#3E9B4F"><circle cx="190" cy="310" r="5"/><circle cx="320" cy="260" r="5"/><circle cx="300" cy="320" r="4"/></g>
<g fill="#D7263D"><circle cx="200" cy="260" r="4"/><circle cx="330" cy="300" r="4"/></g>''', shadow_w=190, shadow_y=400)

# 18. Plat (brochette, viande)
items['plat'] = frame('#FBE6D8', '#E2A07A', '''
<ellipse cx="256" cy="300" rx="200" ry="110" fill="#fff"/><ellipse cx="256" cy="296" rx="170" ry="88" fill="#F4EFE8"/>
<path d="M110 340L400 230" stroke="#9C9C9C" stroke-width="6" stroke-linecap="round"/>
<g><rect x="150" y="290" width="44" height="44" rx="10" fill="#8B4A26" transform="rotate(-20 172 312)"/><rect x="200" y="270" width="40" height="40" rx="10" fill="#E2463A" transform="rotate(-20 220 290)"/>
<rect x="244" y="252" width="44" height="44" rx="10" fill="#7A3E1F" transform="rotate(-20 266 274)"/><rect x="292" y="236" width="40" height="40" rx="10" fill="#53B463" transform="rotate(-20 312 256)"/>
<rect x="336" y="216" width="44" height="44" rx="10" fill="#8B4A26" transform="rotate(-20 358 238)"/></g>
<g fill="#F2E6C9"><ellipse cx="200" cy="360" rx="40" ry="14"/><ellipse cx="320" cy="350" rx="40" ry="14"/></g>''', shadow_w=200, shadow_y=400)

# 19. Par défaut : cloche de service
items['defaut'] = frame('#FFF4E2', '#EDC88E', '''
<ellipse cx="256" cy="350" rx="190" ry="30" fill="#E9E2D6"/><rect x="66" y="330" width="380" height="20" rx="10" fill="#D6CCBC"/>
<path d="M96 330c0-96 70-160 160-160s160 64 160 160z" fill="#C9CDD3"/>
<path d="M96 330c0-96 70-160 160-160-60 20-110 80-110 160z" fill="#E4E7EB"/>
<circle cx="256" cy="160" r="18" fill="#B7BCC4"/>
<path d="M140 300c4-50 34-90 74-106" stroke="#fff" stroke-width="10" fill="none" stroke-linecap="round" opacity=".8"/>''')

# Produits du stock
items['grains-cafe'] = frame('#F6E6D6', '#C99A72', ''.join(
    f'<g transform="translate({x} {y}) rotate({r})"><ellipse rx="34" ry="24" fill="#5B3420"/><path d="M-30 0c20-8 40 8 60 0" stroke="#2E180D" stroke-width="5" fill="none"/><ellipse cx="-10" cy="-10" rx="14" ry="5" fill="#8A5634" opacity=".7"/></g>'
    for x, y, r in [(200, 270, -20), (290, 250, 25), (250, 330, 10), (330, 330, -35), (170, 350, 40), (300, 180, -10), (210, 190, 30)]))
items['lait'] = frame('#E9F0F8', '#A9C1DE', '''
<path d="M206 120h100v40l30 50v190c0 10-8 18-18 18H194c-10 0-18-8-18-18V210l30-50z" fill="#fff"/>
<path d="M176 250h160v150c0 10-8 18-18 18H194c-10 0-18-8-18-18z" fill="#3A6EA5"/>
<path d="M176 250c30 20 60-10 80 6s50 10 80-6" fill="#fff"/>
<rect x="206" y="104" width="100" height="22" rx="6" fill="#2F6FB5"/>
<rect x="190" y="220" width="12" height="160" rx="6" fill="url(#gloss)"/>''')
items['sucre'] = frame('#F7F1EA', '#D8C7B2', ''.join(
    f'<g transform="translate({x} {y}) rotate({r})"><rect x="-40" y="-40" width="80" height="80" rx="10" fill="#fff"/><rect x="-40" y="-40" width="80" height="22" rx="8" fill="#F1ECE4"/><g fill="#E6DFD4"><circle cx="-14" cy="6" r="4"/><circle cx="12" cy="20" r="3"/><circle cx="18" cy="-6" r="3"/></g></g>'
    for x, y, r in [(200, 300, -12), (300, 290, 15), (250, 220, 5)]))
items['charbon'] = frame('#ECE8E4', '#A89C92', ''.join(
    f'<g transform="translate({x} {y}) rotate({r})"><rect x="-36" y="-28" width="72" height="56" rx="10" fill="#2F2F33"/><rect x="-36" y="-28" width="72" height="14" rx="8" fill="#4A4A50"/><path d="M-20 10h40" stroke="#E8562F" stroke-width="5" stroke-linecap="round" opacity=".9"/></g>'
    for x, y, r in [(200, 320, -8), (300, 316, 12), (250, 250, 3), (330, 240, -20)]))
items['verre'] = frame('#EAF3F6', '#A9CFDA', '''
<path d="M196 150h120l-12 230c-1 10-9 18-19 18h-58c-10 0-18-8-19-18z" fill="#fff" opacity=".6"/>
<path d="M196 150h120l-12 230c-1 10-9 18-19 18h-58c-10 0-18-8-19-18z" fill="none" stroke="#fff" stroke-width="6"/>
<path d="M200 220h112" stroke="#fff" stroke-width="4" opacity=".7"/>
<rect x="210" y="164" width="12" height="200" rx="6" fill="url(#gloss)"/>''')
items['sirop'] = frame('#FBE2EC', '#E48CAE', '''
<rect x="232" y="80" width="48" height="40" rx="6" fill="#7B2D52"/>
<path d="M236 120h40v40c34 18 50 44 50 80v150c0 16-12 28-28 28h-84c-16 0-28-12-28-28V240c0-36 16-62 50-80z" fill="#C2185B"/>
<rect x="186" y="260" width="140" height="90" rx="6" fill="#FFF3F7"/><circle cx="256" cy="305" r="24" fill="#E91E63"/><path d="M246 284c4-10 16-12 22-6" stroke="#46A858" stroke-width="5" fill="none"/>
<rect x="200" y="176" width="12" height="70" rx="6" fill="url(#gloss)"/>''')

for k, svg in items.items():
    open(f'{OUT}/{k}.svg', 'w').write(svg)
print(len(items), 'illustrations')
