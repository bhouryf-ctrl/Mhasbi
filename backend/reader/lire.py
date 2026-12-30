"""Lecture des factures et des tickets de caisse sans service extérieur.

RapidOCR lit les chiffres, Tesseract (français) rend les accents et les espaces, puis des règles et des calculs
(quantité × prix = total, HT + TVA + timbre = net, prix de la carte) retrouvent les colonnes et disent ce qui est sûr.
Appelé par App\\Service\\Reading\\LocalDocumentReader : une demande JSON sur l'entrée, une réponse JSON sur la sortie.
Montants en millimes. « conf » sous 0,85 : l'application demande de vérifier.
"""

import difflib, json, os, re, subprocess, sys, unicodedata

os.environ.setdefault('OMP_THREAD_LIMIT', '1')
import cv2, numpy as np
import onnxruntime as ort

SURE = 0.95
REREAD = 0.88
DOUBT = 0.5
# Petit serveur : un seul fil et pas de réserve de mémoire
_Session = ort.InferenceSession


class _SmallSession(_Session):
    def __init__(self, path, sess_options=None, **_):
        o = ort.SessionOptions()
        o.intra_op_num_threads = 1
        o.inter_op_num_threads = 1
        o.enable_cpu_mem_arena = False
        o.enable_mem_pattern = False
        o.log_severity_level = 4
        super().__init__(path, o, providers=['CPUExecutionProvider'])


ort.InferenceSession = _SmallSession
from rapidocr_onnxruntime import RapidOCR  # noqa: E402 (après le réglage ci-dessus)
import rapidocr_onnxruntime.utils as _utils  # noqa: E402

_utils.InferenceSession = _SmallSession
cv2.setNumThreads(1)
_engine = None


def ocr():
    global _engine
    if _engine is None:
        _engine = RapidOCR()
        _engine.text_recognizer.rec_batch_num = 1
        _engine.text_cls.cls_batch_num = 1
        for step in _engine.text_detector.preprocess_op:
            if hasattr(step, 'limit_side_len'):
                step.limit_side_len = 32
    return _engine


BANDS = 4
DETECT_SIDE = 1440


