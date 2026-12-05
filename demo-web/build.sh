#!/usr/bin/env bash
# Construit la démo en ligne : la vraie application Flutter + un serveur simulé dans le navigateur.
# Prérequis : backend démarré sur 127.0.0.1:8000 avec le café de démonstration (bin/console app:demo:seed).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out="$here/build"
cd "$here/../mobile"
flutter build web --release --base-href / --no-web-resources-cdn --dart-define=DEMO=true --pwa-strategy=none
rm -rf "$out" && mkdir -p "$out"
cp -r build/web/. "$out/"
node "$here/record.mjs" "$out/snapshot.js"
cp "$here/demo-api.js" "$out/"
# Chemins relatifs (la démo est servie sous une adresse inconnue) et serveur simulé chargé avant l'application
sed -i 's|<base href="/">|<base href="./">|' "$out/index.html"
sed -i 's|<script src="flutter_bootstrap.js" async></script>|<script src="snapshot.js"></script>\n  <script src="demo-api.js"></script>\n  <script src="flutter_bootstrap.js" async></script>|' "$out/index.html"
grep -q 'demo-api.js' "$out/index.html" || { echo "index.html : insertion du serveur simulé impossible" >&2; exit 1; }
echo "Démo prête dans $out"
# Fichiers inutiles pour une démo compilée en JavaScript : symboles de débogage, moteurs WebAssembly (skwasm)
find "$out/canvaskit" \( -name '*.symbols' -o -name 'skwasm*' -o -name 'wimp*' \) -delete
# Fichiers que l'hébergeur de la démo ne sert pas (.bin, .frag, NOTICES) : embarqués dans un script et servis par demo-api.js
node -e '
const fs = require("fs"), path = require("path"), out = process.argv[1], files = {};
const walk = (d) => fs.readdirSync(d, { withFileTypes: true }).forEach((e) => {
  const f = path.join(d, e.name);
  if (e.isDirectory()) return walk(f);
  if (/\.(bin|frag)$|NOTICES$/.test(e.name)) { files[path.relative(out, f)] = fs.readFileSync(f).toString("base64"); fs.unlinkSync(f); }
});
walk(out);
fs.writeFileSync(path.join(out, "embedded-assets.js"), "window.MHASBI_ASSETS = " + JSON.stringify(files) + ";\n");
console.log("Embarqués :", Object.keys(files).join(", "));
' "$out"
sed -i 's|<script src="demo-api.js"></script>|<script src="embedded-assets.js"></script>\n  <script src="demo-api.js"></script>|' "$out/index.html"
rm -f "$out/.last_build_id" "$out/flutter.js.map" "$out/flutter_service_worker.js"
