// Sidesnap site Worker.
//
// Runs only for the homepage, /appcast.xml, /downloads/*, /updates/*, /admin
// and /api/* (see run_worker_first in wrangler.jsonc). Every other path is
// served straight from the static files, and these are served exactly as
// before: counting happens after the response is sent and never blocks it.
//
// Counting is deliberately minimal: plain numbers per UTC day (see
// migrations/0002_counts.sql). Nothing about the person is stored: no IP
// address, no user agent, no cookies, no IDs. Request headers are only looked
// at in memory to skip bots and to sort a count (Homebrew or the app, the app
// version, the referring site's domain, the country Cloudflare reports).

const DMG_PATH = "/downloads/Sidesnap.dmg";
const BOT = /bot|crawl|spider|preview|curl|wget|headless|lighthouse|monitor/i;

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    const p = url.pathname;
    const later = (entries) => { if (entries.length) ctx.waitUntil(bump(env, entries).catch(() => {})); };

    if (p === "/") {                                                         // /index.html redirects here, so it isn't counted itself
      later(viewEntries(request, url));
      return env.ASSETS.fetch(request);
    }
    if (p === DMG_PATH) {
      if (isHumanBrowser(request) && isFirstByte(request)) later([["download", "site"]]);
      return env.ASSETS.fetch(request);
    }
    if (p.startsWith("/updates/") && p.endsWith(".dmg")) {
      const source = isFirstByte(request) ? updateSource(request) : null;
      if (source) later([["download", source]]);
      return env.ASSETS.fetch(request);
    }
    if (p === "/appcast.xml") {
      const version = appVersion(request);
      if (version) later([["check", version]]);
      return env.ASSETS.fetch(request);
    }

    if (p === "/admin" || p === "/admin/" || p.startsWith("/api/")) {
      if (!(await isAdmin(request, env))) return unauthorized();
      if (p === "/api/stats") return json(await readStats(env));
      if (p.startsWith("/admin")) return html(renderAdmin(await readStats(env)));
      return private_(new Response("Not found", { status: 404 }));
    }

    return env.ASSETS.fetch(request);
  },
};

// ---------- Sorting a request into a count (nothing here is stored) ----------

const ua = (request) => request.headers.get("User-Agent") || "";

function isHumanBrowser(request) {
  if (request.method !== "GET") return false;                              // skips HEAD
  const u = ua(request);
  return u.includes("Mozilla") && !BOT.test(u);
}

function isFirstByte(request) {
  if (request.method !== "GET") return false;
  const range = request.headers.get("Range");
  return !range || /^bytes=0-/.test(range.trim());                         // resumed downloads don't count twice
}

// /updates/Sidesnap-x.y.z.dmg: Homebrew installs, the app's own updater, or someone in a browser
function updateSource(request) {
  const u = ua(request);
  if (/Homebrew/i.test(u)) return "homebrew";
  if (/Sparkle/i.test(u)) return "update";
  if (u.includes("Mozilla") && !BOT.test(u)) return "other";
  return null;
}

// The app's update check sends "Sidesnap/1.0.5 Sparkle/2.10.1". Only the version is kept.
function appVersion(request) {
  if (request.method !== "GET") return null;
  const u = ua(request);
  if (/Homebrew/i.test(u) || !/Sparkle/i.test(u)) return null;             // Homebrew's own version checks
  const m = u.match(/\b(?:Sidesnap|Snapshelf)\/(\d+(?:\.\d+){0,3})/);
  return m ? m[1] : "unknown";
}

function viewEntries(request, url) {
  if (!isHumanBrowser(request)) return [];
  const purpose = request.headers.get("Sec-Purpose") || request.headers.get("Purpose") || "";
  if (/prefetch|prerender/i.test(purpose)) return [];                      // not a real visit yet
  return [["view", ""], ["ref", referrer(request, url)], ["country", country(request)]];
}

