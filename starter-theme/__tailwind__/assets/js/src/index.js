/**
 * Theme JavaScript entry point
 *
 * Compiled by @wordpress/scripts.
 * Add your custom JS here.
 */

import gsap from 'gsap';
import ScrollTrigger from 'gsap/ScrollTrigger';
import { initMotion } from './motion.js';
import { initTabs } from './tabs.js';
import { initAccordions } from './accordion.js';
import { initDirectoryFilters } from './directory-filter.js';

// Wrapped in a DOM-ready check: a bundle enqueued before the DOM is parsed
// would find no [data-motion] elements, and motion.js's motionReady guard
// blocks a later retry once it has run once.
// Guarded at the boundary too: the per-section try/catch inside initMotion
// covers the [data-motion] loop, but the counter and pointer-device loops sit
// outside it. On the readyState !== 'loading' path this call runs during module
// evaluation, so an escaping throw would abort the rest of this file and take
// unrelated theme JavaScript (the mobile menu below) down with it.
const startMotion = () => {
  try {
    initMotion(gsap, ScrollTrigger);
  } catch (err) {
    console.warn('[motion] failed to start theme motion:', err);
  }
};
if (document.readyState === 'loading') {
  document.addEventListener('DOMContentLoaded', startMotion);
} else {
  startMotion();
}

// Tabs, accordions and directory filters. Each module is a no-op on a page without
// its markup, and bin/theme-template-check.mjs fails a theme whose templates carry
// role="tab", data-accordion-trigger or data-directory while its import is missing.
const startWidgets = () => {
  initTabs();
  initAccordions();
  initDirectoryFilters();
};
if (document.readyState === 'loading') {
  document.addEventListener('DOMContentLoaded', startWidgets);
} else {
  startWidgets();
}

// Anchor offset under a sticky header. base/reset.css pads html's scroll-padding-top by
// --header-offset; this keeps that variable equal to the header's real height, which
// differs between the desktop bar and the mobile one. The offset is where the header ends
// once pinned: its own `top` plus its height, so a header pushed below the admin bar
// (`.admin-bar #masthead { top: 32px }`) counts the bar too. A header that is not sticky
// or fixed scrolls away with the page and sets 0.
const initHeaderOffset = () => {
  const header = document.getElementById('masthead');
  if (!header) {
    return;
  }
  const root = document.documentElement;
  const update = () => {
    const style = getComputedStyle(header);
    const pinned = style.position === 'sticky' || style.position === 'fixed';
    const top = parseFloat(style.top) || 0;
    root.style.setProperty('--header-offset', pinned ? `${Math.ceil(top + header.getBoundingClientRect().height)}px` : '0px');
  };
  update();
  if ('ResizeObserver' in window) {
    new ResizeObserver(update).observe(header);
  }
  window.addEventListener('resize', update, { passive: true });
};
if (document.readyState === 'loading') {
  document.addEventListener('DOMContentLoaded', initHeaderOffset);
} else {
  initHeaderOffset();
}

// Mobile menu toggle
//
// Guarded by readyState like the initialisers above: a cache or "delay JS" plugin
// can load this bundle after DOMContentLoaded has fired, and a listener registered
// only on that event would then never run, leaving the button dead.
const initMobileMenu = () => {
  const menuToggle = document.querySelector('.menu-toggle');
  const mobileMenu = document.querySelector('.mobile-menu');
  if (!menuToggle || !mobileMenu) {
    return;
  }

  // aria-controls needs an id on the controlled element.
  if (!mobileMenu.id) {
    mobileMenu.id = 'mobile-menu';
  }
  menuToggle.setAttribute('aria-controls', mobileMenu.id);

  const setOpen = (open) => {
    mobileMenu.classList.toggle('hidden', !open);
    menuToggle.setAttribute('aria-expanded', open ? 'true' : 'false');
  };

  menuToggle.addEventListener('click', () => {
    setOpen(menuToggle.getAttribute('aria-expanded') !== 'true');
  });

  // Escape closes an open menu and hands focus back to the button that opened it.
  document.addEventListener('keydown', (event) => {
    if (event.key === 'Escape' && menuToggle.getAttribute('aria-expanded') === 'true') {
      setOpen(false);
      menuToggle.focus();
    }
  });

  // Tab and Shift+Tab go round the button and the links of an open menu that covers the
  // page: without this, Tab leaves the menu for content the visitor cannot see. A menu in
  // the page flow only pushes the content down, everything stays visible, and it traps
  // nothing. The button is part of the round because it is what closes the menu.
  const focusable = 'a[href], button, input, select, textarea, summary, [tabindex]';
  // Not offsetParent: it is null on a visible element with position: fixed. The content of a
  // closed <details> has a box and is `visible`, and still takes no focus.
  const canFocus = (el) =>
    el.tabIndex >= 0 &&
    !el.matches(':disabled') &&
    !el.closest('[inert], details:not([open]) > :not(summary:first-of-type)') &&
    el.getClientRects().length > 0 &&
    getComputedStyle(el).visibility === 'visible';

  // The menu is a layer by itself or because its header or drawer is one. The search stops at
  // a box that also holds the page content: that one is a page wrapper, not a layer over it.
  const coversPage = () => {
    for (let el = mobileMenu; el && el !== document.body && !el.querySelector('main'); el = el.parentElement) {
      if (['fixed', 'absolute'].includes(getComputedStyle(el).position)) {
        return true;
      }
    }
    return false;
  };

  document.addEventListener('keydown', (event) => {
    if (event.key !== 'Tab' || event.defaultPrevented || event.altKey || event.ctrlKey || event.metaKey) {
      return;
    }
    if (menuToggle.getAttribute('aria-expanded') !== 'true' || !canFocus(menuToggle)) {
      return; // closed, or left open while the window grew to the desktop bar
    }
    if (!coversPage()) {
      return;
    }
    // Read on every Tab: a submenu can open or close while the menu stays open.
    const links = Array.from(mobileMenu.querySelectorAll(focusable)).filter((el) => el !== menuToggle && canFocus(el));
    if (!links.length) {
      return;
    }
    const round = [menuToggle, ...links];
    const at = round.indexOf(document.activeElement);
    const next = event.shiftKey ? at - 1 : at + 1;
    // Between two links the browser moves the focus itself. The button is handled here
    // whichever way, because the menu need not follow it in the document.
    if (at > 0 && next > 0 && next < round.length) {
      return;
    }
    event.preventDefault();
    if (at === -1) {
      round[event.shiftKey ? round.length - 1 : 1].focus();
      return;
    }
    round[(next + round.length) % round.length].focus();
  });
};
if (document.readyState === 'loading') {
  document.addEventListener('DOMContentLoaded', initMobileMenu);
} else {
  initMobileMenu();
}

