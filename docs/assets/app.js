(() => {
  const root = document.documentElement;
  const saved = localStorage.getItem("hemo-theme");
  const prefersDark = window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches;
  root.dataset.theme = saved || (prefersDark ? "dark" : "light");
  const btn = document.getElementById("theme-toggle");
  const paint = () => { if (btn) btn.textContent = root.dataset.theme === "dark" ? "☀" : "☾"; };
  paint();
  if (btn) btn.addEventListener("click", () => {
    root.dataset.theme = root.dataset.theme === "dark" ? "light" : "dark";
    localStorage.setItem("hemo-theme", root.dataset.theme);
    paint();
  });
  // Copy buttons
  document.querySelectorAll("[data-copy]").forEach(el => {
    el.addEventListener("click", async () => {
      const text = el.getAttribute("data-copy") || (el.closest(".codeblock, .install")?.querySelector("code, .cmd")?.textContent ?? "");
      try { await navigator.clipboard.writeText(text); el.textContent = "copiado"; }
      catch { el.textContent = "selecciona y copia"; }
      setTimeout(() => { el.textContent = "copiar"; }, 1400);
    });
  });
  // Mobile menu
  const menu = document.getElementById("menu-toggle");
  if (menu) menu.addEventListener("click", () => document.querySelector(".side")?.classList.toggle("open"));
  // Scrollspy in side nav
  const links = [...document.querySelectorAll(".side a[href^='#']")];
  if (links.length && "IntersectionObserver" in window) {
    const map = new Map();
    links.forEach(a => { const t = document.getElementById(a.getAttribute("href").slice(1)); if (t) map.set(t, a); });
    const obs = new IntersectionObserver(entries => {
      for (const e of entries) if (e.isIntersecting) {
        links.forEach(a => a.classList.remove("active"));
        map.get(e.target)?.classList.add("active");
      }
    }, { rootMargin: "-70px 0px -70% 0px", threshold: 0 });
    map.forEach((_, t) => obs.observe(t));
  }
})();
