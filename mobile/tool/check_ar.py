"""Liste les textes tr('...') de l'application sans traduction dans lib/core/ar.dart,
et les traductions qui ne servent plus. Usage : python3 tool/check_ar.py (depuis mobile/)."""
import glob
import re
import sys

LIT = r"'((?:[^'\\]|\\.)*)'"


def value(body):
    return re.sub(r"\\(.)", lambda m: {'n': '\n', 't': '\t'}.get(m.group(1), m.group(1)), body)


table = {value(m.group(1)) for m in re.finditer(r"^  " + LIT + ": ", open('lib/core/ar.dart').read(), re.M)}
used = set()
for f in glob.glob('lib/**/*.dart', recursive=True):
    used |= {value(m.group(1)) for m in re.finditer(r"\btr\(\s*" + LIT, open(f).read())}
# Les mots de l'activité viennent du serveur : ils servent aussi, sans tr('...')
lexicon = {value(m.group(1)) for m in re.finditer(LIT, open('../backend/src/Service/Trade/Lexicon.php').read())}
table -= lexicon - used
missing, unused = sorted(used - table), sorted(table - used)
for k in missing:
    print('sans traduction :', repr(k))
for k in unused:
    print('inutilisée :', repr(k))
print(f'{len(used)} textes, {len(missing)} sans traduction, {len(unused)} inutilisées')
sys.exit(1 if missing else 0)
