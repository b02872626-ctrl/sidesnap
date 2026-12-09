// Sidesnap page: the hero video, the tool keys and the copy buttons. No libraries, no tracking.
(() => {
  const $ = (id) => document.getElementById(id);
  const reduce = matchMedia("(prefers-reduced-motion: reduce)").matches;

  // --- Hero video: hold still for people who turned motion off ---------------------
  if (reduce) $("heroVideo").pause();

  // --- Sections fade up as they scroll in (the hero and video show at once) ----------
  if (!reduce) {
    const rv = new IntersectionObserver((list) => list.forEach((en) => { if (en.isIntersecting) { en.target.classList.add("in"); rv.unobserve(en.target); } }), { threshold: 0.12 });
    document.querySelectorAll("main > section:nth-of-type(n+3):not(.cards), .cards > .card").forEach((el) => { el.classList.add("reveal"); rv.observe(el); });
  }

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
