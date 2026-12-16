- **The audit's browser probes stop reporting what is not a defect.** `bin/target-hit-test.mjs`
  left the WCAG 2.5.8 spacing exception to the reader: on one real audit 523 of 542 entries met
  it. Each `failing` entry now carries `spacing_exempt`, and `--not-found` measures the 404
  template, which was always unmeasured. `bin/ux-probe.mjs` no longer measures a menu entry or a
  card's side-by-side columns as one line of text, and finds a required mark that sits beside the
  `<label>`. `bin/link-sweep.mjs` gives `href="#"` and `javascript:void(0)` the verdict
  `placeholder` instead of `fragment`, the same as a working anchor.
