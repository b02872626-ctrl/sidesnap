#!/bin/bash
# Renders tools/dmg/background.html into background.tiff (1x + 2x for Retina).
# Needs Playwright (marketing/ad has it). Only rerun when the design changes.
set -euo pipefail
cd "$(dirname "$0")"
TMP=$(mktemp -d)
cat > ../../marketing/ad/_dmgbg.mjs <<JS
import { chromium } from "playwright";
const b = await chromium.launch();
for (const s of [1, 2]) {
  const p = await b.newPage({ viewport: { width: 660, height: 400 }, deviceScaleFactor: s });
  await p.goto("file://$PWD/background.html");
  await p.screenshot({ path: "$TMP/bg" + (s === 2 ? "@2x" : "") + ".png" });
}
await b.close();
JS
(cd ../../marketing/ad && node _dmgbg.mjs; rm _dmgbg.mjs)
tiffutil -cathidpicheck "$TMP/bg.png" "$TMP/bg@2x.png" -out background.tiff
echo "Wrote tools/dmg/background.tiff"