function referrer(request, url) {
  let host;
  try { host = new URL(request.headers.get("Referer") || "").hostname.toLowerCase(); } catch { return "direct"; }
  host = host.replace(/^www\./, "");
  if (!host || host === url.hostname) return "direct";
  return /^[a-z0-9.-]{1,80}$/.test(host) ? host : "other";
}

function country(request) {
  const c = String((request.cf && request.cf.country) || "").toUpperCase();
  return /^[A-Z]{2}$/.test(c) && c !== "XX" && c !== "T1" ? c : "unknown";
}

// ---------- Counting ----------

function utcDay(date = new Date()) {
  return date.toISOString().slice(0, 10);
}

async function bump(env, entries) {
  const stmt = env.DB.prepare(
    "INSERT INTO counts (day, kind, key, count) VALUES (?1, ?2, ?3, 1) ON CONFLICT(day, kind, key) DO UPDATE SET count = count + 1"
  );
  const day = utcDay();
  await env.DB.batch(entries.map(([kind, key]) => stmt.bind(day, kind, key)));
}

// ---------- Stats ----------

const INSTALL_SOURCES = ["site", "homebrew", "other"];                     // new installs; "update" is existing users

async function readStats(env) {
  const now = new Date();
  const days = [];
  for (let i = 29; i >= 0; i--) days.push(utcDay(new Date(now.getTime() - i * 86400000)));
  const [rows, totals] = await Promise.all([
    env.DB.prepare("SELECT day, kind, key, count FROM counts WHERE day >= ?1").bind(days[0]).all(),
    env.DB.prepare("SELECT kind, key, SUM(count) AS n FROM counts WHERE kind IN ('download', 'view') GROUP BY kind, key").all(),
  ]);

  const blank = (day) => ({ day, views: 0, site: 0, homebrew: 0, other: 0, update: 0, installs: 0, checks: 0 });
  const byDay = Object.fromEntries(days.map((d) => [d, blank(d)]));
  const refs = {}, countries = {}, versions7 = {};
  const last7 = new Set(days.slice(23));
  for (const r of rows.results || []) {
    const d = byDay[r.day];
    if (!d) continue;
    if (r.kind === "view") d.views += r.count;
    else if (r.kind === "download") { if (r.key in d) d[r.key] += r.count; if (INSTALL_SOURCES.includes(r.key)) d.installs += r.count; }
    else if (r.kind === "check") { d.checks += r.count; if (last7.has(r.day)) versions7[r.key] = (versions7[r.key] || 0) + r.count; }
    else if (r.kind === "ref") refs[r.key] = (refs[r.key] || 0) + r.count;
    else if (r.kind === "country") countries[r.key] = (countries[r.key] || 0) + r.count;
  }
  const series = days.map((d) => byDay[d]);

  const all = { views: 0, installs: 0, site: 0, homebrew: 0, other: 0, update: 0 };
  for (const t of totals.results || []) {
    if (t.kind === "view") all.views += t.n;
    else if (t.key in all) { all[t.key] += t.n; if (INSTALL_SOURCES.includes(t.key)) all.installs += t.n; }
  }

  const sum = (list, f) => list.reduce((a, d) => a + d[f], 0);
  const period = (list) => ({ views: sum(list, "views"), installs: sum(list, "installs"), site: sum(list, "site"), checks: sum(list, "checks") });
  const top = (o, n = 10) => Object.entries(o).sort((a, b) => b[1] - a[1]).slice(0, n).map(([key, count]) => ({ key, count }));
  return {
    today: period(series.slice(29)),
    yesterday: period(series.slice(28, 29)),
    last7: period(series.slice(23)),
    last30: period(series),
    allTime: all,
    series,
    versions7: top(versions7, 8),
    referrers30: top(refs),
    countries30: top(countries),
    viewsSince: (await env.DB.prepare("SELECT MIN(day) AS d FROM counts WHERE kind = 'view'").first())?.d || null,
    generatedAt: now.toISOString(),
  };
}

