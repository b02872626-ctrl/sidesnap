// Sidesnap page: the try-it desktop, the tool keys and the copy buttons. No libraries, no tracking.
(() => {
  const $ = (id) => document.getElementById(id);
  const reduce = matchMedia("(prefers-reduced-motion: reduce)").matches;
  const wait = (ms) => new Promise((r) => setTimeout(r, reduce ? 0 : ms));

  // --- Try it: the stage is drawn at 1000 × 560 and scaled to fit ---------------
  const box = $("stageBox"), stage = $("stage"), shelf = $("shelf"), chatWin = $("chatWin");
  const sel = $("sel"), selSize = $("selSize"), hint = $("shootHint");
  const HINT = hint.innerHTML;
  let s = 1, state = "idle", shot = null, slot = null, k = 1, w = 0, h = 0;

  const fit = () => { s = box.clientWidth / 1000; box.style.setProperty("--s", s); };
  new ResizeObserver(fit).observe(box);
  fit();

  const rectIn = (el) => {
    const a = el.getBoundingClientRect(), b = stage.getBoundingClientRect();
    return { x: (a.left - b.left) / s, y: (a.top - b.top) / s, w: a.width / s, h: a.height / s };
  };
  const toStage = (e) => {
    const b = stage.getBoundingClientRect();
    return { x: (e.clientX - b.left) / s, y: (e.clientY - b.top) / s };
  };
  const place = (x, y, sc) => { shot.style.transform = `translate(${x}px, ${y}px) scale(${sc})`; };
  const chartCopy = () => { const c = $("chartArea").cloneNode(true); c.removeAttribute("id"); return c; };

  async function shoot() {
    if (state !== "idle") return;
    state = "busy";
    document.querySelectorAll("#shoot .key").forEach((k) => k.classList.add("down"));
    setTimeout(() => document.querySelectorAll("#shoot .key").forEach((k) => k.classList.remove("down")), 160);
    hint.textContent = "Selecting the chart…";

    const r = rectIn($("chartArea"));
    w = r.w; h = r.h;
    sel.classList.add("on");
    const t0 = performance.now(), dur = reduce ? 1 : 650;
    await new Promise((done) => {
      const step = (now) => {
        const p = Math.min(1, (now - t0) / dur), e = 1 - Math.pow(1 - p, 3);
        Object.assign(sel.style, { left: r.x + "px", top: r.y + "px", width: w * e + "px", height: h * e + "px" });
        selSize.textContent = `${Math.round(w * e * 2)} × ${Math.round(h * e * 2)}`;
        p < 1 ? requestAnimationFrame(step) : done();
      };
      requestAnimationFrame(step);
    });
    await wait(180);
    sel.classList.remove("on");
    const flash = $("flash");
    flash.classList.remove("go"); void flash.offsetWidth; flash.classList.add("go");

    // The shot flies to the top of the shelf.
    shot = document.createElement("div");
    shot.className = "shot";
    Object.assign(shot.style, { width: w + "px", height: h + "px" });
    shot.appendChild(chartCopy());
    shot.tabIndex = 0;
    shot.setAttribute("role", "button");
    shot.setAttribute("aria-label", "Your screenshot of the chart, on the shelf. Press Enter to send it to Maya.");
    stage.appendChild(shot);
    place(r.x, r.y, 1);
    void shot.offsetWidth;

    k = 126 / w;
    const slotH = h * k;
    slot = { x: 1000 - 150 + 12, y: 64 + 12 };
    shelf.style.setProperty("--push", slotH + 10 + "px");
    shelf.classList.add("open");
    await wait(120);
    place(slot.x, slot.y, k);
    shot.style.borderRadius = 8 / k + "px";
    await wait(640);

    shot.classList.add("docked");
    const chip = $("copied");
    chip.style.top = slot.y + slotH / 2 - 14 + "px";
    chip.classList.add("on");
    setTimeout(() => chip.classList.remove("on"), 1600);
    await wait(500);
    $("noteDrag").classList.add("on");
    hint.textContent = "It's copied and on the shelf. Drag it into Maya's chat, or press Enter on it.";
    state = "docked";
  }

  // Drag the shot from the shelf
  let drag = null;
  stage.addEventListener("pointerdown", (e) => {
    if (state !== "docked" || !shot || !shot.contains(e.target)) return;
    e.preventDefault();
    try { shot.setPointerCapture(e.pointerId); } catch {}
    const p = toStage(e), lift = Math.min(1, k * 1.5);
    // keep the grabbed point under the pointer while the shot grows a little
    drag = { lift, ox: (p.x - slot.x) / k * lift, oy: (p.y - slot.y) / k * lift, moved: false, sx: p.x, sy: p.y };
    shot.classList.remove("back");
    shot.classList.add("lifted");
    place(p.x - drag.ox, p.y - drag.oy, lift);
    $("noteDrag").classList.remove("on");
  });
  stage.addEventListener("pointermove", (e) => {
    if (!drag) return;
    const p = toStage(e);
    if (Math.hypot(p.x - drag.sx, p.y - drag.sy) > 4) drag.moved = true;
    place(p.x - drag.ox, p.y - drag.oy, drag.lift);
    const c = rectIn(chatWin);
    chatWin.classList.toggle("over", p.x > c.x && p.x < c.x + c.w && p.y > c.y && p.y < c.y + c.h);
  });
  const drop = () => {
    if (!drag) return;
    const into = chatWin.classList.contains("over");
    drag = null;
    chatWin.classList.remove("over");
    shot.classList.remove("lifted");
    shot.classList.add("back");
    place(slot.x, slot.y, k);
    if (into) send();
    else if (state === "docked") $("noteDrag").classList.add("on");
  };
  stage.addEventListener("pointerup", drop);
  stage.addEventListener("pointercancel", drop);
  stage.addEventListener("keydown", (e) => {
    if (state === "docked" && e.target === shot && (e.key === "Enter" || e.key === " ")) { e.preventDefault(); send(); }
  });

  async function send() {
    if (state !== "docked") return;
    state = "busy";
    $("noteDrag").classList.remove("on");
    const msgs = $("msgs");
    const pic = document.createElement("div");
    pic.className = "msg me pic";
    const inner = document.createElement("div");
    inner.className = "pic-in";
    inner.style.height = h * 170 / w + "px";
    const c = chartCopy();
    Object.assign(c.style, { width: w + "px", transform: `scale(${170 / w})`, transformOrigin: "0 0" });
    inner.appendChild(c);
    pic.appendChild(inner);
    msgs.appendChild(pic);
    hint.textContent = "Sent. The shot stays on the shelf for next time.";
    await wait(1100);
    const reply = document.createElement("div");
    reply.className = "msg them";
    reply.textContent = "Perfect, thanks!";
    msgs.appendChild(reply);
    await wait(500);
    hint.innerHTML = 'That\'s Sidesnap. <button type="button" id="again">Try again</button>';
    $("again").addEventListener("click", reset);
    state = "done";
  }

  function reset() {
    shot?.remove();
    shot = null;
    const msgs = $("msgs");
    while (msgs.children.length > 1) msgs.lastChild.remove();
    shelf.classList.remove("open");
    shelf.style.removeProperty("--push");
    hint.innerHTML = HINT;
    state = "idle";
    $("shoot").focus();
  }

  $("shoot").addEventListener("click", shoot);
  addEventListener("keydown", (e) => {
    if (e.code === "KeyS" && e.altKey && e.shiftKey && !e.metaKey && !e.ctrlKey) { e.preventDefault(); shoot(); }
  });

  // --- One key per tool ----------------------------------------------------------
  const keys = [...document.querySelectorAll(".tk")], toolName = $("toolName");
  let keysVisible = false;
  const pick = (btn) => {
    keys.forEach((b) => b.classList.toggle("on", b === btn));
    toolName.textContent = btn.dataset.n;
  };
  keys.forEach((b) => b.addEventListener("click", () => pick(b)));
  new IntersectionObserver(([en]) => { keysVisible = en.isIntersecting; }, { threshold: 0.5 }).observe($("keyboard"));
  addEventListener("keydown", (e) => {
    if (!keysVisible || e.metaKey || e.ctrlKey || e.altKey || e.repeat) return;
    const b = keys.find((b) => b.dataset.k === e.key.toUpperCase());
    if (b) pick(b);
  });

  // --- Feature cards play only while on screen -----------------------------------
  const io = new IntersectionObserver((list) => list.forEach((en) => en.target.classList.toggle("play", en.isIntersecting)), { threshold: 0.35 });
  document.querySelectorAll(".card").forEach((c) => io.observe(c));

  // --- Copy buttons --------------------------------------------------------------
  document.querySelectorAll(".copy").forEach((b) => b.addEventListener("click", async () => {
    try { await navigator.clipboard.writeText(b.dataset.copy); b.textContent = "Copied"; }
    catch { b.textContent = "Select and copy"; }
    setTimeout(() => { b.textContent = "Copy"; }, 1600);
  }));
})();
