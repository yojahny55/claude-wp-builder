// Site probes for the ux-probe fixture: one that navigates away and succeeds, one that
// works, one whose selector never matches, and one that reads what the built-in probes left.
export default [
  {
    id: 'wanders',
    criterion: 'UX-010',
    viewports: ['desktop'],
    run: async ({ page, url }) => {
      await page.goto(new URL('/second/', url).href);
      return true;
    },
  },
  {
    id: 'account-popup',
    criterion: 'UX-012',
    viewports: ['desktop'],
    run: async ({ page }) => {
      await page.click('#open', { timeout: 2000 });
      return { opened: await page.evaluate(() => !!document.querySelector('#popup.open') || document.body.dataset.open === '1') };
    },
  },
  {
    id: 'guessed-selector',
    criterion: 'UX-013',
    viewports: ['desktop'],
    run: async ({ page }) => {
      await page.click('.bwp-component-account-i', { timeout: 500 });
      return true;
    },
  },
  {
    id: 'left-alone',
    criterion: 'UX-008',
    viewports: ['mobile'],
    // The served file, parsed again, against the page the built-in probes measured.
    run: async ({ page }) => page.evaluate(async () => {
      const served = new DOMParser().parseFromString(await (await fetch(location.href)).text(), 'text/html');
      const shape = (d) => [...d.querySelectorAll('nav *, header *')].map((n) => { const c = n.cloneNode(false); c.removeAttribute('style'); return c.outerHTML; });
      const now = shape(document);
      return {
        drawerStyle: document.querySelector('#drawer')?.getAttribute('style') ?? null,
        changed: shape(served).filter((h, i) => h !== now[i]),
        open: [...document.querySelectorAll('.drawer')].filter((n) => getComputedStyle(n).display !== 'none').map((n) => n.id),
        moving: document.getAnimations().length,
        sheets: document.adoptedStyleSheets.length,
      };
    }),
  },
];
