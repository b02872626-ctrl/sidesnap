// Renders ad.html into sidesnap-ad.mp4: steps render(t) frame by frame (so
// timing is exact however slow the machine is) and pipes the frames to ffmpeg.
//   npm install && node render.mjs          (60 fps; FPS=30 for a quick draft;
//   FILE=kinetic.html OUT=sidesnap-kinetic.mp4 for the kinetic-type version)
import { chromium } from "playwright";
import { spawn } from "node:child_process";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const dir = path.dirname(fileURLToPath(import.meta.url));
const fps = +(process.env.FPS || 60);
const outFile = path.join(dir, process.env.OUT || "sidesnap-ad.mp4");

const browser = await chromium.launch();
const page = await browser.newPage({ viewport: { width: 1920, height: 1080 } });
const errors = [];
page.on("pageerror", e => errors.push(e.message));
await page.goto(pathToFileURL(path.join(dir, process.env.FILE || "ad.html")).href);
await page.waitForLoadState("networkidle");
await page.evaluate(() => document.fonts.ready);
const duration = await page.evaluate(() => window.DURATION);
const frames = Math.round(duration * fps);

const ff = spawn("ffmpeg", ["-loglevel", "error", "-y", "-f", "image2pipe", "-framerate", String(fps), "-i", "-",
  "-c:v", "libx264", "-preset", "slow", "-crf", "16", "-pix_fmt", "yuv420p", "-movflags", "+faststart", outFile],
  { stdio: ["pipe", "inherit", "inherit"] });
const ffDone = new Promise((ok, fail) => ff.on("close", c => c === 0 ? ok() : fail(new Error("ffmpeg exited " + c))));

for (let i = 0; i < frames; i++) {
  await page.evaluate(t => window.render(t), i / fps);
  const png = await page.screenshot({ type: "png" });
  if (!ff.stdin.write(png)) await new Promise(r => ff.stdin.once("drain", r));
  if (i % fps === 0) process.stdout.write(`\r${Math.round(i / fps)}s / ${duration}s`);
}
ff.stdin.end();
await ffDone;
await browser.close();
if (errors.length) { console.error("\nPage errors:", errors); process.exit(1); }
console.log(`\nWrote ${outFile} (${frames} frames at ${fps} fps)`);