def find_text(im):
    """Repère les textes par bandes qui se recouvrent : la mémoire est divisée d'autant."""
    k = min(1, DETECT_SIDE / max(im.shape[:2]))
    s = cv2.resize(im, None, fx=k, fy=k, interpolation=cv2.INTER_AREA)
    H = s.shape[0]
    st = H / BANDS
    ov = 48
    out = []
    for i in range(BANDS):
        a = max(0, int(i * st) - ov)
        z = min(H, int((i + 1) * st) + ov)
        t = np.full((-(-(z - a) // 32) * 32, -(-s.shape[1] // 32) * 32, 3), 255, np.uint8)
        t[: z - a, : s.shape[1]] = s[a:z]
        b, _ = ocr().text_detector(t)
        for q in ([] if b is None else b):
            y0, y1 = q[:, 1].min() + a, q[:, 1].max() + a
            if (i == 0 or y0 > a + 4) and (i == BANDS - 1 or y1 < z - 4):  # coupé par le bord : entier dans l'autre bande
                out.append(np.float32((q + [0, a]) / k))
    # un texte du recouvrement est vu deux fois : le plus grand cadre reste
    kept = []
    for q in sorted(out, key=lambda q: -np.ptp(q[:, 0]) * np.ptp(q[:, 1])):
        x, y, w, h = q[:, 0].min(), q[:, 1].mean(), np.ptp(q[:, 0]), np.ptp(q[:, 1])
        if not any(abs(o[:, 1].mean() - y) < 0.5 * h and min(o[:, 0].max(), x + w) - max(o[:, 0].min(), x) > 0.6 * w for o in kept):
            kept.append(q)
    return sorted(kept, key=lambda q: (q[:, 1].mean(), q[:, 0].min()))


def read_text(im, upright=False):
    """Textes de l'image : [coins, texte, certitude]. Une photo prise de côté ou à l'envers est d'abord remise droite."""
    boxes = find_text(im)
    if not boxes:
        return im, []
    side = lambda b, i, j: np.linalg.norm(b[i] - b[j])
    if not upright and np.mean([side(b, 0, 3) > 1.5 * side(b, 0, 1) for b in boxes]) > 0.6:
        return read_text(cv2.rotate(im, cv2.ROTATE_90_CLOCKWISE))
    crops = ocr().get_crop_img_list(im, np.array(boxes))
    crops, turned, _ = ocr().text_cls(crops)
    if not upright:
        wide = [t[0] == '180' and t[1] > 0.9 for t, b in zip(turned, boxes) if side(b, 0, 1) > 3 * side(b, 0, 3)]
        if len(wide) > 4 and np.mean(wide) > 0.6:
            return read_text(cv2.rotate(im, cv2.ROTATE_180), True)
    read, _ = ocr().text_recognizer(crops)
    return im, [[b, t[0], float(t[1])] for b, t in zip(boxes, read) if float(t[1]) >= 0.5]


def plain(s):
    s = s.replace('Œ', 'OE').replace('œ', 'oe')
    return ''.join(c for c in unicodedata.normalize('NFD', s) if not unicodedata.combining(c)).lower()


def key(s):
    return re.sub(r'[^a-z0-9]', '', plain(s))


def sim(a, b):
    return difflib.SequenceMatcher(None, key(a), key(b)).ratio()


# --- image -------------------------------------------------------------
def straighten(im):
    """Redresse la feuille si ses quatre coins se voient."""
    h, w = im.shape[:2]
    k = 700 / max(h, w)
    s = cv2.resize(im, None, fx=k, fy=k, interpolation=cv2.INTER_AREA)
    g = cv2.GaussianBlur(cv2.cvtColor(s, cv2.COLOR_BGR2LAB), (7, 7), 0)
    best = None
    L = g[..., 0]
    masks = [
        cv2.threshold(L, 0, 255, cv2.THRESH_OTSU)[1],
        cv2.dilate(cv2.Canny(L, 30, 90), np.ones((5, 5))),
        cv2.threshold(255 - cv2.cvtColor(cv2.GaussianBlur(s, (7, 7), 0), cv2.COLOR_BGR2HSV)[..., 1], 0, 255, cv2.THRESH_OTSU)[1],
    ]
    for m in masks:
        m = cv2.morphologyEx(m, cv2.MORPH_CLOSE, np.ones((15, 15)))
        for c in cv2.findContours(m, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)[0]:
            hu = cv2.convexHull(c)
            A = cv2.contourArea(hu)
            if A < 0.2 * s.shape[0] * s.shape[1]:
                continue
            for e in (0.02, 0.03, 0.05):
                q = cv2.approxPolyDP(hu, e * cv2.arcLength(hu, True), True)
                if len(q) == 4:
                    q = q.reshape(4, 2).astype(np.float32)
                    fit = A / max(cv2.contourArea(q), 1)
                    if 0.95 < fit < 1.05 and (best is None or A > best[0]):
                        best = (A, q)
                    break
    if best is None or best[0] > 0.985 * s.shape[0] * s.shape[1]:
        return im
    q = best[1] / k
    su = q.sum(1)
    d = q[:, 0] - q[:, 1]
    q = np.float32([q[su.argmin()], q[d.argmax()], q[su.argmax()], q[d.argmin()]])
    W = int(max(np.linalg.norm(q[0] - q[1]), np.linalg.norm(q[3] - q[2])))
    H = int(max(np.linalg.norm(q[0] - q[3]), np.linalg.norm(q[1] - q[2])))
    return cv2.warpPerspective(
        im, cv2.getPerspectiveTransform(q, np.float32([[0, 0], [W, 0], [W, H], [0, H]])), (W, H), flags=cv2.INTER_CUBIC
    )


class Page:
    pass


class Cell(dict):
    __eq__ = object.__eq__
    __ne__ = object.__ne__
    __hash__ = object.__hash__


def page(im, size=2000):
    im = straighten(im)
    k = size / max(im.shape[:2])
    if k < 1 or max(im.shape[:2]) < 1500:
        im = cv2.resize(im, None, fx=k, fy=k, interpolation=cv2.INTER_AREA if k < 1 else cv2.INTER_CUBIC)
    im, r = read_text(im)
    C = []
    for b, t, s in r:
        b = np.float32(b)
        w = np.linalg.norm(b[1] - b[0])
        h = np.linalg.norm(b[3] - b[0])
        C.append(
            Cell(
                b=b,
                t=t.strip(),
                s=float(s),
                x=b[:, 0].mean(),
                y=b[:, 1].mean(),
                x0=b[:, 0].min(),
                x1=b[:, 0].max(),
                w=w,
                h=h,
                sl=(b[1][1] - b[0][1] + b[2][1] - b[3][1]) / max(1, b[1][0] - b[0][0] + b[2][0] - b[3][0]),
            )
        )
    for c in list(C):  # prix et quantité collés : « 6,200 24 », « 1.50057 »
        m = re.fullmatch(r'(\d{1,4}[.,]\d{3})\s*(\d{1,3})', c['t'])
        if m:
            k = (len(m[1]) + 0.6) / (len(m[1]) + len(m[2]) + 1.2)
            C.remove(c)
            for t, a, z in ((m[1], 0, k), (m[2], k, 1)):
                b = c['b']
                b = np.float32([b[0] + a * (b[1] - b[0]), b[0] + z * (b[1] - b[0]), b[3] + z * (b[2] - b[3]), b[3] + a * (b[2] - b[3])])
                C.append(Cell(c, b=b, t=t, x=b[:, 0].mean(), y=b[:, 1].mean(), x0=b[:, 0].min(), x1=b[:, 0].max(), w=c['w'] * (z - a)))
    p = Page()
    p.im = im
    p.c = C
    if not C:
        p.rows = []
        return p
    # pente des lignes, qui varie dans la page (biais, papier courbe)
    H, W = im.shape[:2]
    X = np.array([[1, c['x'] / W - 0.5, c['y'] / H - 0.5] for c in C])
    S = np.array([c['sl'] for c in C])
    wt = np.array([c['w'] if c['w'] > 3 * c['h'] else 0.01 for c in C])
    for _ in range(4):
        co = np.linalg.lstsq(X.T * wt @ X + np.diag([1, 300, 300]) * wt.sum() * 1e-4, X.T * wt @ S, rcond=None)[0]
        wt = wt * (np.abs(S - X @ co) < max(0.01, 2 * np.median(np.abs(S - X @ co)))) + 1e-6
    p.co = co

    def flat(x, y):
        u = x / W - 0.5
        return y - W * (co[0] * u + co[1] * u * u / 2 + co[2] * (y / H - 0.5) * u)

    p.flat = flat
    for c in C:
        c['f'] = flat(c['x'], c['y'])
    hh = np.median([c['h'] for c in C])
    rows = []
    for c in sorted(C, key=lambda c: c['f']):
        for r in rows[-3:]:
            if abs(np.mean([d['f'] for d in r]) - c['f']) < 0.45 * min(max(c['h'], 0.8 * hh), 1.6 * hh) and all(
                c['x0'] > d['x1'] - 0.7 * hh or c['x1'] < d['x0'] + 0.7 * hh for d in r
            ):
                r.append(c)
                break
        else:
            rows.append([c])
    p.rows = [sorted(r, key=lambda c: c['x']) for r in rows]
    p.hh = hh
    return p


def crop(p, x0, x1, f, h, row=()):
    """Relit une case vide : les chiffres isolés échappent souvent à la première lecture."""
    m = (x0 + x1) / 2
    for c in row:
        if c['x'] < m:
            x0 = max(x0, c['x1'] - 0.1 * h)
        else:
            x1 = min(x1, c['x0'] + 0.1 * h)
    H, W = p.im.shape[:2]
    xc = (x0 + x1) / 2
    y = f
    for _ in range(3):
        y += f - p.flat(xc, y)
    y0, y1 = int(max(0, y - 0.75 * h)), int(min(H, y + 0.75 * h))
    x0, x1 = int(max(0, x0)), int(min(W, x1))
    if x1 - x0 < 8 or y1 - y0 < 8:
        return '', 0
    c = p.im[y0:y1, x0:x1]
    g = cv2.cvtColor(c, cv2.COLOR_BGR2GRAY)
    bg = cv2.medianBlur(g, min(31, (min(g.shape) // 2) * 2 - 1) if min(g.shape) > 6 else 3)
    d = cv2.normalize(cv2.subtract(bg, g), None, 0, 255, cv2.NORM_MINMAX)
    n, _, st, _ = cv2.connectedComponentsWithStats(cv2.threshold(d, 0, 255, cv2.THRESH_OTSU)[1])
    cw = g.shape[1]
    ok = [s for s in st[1:] if 0.3 * h < s[3] < 1.05 * h and s[2] < 1.2 * h and s[4] > 0.03 * h * h and s[0] > 1 and s[0] + s[2] < cw - 1]
    if not ok:
        return '', 0
    if ok:
        a = max(0, min(s[0] for s in ok) - int(0.35 * h))
        b = max(s[0] + s[2] for s in ok) + int(0.35 * h)
        c = c[:, a:b]
    r = ocr().text_recognizer([cv2.copyMakeBorder(c, 4, 4, 6, 6, cv2.BORDER_REPLICATE)])[0]
    t, s = r[0][:2] if r else ('', 0)
    return t.strip(), float(s)


def accents(p, cells):
    """Tesseract relit les textes ; gardé seulement s'il lit la même chose, avec les accents et les espaces en plus."""
    if not cells:
        return
    B = []
    y = 10
    pos = []
    for c in cells:
        b = c['b']
        e = 0.18 * c['h']
        H = 44
        W = max(20, int(c['w'] / c['h'] * H))
        src = np.float32([b[0] + [-e, -e], b[1] + [e, -e], b[2] + [e, e], b[3] + [-e, e]])
        i = cv2.warpPerspective(
            p.im, cv2.getPerspectiveTransform(src, np.float32([[0, 0], [W, 0], [W, H], [0, H]])), (W, H), flags=cv2.INTER_CUBIC
        )
        g = cv2.cvtColor(i, cv2.COLOR_BGR2GRAY)
        g = cv2.normalize(g, None, 0, 255, cv2.NORM_MINMAX)
        if np.median(g) < 110:
            g = 255 - g
        B.append(g)
        pos.append(y)
        y += H + 26
    M = np.full((y, max(g.shape[1] for g in B) + 40), 255, np.uint8)
    for g, yy in zip(B, pos):
        M[yy : yy + 44, 20 : 20 + g.shape[1]] = np.clip(g.astype(int) + (255 - int(np.percentile(g, 80))), 0, 255)
    r = subprocess.run(
        ['tesseract', '-', '-', '-l', 'fra', '--psm', '6', '--dpi', '200', 'tsv'],
        input=cv2.imencode('.png', M)[1].tobytes(),
        capture_output=True,
        timeout=120,
    ).stdout.decode()
    T = {}
    for l in r.split('\n')[1:]:
        f = l.split('\t')
        if len(f) > 11 and f[11].strip():
            m = int(f[7]) + int(f[9]) / 2
            j = min(range(len(pos)), key=lambda j: abs(pos[j] + 22 - m))
            T.setdefault(j, []).append((int(f[6]), f[11]))
    for j, c in enumerate(cells):
        t = ' '.join(w for _, w in sorted(T.get(j, []))).strip(' |_-.:;‘’\'"[]')
        if t and sim(t, c['t']) >= 0.88 and re.sub(r'\D', '', t) == re.sub(r'\D', '', c['t']):
            c['t'] = t.replace('’', "'")


# --- nombres -----------------------------------------------------------
FIX = str.maketrans('OoQDlI|SB', '000011158')


def money(t, loose=False):
    t = re.sub(r'(?i)\s*(dt|tnd|dinars?)\.?$', '', t.strip())
    t = re.sub(r'(?i)^(dt|tnd)\s*', '', t)
    if not re.search(r'\d', t):
        return None
    if re.search('[A-Za-z]', t):
        t2 = t.translate(FIX)
        if re.search('[A-Za-z]', t2) or len(re.findall('[A-Za-z]', t)) > 1:
            return None
        t = t2
    t = t.replace('，', ',').replace("'", ' ').strip()
    m = re.fullmatch(r'-?(\d{1,3}(?:[ .,]\d{3})*|\d+)\s?[.,]\s?(\d{3})', t)
    if m:
        return int(re.sub(r'\D', '', m[1])) * 1000 + int(m[2])
    m = re.fullmatch(r'(\d+)[.,](\d{1,2})', t)
    if m:
        return int(m[1]) * 1000 + int(m[2].ljust(3, '0'))
    if loose:  # virgule effacée : le dinar a toujours trois décimales
        d = re.sub(r'[ .,:;]', '', t)
        if re.fullmatch(r'[1-9]\d{3,7}', d) and not re.fullmatch(r'\d{1,2}[:hH]\d\d', t):
            return int(d)
    return None


def qty(t):
    t = t.strip().replace('，', ',')
    t = re.sub(r'(?i)^[x×]\s*|\s*[x×]$', '', t)
    if re.fullmatch('[OoQDlI|SB0-9.,]+', t) and re.search(r'\d', t):
        t = t.translate(FIX)
    if re.fullmatch(r'\d{1,5}', t):
        return float(t)
    m = re.fullmatch(r'(\d{1,4})[.,](\d{1,3})', t)
    return float(m[1] + '.' + m[2]) if m else None


UNIT = r'(kg|kgs|g|gr|l|lt|litres?|ml|cl|pieces?|pcs?|pc|u|unites?|cartons?|ctn|crt|bouteilles?|btl?|bt|paquets?|pqt|boites?|bte|plateaux?|caisses?|sacs?|packs?|fardeaux?|sachets?|barquettes?|bidons?|seaux?|douzaines?|dz|rouleaux?|lots?|palettes?|pots?|bouquets?|bottes?|bacs?|fut|futs?|jeux?)'


def isunit(t):
    return re.fullmatch(UNIT + r'\.?', plain(t).strip()) is not None


def pct(t):
    m = re.fullmatch(r'(\d{1,2})(?:[.,]\d+)?\s*%', t.strip())
    return int(m[1]) if m else None


def date(t):
    m = re.search(r'(?<!\d)(\d{1,2})\s?[/.\-]\s?(\d{1,2})\s?[/.\-]\s?(20\d\d|\d\d(?!\d))', t) or re.search(
        r'(?<!\d)(\d\d)[/1](\d\d)[/1](20\d\d)(?!\d)', t
    )
    if m:
        d, mo, y = map(int, m.groups())
    else:
        m = re.search(r'(20\d\d)[/.\-](\d\d)[/.\-](\d\d)', t)
        if m:
            y, mo, d = map(int, m.groups())
        else:
            M = ['jan', 'fev', 'mar', 'avr', 'mai', 'juin', 'juil', 'aou', 'sep', 'oct', 'nov', 'dec']
            m = re.search(r'(\d{1,2})\s?([a-z]{3,9})\.?\s?(20\d\d)', plain(t))
            if not m:
                return None
            mo = next((i + 1 for i, a in enumerate(M) if m[2].startswith(a)), 0)
            d, y = int(m[1]), int(m[3])
    if y < 100:
        y += 2000
    return f'{y}-{mo:02}-{d:02}' if 1 <= mo <= 12 and 1 <= d <= 31 else None


# --- facture -----------------------------------------------------------
HEAD = dict(
    d=r'^(designation|article|libelle|description|produit)',
    q=r'^(qte|quant|qt)',
    u=r'^(unite|un\.?$|u\.?$|cond|u/?m$)',
    p=r'^(p\.?\s?u|prix|pu)',
    v=r'^(tva|taux|t\.v\.a)',
    r=r'^(rem|remise|rse)',
    t=r'^(total|montant|mt|mnt|m\.?\s?ht)',
    c=r'^(ref|code|n°?$)',
)


def header(row):
    H = {}
    for c in row:
        t = plain(c['t'])
        for k, r in HEAD.items():
            if re.search(r, t):
                if k in H and k in 'pt':
                    H[k + '2'] = c
                else:
                    H.setdefault(k, c)
                break
    return H if len(H) >= 3 and ('t' in H or 'p' in H) and all(money(c['t']) is None for c in row) else None


def totals(rows, R):
    for r in rows:  # HT, TVA, timbre et net côte à côte : l'addition les reconnaît
        v = [(money(c['t'], True), c['s']) for c in r if money(c['t'], True) is not None]
        if len(v) == 4 and abs(v[0][0] + v[1][0] + v[2][0] - v[3][0]) <= 2 and v[0][0] > v[1][0] >= v[2][0] > 0:
            R.update(zip(('ht', 'tva', 'st', 'ttc'), v))
    for a, b in zip(rows, rows[1:]):
        lab = [c for c in a if re.search('[A-Za-z]{2}', c['t']) and money(c['t']) is None]
        am = [c for c in b if money(c['t'], True) is not None]
        if len(lab) >= 3 and len(am) >= 3 and len(am) == len(b) and any(re.search('ttc|apayer', key(c['t'])) for c in lab):
            for c in am:
                l = key(min(lab, key=lambda d: abs(d['x'] - c['x']))['t'])
                v = (money(c['t'], True), c['s'])
                k = (
                    'st'
                    if 'timbre' in l
                    else 'ttc' if re.search('ttc|apayer', l) else 'tva' if 'tva' in l else 'ht' if re.search('ht|hors', l) else None
                )
                if k:
                    R.setdefault(k, v)
    for r in rows:
        t = key(' '.join(c['t'] for c in r))
        am = [(money(c['t'], True), c) for c in r]
        am = [a for a in am if a[0] is not None]
        for c in r:  # libellé et montant collés
            m = re.search(r'(\d[\d .,]*[.,]\s?\d{3})\s*(?:DT|TND)?$', c['t'])
            if m and money(c['t']) is None and money(m[1]) is not None:
                am.append((money(m[1]), c))
        if not am:
            continue
        # le libellé le plus proche, à gauche du montant : un autre tableau peut être sur la même ligne
        v, c = max(am, key=lambda a: a[1]['x'])
        L = [key(d['t']) for d in r if d['x'] <= c['x'] and re.search('[A-Za-z]{2}', re.sub(r'(?i)\d\s*(dt|tnd)\b', '', d['t']))]
        l = L[-1] if L else ''
        put = lambda k: R.setdefault(k, (v, c['s']))
        if re.search('timbre', l):
            put('st')
        elif re.search('netapayer|totalttc|netttc|ttc|montantapayer|apayer', l):
            put('ttc')
        elif re.search('totaltva|tva$|tvatotal', l) or re.match(r'tva\d*', l):
            if re.match(r'tva\d+', l):
                R.setdefault('tvas', []).append(v)
            put('tva')
        elif re.search('nethorstaxe|netht|totalnetht', l):
            R['ht'] = (v, c['s'])
        elif re.search('totalht|totalhors|montantht|totalbrut|soustotal', l):
            put('ht')


def invoice(ims):
    R = dict(lines=[])
    T = {}
    for n, im in enumerate(ims):  # une page à la fois en mémoire
        p = page(im)
        rows = p.rows
        hi = next((i for i, r in enumerate(rows) if header(r)), None)
        H = header(rows[hi]) if hi is not None else None
        if n == 0:
            identity(p, rows[: hi if hi is not None else len(rows) // 2 + 3], R)
        body = rows[hi + 1 :] if hi is not None else rows
        end = next(
            (
                i
                for i, r in enumerate(body)
                if any(
                    re.match(
                        'total|soustotal|basehorstaxe|nethor|arrete|suitepage|areporter|taux|baseht|base$|montantht|montanttva|tva\d*$|droitdetimbre|timbre|netapayer',
                        key(c['t']),
                    )
                    for c in r
                )
            ),
            len(body),
        )
        cells = []
        # désignation sur deux lignes : chaque texte seul rejoint la ligne de chiffres la plus proche
        B = body[:end]
        nb = [r for r in B if any(money(c['t']) is not None for c in r)]
        fy = lambda r: np.mean([c['f'] for c in r])
        extra = {}
        if H and 'd' in H:
            for r in list(B):
                if r in nb or len(r) > 1 or not nb or not re.search('[A-Za-z]', r[0]['t']):
                    continue
                n_ = min(nb, key=lambda m: abs(fy(m) - fy(r)))
                if abs(fy(n_) - fy(r)) < 1.7 * p.hh and abs(r[0]['x'] - H['d']['x']) < max(6 * p.hh, 2 * H['d']['w']):
                    extra.setdefault(id(n_), []).append(r[0])
                    B.remove(r)
            for m in nb:
                if id(m) in extra and not any(re.search('[A-Za-z]{2}', c['t']) and not isunit(c['t']) for c in m):
                    m.insert(0, Cell(extra[id(m)].pop(0), f=fy(m)))
        for r in B:
            L = line(p, r, H)
            if L and extra.get(id(r)):
                L['more'] = extra[id(r)][0]
            if L:
                R['lines'].append(L)
                cells.append(L)
            elif (
                R['lines']
                and len(r) == 1
                and H
                and 'd' in H
                and money(r[0]['t']) is None
                and cells
                and abs(r[0]['x0'] - cells[-1]['c']['x0']) < 2 * p.hh
                and r[0]['f'] - cells[-1]['f'] < 1.6 * p.hh
            ):
                cells[-1]['more'] = r[0]  # désignation sur deux lignes
        accents(p, [l['c'] for l in cells if l.get('c')] + [l['more'] for l in cells if 'more' in l])
        for l in cells:
            l['d'] = (
                clean(' '.join(c['t'] for c in sorted([l['c']] + ([l['more']] if 'more' in l else []), key=lambda c: c['y'])))
                if l.get('c')
                else None
            )
            if l['u']:
                l['u'] = l['u']['t']
            l.pop('c', None)
            l.pop('more', None)
            l.pop('f', None)
        totals(body[end:], T)
    if len(T.get('tvas', [])) > 1:
        T['tva'] = (sum(T['tvas']), 0.9)
    g = lambda k: T.get(k, (None,))[0]
    ht, tva, st, ttc = map(g, ('ht', 'tva', 'st', 'ttc'))
    su = sum(l['t'] or 0 for l in R['lines'])
    ok = False
    if None not in (ht, tva, ttc):
        d = ttc - ht - tva
        near_ = lambda: any(abs(tva - ht * x / 100) <= 3 for x in (7, 13, 19)) and abs(su - ht) <= 5
        if d != (st or 0) and st is not None and near_():
            ttc = ht + tva + st
            R['fix'] = 'ttc'
            d = st
        ok = abs(d - (st or 0)) <= 2 or (st is None and d in (0, 1000, 600))
        st = st if st is not None else d if ok else None
    elif ttc is not None and st is not None and ht is not None:
        tva = ttc - ht - st if ttc >= ht + st else None
    elif ttc is not None and st is not None and tva is not None:
        ht = ttc - tva - st
    elif ttc is None and None not in (ht, tva):
        ttc = ht + tva + (st or 0)
    R.update(ht=ht, tva=tva, st=st, ttc=ttc, ok=ok, sumok=ht is not None and abs(su - ht) <= 5)
    return R


def caps(s):
    """« SoDAS » : un ticket en majuscules le reste."""
    a = [c for c in s if c.isalpha()]
    return s.upper() if len(a) > 3 and sum(c.isupper() for c in a) > 0.65 * len(a) else s


def clean(s):
    return re.sub(r'\s+', ' ', s).strip(' |.:;')


def line(p, r, H):
    r = list(r)
    h = p.hh
    L = dict(d=None, q=None, u=None, p=None, t=None, c=None, f=float(np.mean([c['f'] for c in r])))
    why = 'lu'
    txt = [
        c
        for c in r
        if money(c['t']) is None and qty(c['t']) is None and pct(c['t']) is None and re.search('[A-Za-z]{2}', c['t']) and not isunit(c['t'])
    ]
    un = [c for c in r if isunit(c['t'])]
    L['u'] = un[0] if un else None
    num = [c for c in r if c not in txt and c not in un and pct(c['t']) is None]
    # quantité et unité dans la même case : « 5 kg »
    for c in r:
        m = re.fullmatch(r'(\d+(?:[.,]\d+)?)\s*([A-Za-zéîè]+)\.?', c['t'])
        if m and isunit(m[2]) and (H is None or 'q' in H and abs(c['x'] - H['q']['x']) < 4 * h):
            L['q'] = qty(m[1])
            L['u'] = Cell(c, t=m[2])
            num = [x for x in num if x is not c]
            un = []
            if c in txt:
                txt.remove(c)
    if H:
        near = lambda k, c: abs(c['x'] - H[k]['x']) if k in H else 1e9

        def col(c):
            return min(
                (k for k in H if k != 'd'), key=lambda k: min(abs(c['x'] - H[k]['x']), abs(c['x1'] - H[k]['x1']), abs(c['x0'] - H[k]['x0']))
            )

        G = {}
        for c in num:
            G.setdefault(col(c), c)
        tk = 't2' if 't2' in G and 'ht' not in key(H['t']['t']) else 't'
        pk = 'p'
        if tk in G:
            L['t'] = money(G[tk]['t'], True)
        if pk in G:
            L['p'] = money(G[pk]['t'], True)
        if 'q' in G and L['q'] is None:
            v = money(G['q']['t']) or 0
            if L['p'] is None and L['t'] and v and L['t'] % v == 0 and not un:  # le prix, décalé sous « Qté »
                L['p'], L['q'], L['unsure'] = v, L['t'] // v, True
            else:
                L['q'] = qty(G['q']['t'])
        if 'd' in H:
            rest = [c for c in txt if c['x'] < max(x['x'] for x in H.values())]
            c0 = [c for c in rest if not ('c' in H and near('c', c) < near('d', c) and abs(c['x0'] - H['c']['x0']) < 2 * h)]
            L['c'] = max(c0, key=lambda c: len(c['t'])) if c0 else None
    else:
        L['c'] = max(txt, key=lambda c: len(c['t'])) if txt else None
        ms = [c for c in num if money(c['t']) is not None]
        G = {}
        if ms:
            L['t'] = money(ms[-1]['t'])
        if len(ms) > 1:
            L['p'] = money(ms[-2]['t'])
        qs = [c for c in num if c not in ms[-2:]]
        if qs and L['q'] is None:
            L['q'] = qty(qs[-1]['t'])
    if L['c'] is None or (L['t'] is None and L['p'] is None):
        return None
    rem = next((pct(c['t']) for c in r if H and 'r' in H and pct(c['t']) is not None and near('r', c) < near('v', c)), 0) or 0
    f = 1 - rem / 100
    calc = lambda q, pr: q * pr * f
    ok = lambda q, pr, t: None not in (q, pr, t) and abs(calc(q, pr) - t) <= max(2, q * 0.6)
    reread = False
    if H:

        def redo(k, fn):
            if k not in H:
                return None
            a = H[k]
            w = max(a['w'], 3 * h)
            t, s = crop(p, a['x'] - w * 0.75, a['x'] + w * 0.75, L['f'], h, r)
            v = fn(t)
            return v if s > 0.5 else None

        if L['q'] is None and L['q'] is not False:
            L['q'] = redo('q', qty)
            reread = True
        if L['p'] is None:
            L['p'] = redo('p', money)
        if L['t'] is None:
            L['t'] = redo('t', money)
        if L['u'] is None:
            t = redo('u', lambda t: t if isunit(t) else None)
            L['u'] = Cell(t=t) if t else None
    L['rem'] = rem
    if H and not ok(L['q'], L['p'], L['t']) and L['t'] is not None:  # colonnes serrées : le calcul dit qui est la quantité
        for a in num:
            for b in num:
                if a is not b and ok(qty(a['t']), money(b['t'], True), L['t']) and L['t'] != money(b['t']):
                    L['q'], L['p'] = qty(a['t']), money(b['t'], True)
    if ok(L['q'], L['p'], L['t']):
        L['conf'] = 0.7 if L.pop('unsure', False) else SURE
        why = 'lu' if L['conf'] == SURE else 'quantité calculée'
    else:
        q = L['t'] / L['p'] / f if L['p'] and L['t'] else None
        un_ = L['u'] and re.match('kg|l|g', plain(L['u']['t']))
        near_ = q is not None and any(
            abs(round(q, n) * L['p'] * f - L['t']) <= 2 and round(q, n) > 0 for n in ((0, 1, 2, 3) if un_ else (0, 1))
        )
        if q is not None and (L['q'] is None or reread) and near_:
            L['q'] = round(q, 3)
            L['conf'] = 0.7
            why = 'quantité calculée'
        elif L['t'] is None and None not in (L['q'], L['p']):
            L['t'] = round(calc(L['q'], L['p']))
            L['conf'] = 0.5
            why = 'total calculé'
        elif L['p'] is None and L['q'] and L['t'] is not None:
            L['p'] = round(L['t'] / L['q'] / f)
            L['conf'] = 0.5
            why = 'prix calculé'
        else:
            L['conf'] = 0.3
            why = 'à vérifier'
    L['why'] = why
    return L


def identity(p, rows, R):
    top = [c for r in rows for c in r]
    big = [c for c in top if re.search('[A-Za-z]{3}', c['t'])]
    cl = next((c for c in big if re.match('client|factureа|doit|livrea|destinataire', key(c['t']))), None)
    bad = (
        lambda c: re.match(r'(facture|bondelivraison|client|date|page|n\d|tel|adresse|matricule|mf|duplicata|original)', key(c['t']))
        or cl is not None
        and c['f'] > cl['f'] - 0.5 * c['h']
        and (c['x1'] > cl['x0'] or c['f'] > cl['f'] + 6 * c['h'])
    )
    cand = [c for c in big if not bad(c)]
    if cand:
        m = max(c['h'] for c in cand)
        c = next(c for c in sorted(cand, key=lambda c: c['f']) if c['h'] > 0.75 * m)
        accents(p, [c])
        R['sup'] = c['t']
    for r in rows:
        for i, c in enumerate(r):
            k = plain(c['t'])
            nx = r[i + 1]['t'] if i + 1 < len(r) else ''
            m = re.search(r'(\d{6,8})\s?[/ ]?\s?([A-Z])\s?/?\s?([A-Z])\s?/?\s?([A-Z])\s?/?\s?(\d{3})', c['t'])
            if m and 'mf' not in R and not (cl is not None and c['f'] >= cl['f'] - 0.3 * c['h'] and c['x1'] > cl['x0']):
                R['mf'] = '/'.join(m.groups())
            if 'date' not in R:
                d = date(re.split('(?i)[ée]ch[ée]ance|livraison', c['t'])[0])
                if d:
                    R['date'] = d
            if 'num' not in R:
                ct = re.sub(r'\s*\d{1,2}[/.\-]\d{1,2}[/.\-]20\d\d.*$', '', c['t'])
                ct = re.sub(r'(?<=\d)\s*(du|le)$', '', ct)
                m = (
                    re.search(r'(?:facture\s*)?n\s?[°ºo*:.]\s*:?\s*(?:facture\s*:?\s*)?([A-Z0-9][A-Z0-9/\-_. ]*\d)\s*$', ct, re.I)
                    or re.search(r'^n\s?[^A-Z0-9]?\s*((?=.*\d)[A-Z]{0,4}[\-/ ]?\d[A-Z0-9/\-_ ]*\d)$', ct, re.I)
                    or re.search(r'facture\s*(?:n\S?)?\s*:?\s*([A-Z]{0,4}[\-/ ]?\d[\d/\-A-Z]*)$', ct, re.I)
                )
                if m and not date(m[1]) and not re.search('tel|fax|rc|compte', k):
                    R['num'] = m[1].strip()
                elif (
                    re.fullmatch(r'(facture\s*)?(n\s?[°ºo*.]?|numero)\s*(de\s?)?(facture)?\s*:?', k)
                    and re.search(r'\d', nx)
                    and not date(nx)
                ):
                    R['num'] = nx.strip(' :')


# --- ticket ------------------------------------------------------------
SKIP = 'total|espece|cash|carte|cb|cheque|tva|remise|annul|ticket|grandtotal|cumul|serveur|caisse|date|heure|mode|reglement|nombre|nb|fond|ecart|moyenne|offert|recette|rendu|net|ht|ttc|credit|tpe|clients?$|couverts?$|depense|page|avoir|bonus'


def price(menu, label):
    """Article de la carte qui porte ce nom, et son prix."""
    if not menu:
        return None
    m = max(menu, key=lambda n: sim(n, label))
    return (m, menu[m]) if menu[m] > 0 and sim(m, label) >= 0.8 else None


def ticket(ims, menu=None):
    parts = []
    R = {}
    for im in ims:
        p = page(im)
        L = []
        qx = []
        rows = []
        xs = [c['x1'] for r in p.rows for c in r[-1:] if len(r) > 1 and money(c['t']) is not None]
        xm = np.median(xs) if xs else None
        names = [r[0]['x0'] for r in p.rows if len(r) > 1 and money(r[-1]['t']) is not None and re.search('[A-Za-z]{2}', r[0]['t'])]
        left = np.median(names) if len(names) > 2 else None
        lo = lambda c: money(c['t'], xm is not None and abs(c['x1'] - xm) < 1.2 * p.hh)
        for r in p.rows:
            am = [(c, lo(c)) for c in r]
            am = [a for a in am if a[1] is not None]
            for c in list(r):  # « 12 x EXPRESS », « EXPRESS x12 », libellé et montant collés
                m = re.fullmatch(r'(.*[A-Za-z].*?)\s*(\d[\d ]*[.,]\d{3})\s*(?:DT)?', c['t'])
                if m and not am:
                    am = [(Cell(c, t=m[2]), money(m[2]))]
                    r[r.index(c)] = Cell(c, t=m[1])
            am.sort(key=lambda a: a[0]['x'])
            tx = [c for c in r if re.search('[A-Za-z]{2}', c['t']) and money(c['t']) is None]
            if am and not tx and left is not None:  # nom court manqué : on relit sa place
                t, sc = crop(p, left - 0.6 * p.hh, r[0]['x0'], np.mean([c['f'] for c in r]), p.hh)
                if sc > 0.5 and re.search('[A-Za-z]{2}', t):
                    c = am[0][0]
                    b = np.float32([[left, r[0]['y'] - p.hh / 2], [left + len(t) * p.hh * 0.6, r[0]['y'] - p.hh / 2]] * 2)[[0, 1, 3, 2]]
                    b[2:, 1] += p.hh
                    tx = [Cell(c, t=t, s=sc, b=b, x0=left, x1=b[1][0], x=b[:, 0].mean(), w=b[1][0] - left, h=p.hh)]
                    r.insert(0, tx[0])
            k = key(' '.join(c['t'] for c in tx))
            whole = ' '.join(c['t'] for c in r)
            if 'date' not in R and date(whole):
                R['date'] = date(whole)
            if not am:
                m = re.search(
                    r'(?<!\d)([01]?\d|2[0-3])\s?[:hH]\s?([0-5]\d)(?!\d)',
                    re.sub(r'\d{1,2}[/\-.]\d{1,2}[/\-.](20\d\d|\d\d)|20\d\d-\d\d-\d\d', '  ', whole),
                )
                if m and 'h' not in R:
                    R['h'] = f'{int(m[1]):02}:{m[2]}'
            m = re.search(
                r'(?:(?<![a-z])|(?<=ticket)|(?<=cloture)|(?<=rapport))z(?:\s?(?:de|caisse|cloture|n|no|num|numero|jour|[°ºo*:.]))*\s*[a-z°ºo*:.]{0,3}\s?(\d{2,8})(?![/\d])',
                plain(whole),
            )
            if m and 'z' not in R and not am:
                R['z'] = m[1]
            if not am or not tx:
                continue
            v = am[-1][1]
            if re.match(SKIP, k) or re.search('grandtotal|cumul', k):
                if re.search('grandtotal|cumul|soustotal|tva|remise|annul', k):
                    continue
                if re.match('total|recette|netapayer|nettotal', k):
                    R.setdefault('totals', []).append(
                        (v, 'ttc' in k or k == 'total' or 'jour' in k or 'general' in k, 'ht' in k and 'ttc' not in k)
                    )
                elif re.match('espece|cash', k):
                    R.setdefault('cash', v)
                elif re.match('carte|cb|tpe', k):
                    R.setdefault('card', v)
                continue
            tx = [
                c
                for c in r
                if re.search('[A-Za-z]', c['t'])
                and not re.fullmatch(r'[xX×]\s?[\dOIl]+|[\dOIl]+\s?[xX×]', c['t'])
                and money(c['t']) is None
                and c['x'] < am[-1][0]['x']
            ] or tx
            c = tx[0]
            q = None
            if len(tx) > 1 and tx[1]['x0'] - c['x1'] < 2.5 * p.hh:  # « EAU » et « 0,5 L » coupés en deux
                e = tx[1]
                c = Cell(
                    c, t=c['t'] + ' ' + e['t'], b=np.float32([c['b'][0], e['b'][1], e['b'][2], c['b'][3]]), w=e['x1'] - c['x0'], x1=e['x1']
                )
            for d in r:
                if d in tx or d is c or any(d is a[0] for a in am):
                    continue
                w = qty(d['t'])
                if w is not None and w == int(w):
                    q = int(w)
                    qx.append(d)
            m = re.match(r'^([0-9IlOo]{1,4})\s*[xX*×]\s*(?=[A-Za-z])|^(\d{1,4})\s+(?=[A-Za-z]{2})', c['t'])
            m2 = re.search(r'\s*[xX*]\s*(\d{1,4})$', c['t'])
            if q is None and m:
                q = int((m[1] or m[2]).translate(FIX))
                c['t'] = c['t'][m.end() :]
            elif q is None and m2:
                q = int(m2[1])
                c['t'] = c['t'][: m2.start()]
            pu = am[-2][1] if len(am) > 1 else None
            L.append(
                dict(
                    qc=next((d for d in qx if any(d is e for e in r)), None),
                    row=r,
                    c=c,
                    q=q,
                    a=v,
                    pu=pu,
                    f=float(np.mean([d['f'] for d in r])),
                    conf=0.95 if q is not None and min(d['s'] for d in r) > 0.75 else 0.5,
                )
            )
        if qx and L:
            a = min(c['x0'] for c in qx) - 0.8 * p.hh
            b = max(c['x1'] for c in qx) + 0.8 * p.hh
            for l in L:
                if l['q'] is None:
                    t, s = crop(p, a, b, l['f'], p.hh, l['row'])
                    w = qty(t)
                    if w is not None and w == int(w):
                        l['q'] = int(w)
                        l['conf'] = round(min(0.9, s), 2)
        for l in L:
            if l['pu'] and l['q'] is None and l['a'] % l['pu'] == 0:
                l['q'] = l['a'] // l['pu']
                l['conf'] = 0.8
        for l in L:
            n = price(menu, l['c']['t'])
            if n and l['q'] and l['q'] * n[1] == l['a']:
                l['conf'] = SURE
            elif l['q'] and l.get('qc') is not None:
                e = l['qc']
                t, s = crop(p, e['x0'] - 0.8 * p.hh, e['x1'] + 0.8 * p.hh, l['f'], p.hh, [d for d in l['row'] if d is not e])
                l['conf'] = REREAD if qty(t) == l['q'] and s > 0.6 else DOUBT
            l.pop('qc', None)
        accents(p, [l['c'] for l in L])
        for l in L:
            l['l'] = caps(clean(l.pop('c')['t']))
            l.pop('f')
            l.pop('row')
        parts.append(L)
    for l in (l for L in parts for l in L):
        n = price(menu, l['l'])
        if not n:
            continue
        if sim(n[0], l['l']) > 0.9:
            l['l'] = n[0]
        if l['q'] and l['q'] * n[1] == l['a']:
            l['conf'] = SURE
        elif l['q'] is None and l['a'] % n[1] == 0 and l['a']:
            l['q'] = l['a'] // n[1]
            l['conf'] = 0.8
        else:  # la carte contredit le ticket : prix changé, ou chiffre mal lu
            l['conf'] = min(l['conf'], DOUBT)
    R['lines'], R['gaps'] = join(parts)
    ts = R.pop('totals', [])
    pick = [v for v, a, b in ts if a and not b] or [v for v, a, b in ts if not b] or [v for v, _, _ in ts]
    R['total'] = pick[-1] if pick else None
    R['sum'] = sum(l['a'] for l in R['lines'])
    R['ok'] = R['sum'] == R['total']
    return R


def same(a, b):
    return a['a'] == b['a'] and sim(a['l'], b['l']) > 0.75 and (a['q'] == b['q'] or None in (a['q'], b['q']))


def join(P):
    out = list(P[0])
    gaps = []
    for n, L in enumerate(P[1:], 2):
        k = next((k for k in range(min(len(out), len(L)), 0, -1) if sum(same(a, b) for a, b in zip(out[-k:], L[:k])) >= max(1, k * 0.8)), 0)
        for a, b in zip(out[-k:] if k else [], L[:k]):
            if (a['q'] is None and b['q'] is not None) or b['conf'] > a['conf']:
                a.update(b)
        if not k and out and L:
            gaps.append((n - 1, n))
        out += L[k:]
    return out, gaps


# --- réponse -----------------------------------------------------------
def load(path):
    """Ouvre une photo dans le bon sens, réduite dès l'ouverture quand elle est très grande ; un PDF donne ses pages."""
    data = open(path, 'rb').read()
    if data[:5] == b'%PDF-':
        for n in range(1, 11):
            r = subprocess.run(
                ['pdftoppm', '-r', '170', '-f', str(n), '-l', str(n), '-png', '-scale-to', '2000', path], capture_output=True, timeout=60
            )
            im = cv2.imdecode(np.frombuffer(r.stdout, np.uint8), cv2.IMREAD_COLOR) if r.stdout else None
            if im is None:
                return
            yield im
        return
    from PIL import Image
    import io

    side = max(Image.open(io.BytesIO(data)).size)
    im = cv2.imdecode(
        np.frombuffer(data, np.uint8),
        cv2.IMREAD_REDUCED_COLOR_4 if side > 8000 else cv2.IMREAD_REDUCED_COLOR_2 if side > 4000 else cv2.IMREAD_COLOR,
    )
    if im is None:
        raise ValueError('image illisible')
    k = 2600 / max(im.shape[:2])
    yield cv2.resize(im, None, fx=k, fy=k, interpolation=cv2.INTER_AREA) if k < 1 else im


def field(v, conf):
    return None if v is None else dict(value=v, confidence=conf)


UNITS = {'piece': 'pièce', 'pieces': 'pièces', 'boite': 'boîte', 'boites': 'boîtes', 'unite': 'unité', 'unites': 'unités'}


def answer_invoice(r):
    c = SURE if r['ok'] else DOUBT
    lines = []
    for l in r['lines']:
        if r['sumok'] and l['why'] == 'quantité calculée':  # total ÷ prix tombe juste, et la somme des lignes aussi
            l['conf'] = 0.9
        if l['u']:
            l['u'] = UNITS.get(plain(l['u']).strip('. '), l['u'])
        p = l['p']
        if p is not None and l['rem']:
            p = round(p * (1 - l['rem'] / 100))  # remise : le vrai prix payé
        f = lambda v, d: dict(value=d if v is None else v, confidence=0.0 if v is None else l['conf'])
        lines.append(
            dict(
                designation=dict(value=l['d'], confidence=SURE),
                quantity=f(l['q'], 1),
                unit=field(l['u'], SURE),
                unitPrice=f(p, 0),
                total=f(l['t'], 0),
            )
        )
    return dict(
        supplierName=field(r.get('sup'), SURE),
        supplierTaxId=field(r.get('mf'), SURE),
        number=field(r.get('num'), SURE),
        issuedOn=field(r.get('date'), SURE),
        totalExclTax=field(r['ht'], c),
        totalTax=field(r['tva'], c),
        stampDuty=field(r['st'], c),
        totalInclTax=field(r['ttc'], c if 'fix' not in r else DOUBT),
        lines=lines,
    )


def answer_ticket(r):
    paid = None not in (r['total'], r.get('cash'), r.get('card')) and r['cash'] + r['card'] == r['total']
    t = SURE if paid or r['ok'] else 0.6
    return dict(
        businessDate=field(r.get('date'), SURE),
        printedAt=field(r.get('h'), SURE),
        ticketNumber=field(r.get('z'), SURE),
        totalCollected=field(r['total'], t),
        cashAmount=field(r.get('cash'), SURE if paid else 0.6),
        cardAmount=field(r.get('card'), SURE if paid else 0.6),
        gaps=r['gaps'],
        lines=[dict(label=l['l'], quantity=l['q'] or 1, amount=l['a'], confidence=l['conf'] if l['q'] else 0.0) for l in r['lines']],
    )


def main():
    try:
        open('/proc/self/oom_score_adj', 'w').write('1000')  # mémoire pleine : c'est la lecture qui s'arrête, pas le site
    except OSError:
        pass
    ask = json.load(sys.stdin)
    ims = (i for p in ask['pages'] for i in load(p))
    out = answer_invoice(invoice(ims)) if ask['type'] == 'invoice' else answer_ticket(ticket(ims, ask.get('menu') or None))
    json.dump(out, sys.stdout, ensure_ascii=False)


if __name__ == '__main__':
    main()