// ---------- Admin auth (HTTP Basic, password from the ADMIN_PASSWORD secret) ----------

async function isAdmin(request, env) {
  const secret = env.ADMIN_PASSWORD;
  if (!secret) return false; // no password set yet: nobody gets in
  const header = request.headers.get("Authorization") || "";
  if (!header.startsWith("Basic ")) return false;
  let decoded;
  try {
    decoded = atob(header.slice(6));
  } catch {
    return false;
  }
  const password = decoded.slice(decoded.indexOf(":") + 1); // any user name
  return equalConstantTime(password, secret);
}

async function equalConstantTime(a, b) {
  // Hash both so they're the same length, then compare in constant time.
  const enc = new TextEncoder();
  const [ha, hb] = await Promise.all([
    crypto.subtle.digest("SHA-256", enc.encode(a)),
    crypto.subtle.digest("SHA-256", enc.encode(b)),
  ]);
  return crypto.subtle.timingSafeEqual(ha, hb);
}

// ---------- Responses ----------

function private_(response) {
  response.headers.set("Cache-Control", "no-store");
  response.headers.set("X-Robots-Tag", "noindex, nofollow");
  response.headers.set("Referrer-Policy", "no-referrer");
  return response;
}

function unauthorized() {
  return private_(new Response("Password required", {
    status: 401,
    headers: { "WWW-Authenticate": 'Basic realm="Sidesnap admin", charset="UTF-8"', "Content-Type": "text/plain; charset=utf-8" },
  }));
}

function json(data) {
  return private_(new Response(JSON.stringify(data, null, 2), {
    headers: { "Content-Type": "application/json; charset=utf-8" },
  }));
}

function html(body) {
  return private_(new Response(body, {
    headers: { "Content-Type": "text/html; charset=utf-8" },
  }));
}

// ---------- Admin page ----------

const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
const num = (n) => Number(n || 0).toLocaleString("en-US");
const pct = (a, b) => (b ? ((a / b) * 100).toFixed(a / b < 0.1 ? 1 : 0) + "%" : "–");
const fmtDay = (day) => new Date(day + "T00:00:00Z").toLocaleDateString("en-GB", { weekday: "short", day: "numeric", month: "short", timeZone: "UTC" });
let regionNames = null;
try { regionNames = new Intl.DisplayNames(["en"], { type: "region" }); } catch {}
const countryName = (cc) => { if (cc === "unknown") return "Unknown"; try { return regionNames ? regionNames.of(cc) : cc; } catch { return cc; } };
const flag = (cc) => (/^[A-Z]{2}$/.test(cc) ? String.fromCodePoint(...[...cc].map((c) => 0x1f1a5 + c.charCodeAt(0))) : "🌐");

// Bars for the last 30 days; `layers` are [field, css class] stacked bottom-up.
function bars(series, layers, label) {
  const W = 600, H = 120, gap = 4, bw = (W - gap * 29) / 30;
  const total = (d) => layers.reduce((a, [f]) => a + d[f], 0);
  const max = Math.max(1, ...series.map(total));
  const out = series.map((d, i) => {
    const x = (i * (bw + gap)).toFixed(1);
    if (!total(d)) return `<rect x="${x}" y="${H - 2}" width="${bw.toFixed(1)}" height="2" rx="1" class="empty"><title>${esc(fmtDay(d.day))}: 0</title></rect>`;
    let y = H;
    const tip = `${fmtDay(d.day)}: ` + layers.map(([f, , name]) => `${name || f} ${d[f]}`).join(", ");
    return layers.map(([f, cls]) => {
      if (!d[f]) return "";
      const h = Math.max(3, (d[f] / max) * (H - 14));
      y -= h;
      return `<rect x="${x}" y="${y.toFixed(1)}" width="${bw.toFixed(1)}" height="${h.toFixed(1)}" rx="2.5" class="${cls}"><title>${esc(tip)}</title></rect>`;
    }).join("");
  }).join("");
  return `<svg viewBox="0 0 ${W} ${H}" role="img" aria-label="${esc(label)}">${out}</svg>
    <div class="axis"><span>${fmtDay(series[0].day)}</span><span>Today</span></div>`;
}

