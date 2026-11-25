/* ==========================================================================
   Shortcut Manager — Featherweight Showcase Script (~30 lines)
   Only switches visual preview tabs and icon variant previews.
   Zero keyboard hijacking, zero modals, zero heavy state.
   ========================================================================== */

(function () {
  "use strict";

  const ICONS = {
    A: { app: "assets/AppIconA.png", bar: "assets/MenuBarIconA.png" },
    B: { app: "assets/AppIconB.png", bar: "assets/MenuBarIconB.png" },
    C: { app: "assets/AppIconC.png", bar: "assets/MenuBarIconC.png" },
  };

  if (typeof module !== "undefined" && module.exports) {
    module.exports = { ICONS };
  }
  if (typeof document === "undefined") return;

  // 1. Visual Preview Tab Switcher
  document.querySelectorAll("[data-tab]").forEach((tab) => {
    tab.addEventListener("click", () => {
      const target = tab.getAttribute("data-tab");
      document.querySelectorAll("[data-tab]").forEach((t) => {
        const active = t === tab;
        t.classList.toggle("active", active);
        t.setAttribute("aria-selected", String(active));
      });
      document.querySelectorAll("[data-pane]").forEach((pane) => {
        pane.classList.toggle("active", pane.getAttribute("data-pane") === target);
      });
    });
  });

  // 2. Icon Variant Preview Switcher
  document.querySelectorAll("[data-icon-variant]").forEach((btn) => {
    btn.addEventListener("click", () => {
      const v = ICONS[btn.getAttribute("data-icon-variant")] || ICONS.A;
      document.querySelectorAll("[data-icon-variant]").forEach((b) => {
        const active = b === btn;
        b.classList.toggle("active", active);
        b.setAttribute("aria-pressed", String(active));
      });
      document.querySelectorAll("[data-app-icon]").forEach((img) => { img.src = v.app; });
    });
  });
})();
