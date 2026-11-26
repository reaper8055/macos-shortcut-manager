/* ==========================================================================
   Shortcut Manager — Indie One-Pager Showcase Script
   Purely local interactions: theme toggle, command copy, icon preview, and
   scoped native <dialog> lightbox navigation. Zero global keyboard hijacking.
   ========================================================================== */

(function () {
  "use strict";

  const ICONS = {
    A: { app: "assets/AppIconA.png", bar: "assets/MenuBarIconA.png" },
    B: { app: "assets/AppIconB.png", bar: "assets/MenuBarIconB.png" },
    C: { app: "assets/AppIconC.png", bar: "assets/MenuBarIconC.png" },
  };

  const SLIDES = [
    {
      title: "Conflict Detection — Overlapping ⌘Space Shortcuts",
      src: "assets/screenshots/conflicts-view.png",
    },
    {
      title: "Hold-⌘ Cheat Sheet HUD — Floating Safari Menu Overlay",
      src: "assets/screenshots/cheatsheet-hud.png",
    },
    {
      title: "Menu Bar Popover — Quick Search & Global Pause",
      src: "assets/screenshots/menubar-popover.png",
    },
    {
      title: "Global Hotkey Inspector — Carbon Trigger + Shell Action",
      src: "assets/screenshots/detail-custom-hotkey.png",
    },
    {
      title: "Import Profile Preview — JSON Diff & Script Guard",
      src: "assets/screenshots/profile-import-diff.png",
    },
  ];

  function nextSlideIndex(current, key, count) {
    if (count <= 0) return null;
    if (key === "ArrowRight") return (current + 1) % count;
    if (key === "ArrowLeft") return (current - 1 + count) % count;
    if (key === "Home") return 0;
    if (key === "End") return count - 1;
    return null;
  }

  if (typeof module !== "undefined" && module.exports) {
    module.exports = { ICONS, SLIDES, nextSlideIndex };
  }
  if (typeof document === "undefined") return;

  // 1. Light / Dark Theme Toggle
  const root = document.documentElement;
  const themeBtn = document.getElementById("theme-toggle");

  if (themeBtn) {
    themeBtn.addEventListener("click", () => {
      const next = root.getAttribute("data-theme") === "dark" ? "light" : "dark";
      root.setAttribute("data-theme", next);
      themeBtn.textContent = next === "dark" ? "Light" : "Dark";
      themeBtn.setAttribute("aria-pressed", String(next === "dark"));
    });
  }

  // 2. Copyable Local Build Command Pill
  const copyBtn = document.getElementById("copy-cmd");
  const copyFeedback = document.getElementById("copy-feedback");

  if (copyBtn && copyFeedback) {
    let resetTimer = null;
    copyBtn.addEventListener("click", async () => {
      const text = copyBtn.getAttribute("data-copy") || "make run";
      let copied = false;
      try {
        if (navigator.clipboard && navigator.clipboard.writeText) {
          await navigator.clipboard.writeText(text);
          copied = true;
        }
      } catch {
        copied = false;
      }

      if (!copied && typeof document.execCommand === "function") {
        const el = document.createElement("textarea");
        el.value = text;
        el.setAttribute("readonly", "");
        el.style.position = "fixed";
        el.style.opacity = "0";
        document.body.appendChild(el);
        try {
          el.select();
          copied = document.execCommand("copy") === true;
        } catch {
          copied = false;
        } finally {
          el.remove();
          if (typeof copyBtn.focus === "function") {
            copyBtn.focus();
          }
        }
      }

      copyFeedback.textContent = copied ? "Copied!" : "Copy failed";
      if (resetTimer) clearTimeout(resetTimer);
      resetTimer = setTimeout(() => {
        copyFeedback.textContent = "Copy";
      }, 1600);
    });
  }

  // 3. Icon Variant Preview Switcher
  const favicon = document.querySelector('link[rel="icon"]');
  const iconButtons = Array.from(document.querySelectorAll("[data-icon-variant]"));

  iconButtons.forEach((btn) => {
    btn.addEventListener("click", () => {
      const variant = ICONS[btn.getAttribute("data-icon-variant")] || ICONS.A;
      iconButtons.forEach((other) => {
        const active = other === btn;
        other.classList.toggle("active", active);
        other.setAttribute("aria-pressed", String(active));
      });
      document.querySelectorAll("[data-app-icon]").forEach((img) => {
        img.src = variant.app;
      });
      if (favicon) {
        favicon.href = variant.app;
      }
    });
  });

  // 4. Native <dialog> Lightbox (Scoped Keyboard + Focus Restore)
  const lightbox = document.getElementById("lightbox");
  const lbImg = document.getElementById("lb-img");
  const lbTitle = document.getElementById("lb-title");
  const lbCounter = document.getElementById("lb-counter");
  const lbPrev = document.getElementById("lb-prev");
  const lbNext = document.getElementById("lb-next");
  const lbClose = document.getElementById("lb-close");

  if (lightbox && lbImg && lbTitle && lbCounter && lbPrev && lbNext && lbClose) {
    let currentIndex = 0;
    let lastTrigger = null;

    function renderSlide(index) {
      currentIndex = ((index % SLIDES.length) + SLIDES.length) % SLIDES.length;
      const slide = SLIDES[currentIndex];
      lbTitle.textContent = slide.title;
      lbCounter.textContent = `${currentIndex + 1} / ${SLIDES.length}`;
      lbImg.src = slide.src;
      lbImg.alt = slide.title;
    }

    function restoreFocus() {
      const trigger = lastTrigger;
      lastTrigger = null;
      if (trigger && typeof trigger.focus === "function") {
        trigger.focus();
      }
    }

    function closeLightbox() {
      if (typeof lightbox.close === "function") {
        lightbox.close();
      } else {
        lightbox.removeAttribute("open");
        restoreFocus();
      }
    }

    document.querySelectorAll("[data-slide-index]").forEach((trigger) => {
      trigger.addEventListener("click", () => {
        const rawIndex = trigger.getAttribute("data-slide-index");
        const parsedIndex = rawIndex !== null && rawIndex.trim() !== "" ? Number(rawIndex) : NaN;
        if (!Number.isInteger(parsedIndex)) return;
        lastTrigger = trigger;
        renderSlide(parsedIndex);
        if (typeof lightbox.showModal === "function") {
          lightbox.showModal();
        } else {
          lightbox.setAttribute("open", "");
        }
        lbClose.focus();
      });
    });

    lbPrev.addEventListener("click", () => renderSlide(currentIndex - 1));
    lbNext.addEventListener("click", () => renderSlide(currentIndex + 1));
    lbClose.addEventListener("click", closeLightbox);

    lightbox.addEventListener("click", (event) => {
      if (event.target === lightbox) {
        closeLightbox();
      }
    });

    lightbox.addEventListener("keydown", (event) => {
      if (event.metaKey || event.ctrlKey || event.altKey) return;
      if (event.key === "Escape") {
        if (typeof lightbox.showModal !== "function") {
          event.preventDefault();
          closeLightbox();
        }
        return;
      }
      const targetIndex = nextSlideIndex(currentIndex, event.key, SLIDES.length);
      if (targetIndex !== null) {
        event.preventDefault();
        renderSlide(targetIndex);
      }
    });

    lightbox.addEventListener("close", restoreFocus);
  }
})();