// A line graph for one field over the last 30 days, with a 7-day average.
// Today is still counting, so its point is hollow and the last segment dashed.
function lineChart(series, field, label) {
  const W = 940, H = 230, L = 40, R = 16, T = 14, B = 28, iw = W - L - R, ih = H - T - B;
  const vals = series.map((d) => d[field]);
  const step = (m) => { const p = Math.pow(10, Math.floor(Math.log10(m))); return [1, 2, 5, 10].map((k) => k * p).find((s) => m / s <= 4); };
  const top = Math.max(4, ...vals), st = step(top), max = Math.ceil(top / st) * st;
  const x = (i) => L + (i / (series.length - 1)) * iw, y = (v) => T + ih - (v / max) * ih;
  const pts = vals.map((v, i) => [x(i), y(v)]);
  const path = (list) => list.map(([a, b], i) => `${i ? "L" : "M"}${a.toFixed(1)},${b.toFixed(1)}`).join("");
  const done = pts.slice(0, -1), last = pts[pts.length - 1];
  const avg = vals.map((_, i) => i < 6 ? null : vals.slice(i - 6, i + 1).reduce((a, b) => a + b, 0) / 7);
  const avgPts = avg.map((v, i) => (v == null ? null : [x(i), y(v)])).filter(Boolean).slice(0, -1);
  let grid = "";
  for (let v = 0; v <= max; v += st) grid += `<line x1="${L}" x2="${W - R}" y1="${y(v).toFixed(1)}" y2="${y(v).toFixed(1)}" class="gl"/><text x="${L - 8}" y="${(y(v) + 4).toFixed(1)}" text-anchor="end">${num(v)}</text>`;
  const xl = [0, 7, 14, 21, 29].map((i) => `<text x="${x(i).toFixed(1)}" y="${H - 6}" text-anchor="${i === 0 ? "start" : i === 29 ? "end" : "middle"}">${i === 29 ? "Today" : esc(fmtDay(series[i].day))}</text>`).join("");
  const dots = pts.map(([a, b], i) => `<circle cx="${a.toFixed(1)}" cy="${b.toFixed(1)}" r="${i === 29 ? 4.5 : 3}" class="${i === 29 ? "dot now" : "dot"}"><title>${esc(fmtDay(series[i].day))}: ${num(vals[i])}${i === 29 ? " so far" : ""}</title></circle>`).join("");
  const area = `${path(done)}L${done[done.length - 1][0].toFixed(1)},${(T + ih).toFixed(1)}L${L},${(T + ih).toFixed(1)}Z`;
  return `<svg class="lc" viewBox="0 0 ${W} ${H}" role="img" aria-label="${esc(label)}">
    <defs><linearGradient id="lcfill" x1="0" y1="0" x2="0" y2="1"><stop offset="0" class="s1"/><stop offset="1" class="s2"/></linearGradient></defs>
    ${grid}${xl}<path d="${area}" fill="url(#lcfill)"/>
    ${avgPts.length > 1 ? `<path d="${path(avgPts)}" class="avg"/>` : ""}
    <path d="${path(done)}" class="ln"/><path d="${path([done[done.length - 1], last])}" class="ln part"/>${dots}</svg>`;
}

function list(items, name, empty) {
  if (!items.length) return `<p class="empty-note">${empty}</p>`;
  const max = Math.max(...items.map((i) => i.count)), total = items.reduce((a, i) => a + i.count, 0);
  return `<ul class="list">${items.map((i) => `<li><span class="fill" style="width:${((i.count / max) * 100).toFixed(1)}%"></span>
    <span class="k">${name(i.key)}</span><span class="v">${num(i.count)} <small>${pct(i.count, total)}</small></span></li>`).join("")}</ul>`;
}