// Decorative CSS backgrounds wait until they are near the viewport.
//
// A `background-image` has no `loading` attribute, so without this the browser
// downloads every decorative section background with the first paint, however
// far below the fold it sits. The declaration is printed by
// __starter___lazy_background_attr() into `data-__starter__-bg`, and repeated
// inside a <noscript><style> block so a visitor without JavaScript sees the same
// page. The hero is never deferred this way: it is the LCP element.
const initLazyBackgrounds = () => {
  const lazyBackgrounds = document.querySelectorAll('[data-__starter__-bg]');
  if (!lazyBackgrounds.length) {
    return;
  }

  // Appended, never assigned: these sections can already carry an inline style
  // from the template, and `cssText = declaration` would silently drop it. The
  // getter returns the serialised block, which ends in `;` whenever it is not
  // empty, so the append is always well formed.
  // The null test is what makes the call idempotent. Without it a second paint
  // of the same element — a carousel that moves the node, a future edit that
  // observes an idle element too — appends the string `null` to the style.
  const paint = (el) => {
    const declaration = el.getAttribute('data-__starter__-bg');
    if (!declaration) {
      return;
    }
    el.style.cssText += declaration;
    el.removeAttribute('data-__starter__-bg');
  };

  // Queried again when it fires, not captured above: a carousel or slider moves
  // these nodes into its own track, so the list taken now can be stale by then.
  const paintIdle = () => {
    window.setTimeout(() => {
      document
        .querySelectorAll('[data-__starter__-bg][data-__starter__-bg-idle]')
        .forEach(paint);
    }, 1200);
  };

  // The readyState test is load-bearing, not defensive. A bundle that runs after
  // the load event has already fired — which is the normal case for a deferred
  // script on a cached page — would never see a `load` listener called, and every
  // idle background would stay unpainted for the rest of the visit.
  if (document.readyState === 'complete') {
    paintIdle();
  } else {
    window.addEventListener('load', paintIdle);
  }

  // The fallback paints what the observer would have observed, and only that.
  // An idle element is inside the first viewport, so painting it here paints it
  // during the initial parse — which is the one thing the idle flag exists to
  // prevent. It stays with paintIdle, which is already scheduled above.
  if (!('IntersectionObserver' in window)) {
    lazyBackgrounds.forEach((el) => {
      if (!el.hasAttribute('data-__starter__-bg-idle')) {
        paint(el);
      }
    });
    return;
  }

  // 600px of margin, so the image is requested before the section is on screen
  // and the visitor does not scroll into an empty band.
  const observer = new IntersectionObserver(
    (entries, obs) => {
      entries.forEach((entry) => {
        if (entry.isIntersecting) {
          paint(entry.target);
          obs.unobserve(entry.target);
        }
      });
    },
    { rootMargin: '600px 0px' }
  );

  lazyBackgrounds.forEach((el) => {
    if (!el.hasAttribute('data-__starter__-bg-idle')) {
      observer.observe(el);
    }
  });
};

if (document.readyState === 'loading') {
  document.addEventListener('DOMContentLoaded', initLazyBackgrounds);
} else {
  initLazyBackgrounds();
}
