// Screenshots of chosen moments, for checking: node frames.mjs 2 5.2 8 ...
import { chromium } from "playwright";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
const dir = path.dirname(fileURLToPath(import.meta.url));
const out = process.env.OUT || dir;
const b = await chromium.launch();
const page = await b.newPage({ viewport: { width: 1920, height: 1080 } });
const errs = []; page.on("pageerror", e => errs.push(e.message));
await page.goto(pathToFileURL(path.join(dir, process.env.FILE || "ad.html")).href);
await page.waitForLoadState("networkidle");
for (const t of process.argv.slice(2)) {
  await page.evaluate(t => render(t), +t);
  await page.screenshot({ path: path.join(out, `frame-${t}.png`) });
}
console.log(errs.length ? "errors: " + errs.join(" | ") : "no errors");
await b.close();
