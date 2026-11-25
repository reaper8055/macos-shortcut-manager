/* ==========================================================================
   Shortcut Manager — Featherweight Showcase Script
   Only switches visual preview tabs (with WAI-ARIA arrow navigation) and icon
   variant previews. Zero global keyboard hijacking, zero modals, zero state.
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

  // 1. Visual Preview Tab Switcher (WAI-ARIA roving tabindex + arrow keys)
  const tabs = Array.from(document.querySelectorAll('[role="tab"][data-tab]'));
  const panes = Array.from(document.querySelectorAll("[data-pane]"));

  function activateTab(tab, { focus = false } = {}) {
    const target = tab.getAttribute("data-tab");
    tabs.forEach((t) => {
      const active = t === tab;
      t.classList.toggle("active", active);
      t.setAttribute("aria-selected", String(active));
      t.setAttribute("tabindex", active ? "0" : "-1");
    });
    panes.forEach((pane) => {
      pane.classList.toggle("active", pane.getAttribute("data-pane") === target);
    });
    if (focus) {
      tab.focus();
    }
  }

  tabs.forEach((tab, index) => {
    tab.addEventListener("click", () => activateTab(tab));
    tab.addEventListener("keydown", (event) => {
      if (event.metaKey || event.ctrlKey || event.altKey) return;
      let nextIndex = null;
      if (event.key === "ArrowRight") {
        nextIndex = (index + 1) % tabs.length;
      } else if (event.key === "ArrowLeft") {
        nextIndex = (index - 1 + tabs.length) % tabs.length;
      } else if (event.key === "Home") {
        nextIndex = 0;
      } else if (event.key === "End") {
        nextIndex = tabs.length - 1;
      }
      if (nextIndex !== null) {
        event.preventDefault();
        activateTab(tabs[nextIndex], { focus: true });
      }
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