function renderAdmin(s) {
  const avg7 = Math.round(s.last7.checks / 7);
  const legend = (items) => `<div class="legend">${items.map(([cls, name]) => `<span><i class="${cls}"></i>${name}</span>`).join("")}</div>`;
  const rows = s.series.slice().reverse().map((d) => {
    const z = !(d.views || d.installs || d.update || d.checks);
    return `<tr${z ? ' class="zero"' : ""}><td>${fmtDay(d.day)}</td><td>${num(d.views)}</td><td>${num(d.site)}</td><td>${num(d.homebrew + d.other)}</td><td>${num(d.update)}</td><td>${num(d.checks)}</td></tr>`;
  }).join("");

  return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex, nofollow">
<meta name="color-scheme" content="light dark">
<title>Sidesnap stats</title>
<link rel="icon" href="/favicon.png" type="image/png">
<style>
  :root { --bg:#f5f5f7; --card:#fff; --text:#1d1d1f; --text2:#5e5e63; --text3:#8a8a90; --line:rgba(0,0,0,.08);
    --blue:#2f6fe4; --violet:#8b5cf6; --orange:#f59e0b; --green:#22a559; --gray:#b9bcc4; --empty:rgba(0,0,0,.07); --fill:rgba(47,111,228,.1); }
  @media (prefers-color-scheme: dark) { :root { --bg:#111113; --card:#1c1c1f; --text:#f5f5f7; --text2:#a8a8ae; --text3:#76767c; --line:rgba(255,255,255,.09);
    --blue:#4b8cff; --violet:#a78bfa; --orange:#fbbf24; --green:#34c26e; --gray:#5d6068; --empty:rgba(255,255,255,.08); --fill:rgba(75,140,255,.16); } }
  * { box-sizing:border-box; }
  body { margin:0; background:var(--bg); color:var(--text); font:100%/1.5 -apple-system, BlinkMacSystemFont, system-ui, sans-serif; -webkit-font-smoothing:antialiased; }
  main { max-width:980px; margin:0 auto; padding:36px 20px 64px; }
  header { display:flex; align-items:center; gap:12px; }
  header img { width:34px; height:34px; }
  h1 { margin:0; font-size:28px; letter-spacing:-.03em; }
  .sub { margin:4px 0 0; color:var(--text2); font-size:13.5px; }
  .cards { display:grid; grid-template-columns:repeat(4,1fr); gap:12px; margin-top:26px; }
  .card, .panel { background:var(--card); border:1px solid var(--line); border-radius:18px; padding:18px; }
  .card p { margin:0; font-size:13px; color:var(--text2); font-weight:600; }
  .card strong { display:block; margin-top:6px; font-size:36px; line-height:1.05; letter-spacing:-.04em; font-variant-numeric:tabular-nums; }
  .card strong small { font-size:14px; letter-spacing:0; color:var(--text3); font-weight:500; margin-left:4px; }
  .card .more { margin-top:10px; font-size:12.5px; color:var(--text3); line-height:1.6; font-variant-numeric:tabular-nums; }
  .card .more b { color:var(--text2); font-weight:600; }
  .grid2 { display:grid; grid-template-columns:1fr 1fr; gap:12px; margin-top:12px; }
  .grid3 { display:grid; grid-template-columns:repeat(3,1fr); gap:12px; margin-top:12px; }
  .panel h2 { margin:0; font-size:15px; letter-spacing:-.01em; }
  .panel .hint { margin:2px 0 12px; font-size:12.5px; color:var(--text3); }
  svg { display:block; width:100%; height:auto; margin-top:6px; }
  .blue { fill:var(--blue); } .violet { fill:var(--violet); } .orange { fill:var(--orange); } .green { fill:var(--green); } .gray { fill:var(--gray); } .empty { fill:var(--empty); }
  .legend { display:flex; flex-wrap:wrap; gap:4px 14px; font-size:12px; color:var(--text2); }
  .legend i { display:inline-block; width:9px; height:9px; border-radius:3px; margin-right:6px; vertical-align:0; }
  .legend i.blue { background:var(--blue); } .legend i.orange { background:var(--orange); } .legend i.gray { background:var(--gray); }
  .axis { display:flex; justify-content:space-between; margin-top:6px; font-size:11.5px; color:var(--text3); }
  .lc { margin-top:10px; }
  .lc text { font-size:11.5px; fill:var(--text3); font-variant-numeric:tabular-nums; }
  .lc .gl { stroke:var(--line); stroke-width:1; }
  .lc .ln { fill:none; stroke:var(--green); stroke-width:2.5; stroke-linejoin:round; stroke-linecap:round; }
  .lc .ln.part { stroke-dasharray:4 5; }
  .lc .avg { fill:none; stroke:var(--text3); stroke-width:1.5; stroke-dasharray:2 5; stroke-linecap:round; }
  .lc .dot { fill:var(--green); stroke:var(--card); stroke-width:2; } .lc .dot.now { fill:var(--card); stroke:var(--green); stroke-width:2.5; }
  .lc .s1 { stop-color:var(--green); stop-opacity:.22; } .lc .s2 { stop-color:var(--green); stop-opacity:0; }
  .head-row { display:flex; justify-content:space-between; align-items:flex-start; gap:16px; flex-wrap:wrap; }
  .big-now { text-align:right; } .big-now strong { display:block; font-size:30px; letter-spacing:-.04em; line-height:1.1; font-variant-numeric:tabular-nums; } .big-now span { font-size:12px; color:var(--text3); }
  .legend i.line { width:14px; height:2.5px; border-radius:2px; background:var(--green); vertical-align:3px; } .legend i.avgk { width:14px; height:0; border-top:2px dotted var(--text3); background:none; vertical-align:3px; }
  .list { list-style:none; margin:0; padding:0; display:grid; gap:5px; }
  .list li { position:relative; display:flex; justify-content:space-between; gap:10px; padding:6px 10px; border-radius:8px; font-size:13.5px; overflow:hidden; }
  .list .fill { position:absolute; inset:0 auto 0 0; background:var(--fill); border-radius:8px; }
  .list .k, .list .v { position:relative; white-space:nowrap; overflow:hidden; text-overflow:ellipsis; }
  .list .v { font-weight:600; font-variant-numeric:tabular-nums; flex:none; }
  .list small { color:var(--text3); font-weight:500; margin-left:4px; }
  .empty-note { margin:0; font-size:13px; color:var(--text3); }
  table { width:100%; border-collapse:collapse; font-size:13.5px; font-variant-numeric:tabular-nums; }
  th { text-align:right; font-size:12px; font-weight:600; color:var(--text3); padding:0 6px 8px; }
  th:first-child, td:first-child { text-align:left; }
  td { padding:7px 6px; border-top:1px solid var(--line); text-align:right; }
  tr.zero td { color:var(--text3); }
  .note { margin-top:18px; font-size:12.5px; color:var(--text3); line-height:1.6; }
  @media (max-width:820px) { .cards { grid-template-columns:repeat(2,1fr); } .grid2, .grid3 { grid-template-columns:1fr; } }
  @media (max-width:460px) { .cards { grid-template-columns:1fr; } .table-wrap { overflow-x:auto; } }
</style>
</head>
<body>
<main>
  <header><img src="/icon.png" alt=""><div><h1>Sidesnap stats</h1>
    <p class="sub">Plain counts per UTC day · updated ${new Date(s.generatedAt).toLocaleString("en-GB", { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit", timeZone: "UTC" })} UTC · refresh for the latest</p></div></header>

  <div class="cards">
    <div class="card"><p>Visits · 7 days</p><strong>${num(s.last7.views)}</strong>
      <div class="more">Today <b>${num(s.today.views)}</b> · 30 days <b>${num(s.last30.views)}</b><br>All time <b>${num(s.allTime.views)}</b></div></div>
    <div class="card"><p>New installs · 7 days</p><strong>${num(s.last7.installs)}</strong>
      <div class="more">Today <b>${num(s.today.installs)}</b> · 30 days <b>${num(s.last30.installs)}</b><br>All time <b>${num(s.allTime.installs)}</b></div></div>
    <div class="card"><p>Visit → download · 7 days</p><strong>${pct(s.last7.site, s.last7.views)}</strong>
      <div class="more">${num(s.last7.site)} site downloads from ${num(s.last7.views)} visits<br>30 days <b>${pct(s.last30.site, s.last30.views)}</b></div></div>
    <div class="card"><p>Active Macs · yesterday</p><strong>${num(s.yesterday.checks)}</strong>
      <div class="more">Today so far <b>${num(s.today.checks)}</b><br>7-day average <b>${num(avg7)}</b> a day</div></div>
  </div>

  <section class="panel" style="margin-top:12px">
    <div class="head-row"><div><h2>Active users</h2><p class="hint">Macs running Sidesnap, from the app's daily update check, last 30 days</p>
      ${legend([["line", "Active Macs"], ["avgk", "7-day average"]])}</div>
      <div class="big-now"><strong>${num(s.yesterday.checks)}</strong><span>yesterday · ${num(avg7)} a day on average</span></div></div>
    ${lineChart(s.series, "checks", "Active Macs per day, last 30 days")}</section>

  <div class="grid2">
    <section class="panel"><h2>Visits</h2><p class="hint">Homepage views per day, last 30 days</p>
      ${bars(s.series, [["views", "violet", "visits"]], "Visits per day, last 30 days")}</section>
    <section class="panel"><h2>New installs</h2>${legend([["blue", "Site"], ["orange", "Homebrew"], ["gray", "Direct link"]])}
      ${bars(s.series, [["site", "blue", "site"], ["homebrew", "orange", "Homebrew"], ["other", "gray", "direct link"]], "New installs per day by source, last 30 days")}</section>
  </div>

  <div class="grid2">
    <section class="panel"><h2>Updates installed</h2><p class="hint">Existing users moving to a new version, per day</p>
      ${bars(s.series, [["update", "blue", "updates"]], "In-app updates per day, last 30 days")}</section>
    <section class="panel"><h2>App versions</h2><p class="hint">Share of update checks, last 7 days</p>
      ${list(s.versions7, (v) => esc(v === "unknown" ? "Unknown" : "Sidesnap " + v), "No update checks yet.")}</section>
  </div>

  <div class="grid2">
    <section class="panel"><h2>Where visitors come from</h2><p class="hint">Referring site, last 30 days</p>
      ${list(s.referrers30, (r) => esc(r === "direct" ? "Direct or unknown" : r), "No visits counted yet.")}</section>
    <section class="panel"><h2>Countries</h2><p class="hint">Visits, last 30 days</p>
      ${list(s.countries30, (c) => flag(c) + " " + esc(countryName(c)), "No visits counted yet.")}</section>
  </div>

  <section class="panel" style="margin-top:12px"><h2>By day</h2><p class="hint">Last 30 days, newest first</p>
    <div class="table-wrap"><table>
      <tr><th>Day</th><th>Visits</th><th>Site</th><th>Homebrew</th><th>Updates</th><th>Active Macs</th></tr>
      ${rows}
    </table></div></section>

  <p class="note">Only plain numbers per day are stored: no IP addresses, browser details, cookies or IDs. Bots, prefetches, HEAD requests and resumed downloads aren't counted.
  “Active Macs” counts update checks, so a Mac that checks twice in a day counts twice; people who turned update checks off aren't counted.
  “Homebrew” also includes Homebrew's own automated tests. ${s.viewsSince ? `Visits, sources, referrers and countries are counted from ${fmtDay(s.viewsSince)}.` : "Visits, sources, referrers and countries start counting from the first visit after this update."}</p>
</main>
</body>
</html>`;
}
