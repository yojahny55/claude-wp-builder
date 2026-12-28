# Taste floor

Adapted from nateherkai/scroll-craft (MIT).

## Contents

- Spacing
- Typography
- Colour
- Text over media
- Depth
- Cards
- Motion
- States and content
- Browser surfaces
- Token source of truth
- The squint test

Read before writing markup, not after. Build without a checklist announcement.

Everything here checks the rendered result, not the intention. "I used the
spacing scale" is not evidence; the computed value is.

---

## Spacing

Rhythm comes from contrast between tight and generous, never one value
repeated until everything weighs the same. If you cannot point to which
intervals are tight and which are the breaks, the page has no rhythm.

- Step every interval inside a section on a 4px base (multiples of `0.25rem`). A
  4-base gives useful middle steps an 8-only scale misses. The two spacing tokens are
  `--space-section` (between sections) and `--space-gutter` (the edge); everything else
  is a literal on that base.
- **More space above a heading than below it.** The gap belongs at the
  boundary between sections, not inside a heading-and-body pair. Getting this
  backwards is the single most common spacing error, and it makes the page
  read as a list.
- **The `--space-section` floor is a scroll budget, not a spacing preference.** A
  `clamp()` whose minimum is `4.5rem` puts 72px above and below every section on a
  390px screen; at nine sections that is 14.4vh of the page spent on padding alone,
  before a single section has said anything — length the budget in `devices.md` never
  allowed for. Floor it around
  `2.75rem` and let the fluid middle do the work. This bullet exists because the
  suggested token did not follow the rule in the next line.
- Section padding is fluid (`--space-section`). A phone should not inherit
  desktop air; 8rem of padding on a 375px screen is a scroll tax.
- Group by proximity before reaching for a container. If you added a border
  to show two things are related, the spacing was wrong first.
- Gutters scale with viewport (`--space-gutter`). Full-bleed media goes edge
  to edge; text never does.

**Optical, not mathematical.** Equal computed padding around an irregular
shape produces uneven visual weight and looks wrong. Correct against the
render, not the number.

---

## Typography

- **Two typefaces maximum.** Display carries voice, text carries prose. A
  third is a costume.
- **A small-caps eyebrow tracks at `0.08em`, and `0.16em` is over the line.**
  `impeccable detect` reads wide tracking on a short uppercase string as a slop
  signature, and the threshold sits between those two values. `page-head`'s own kicker
  uses `0.08em` and passes every round; a bespoke eyebrow at `0.16em` took one slop
  finding per page and failed the gate on eleven of them. Stay at or below `0.1em`, and
  prefer copying `page-head`'s kicker rule to inventing one.
- **A heading element is a role, not a size — never use one as a small label.**
  An `<h2>` styled at 0.8rem does not read as small print to the type scale; it
  enters the h2 role and flattens the measured ladder for the **whole page**,
  including sections that are perfectly proportioned. A real build tripped
  `flat-type-hierarchy` with `h2 12.8px, body 15.5px, h3 17.3px` — and the 12.8px
  was three column labels in the footer, on every page. If it needs to look like a
  label, it is a `<p>`; give the region its name with `aria-label` instead.
- **A component heading clears at least 1.25× over body at its own size.** A
  trimmed heading that lands at 1.12× reads as bold body text and measures as a
  flat scale. Check the ratio at the size it actually renders, not at the token's
  nominal value.
- **Tracking tightens as size grows.** A typeface set at 6rem with default
  tracking reads loose and amateur. The compositions set display type between
  `-0.015em` and `-0.025em` and leave body at normal; follow them. This is optical
  correction, not decoration.
- **Body measure 45 to 75ch**, as a `max-width` in `ch` on the text element. A
  full-width paragraph on a 1600px monitor is unreadable regardless of font size.
- **Line height is inverse to measure.** Wider lines need more leading.
  Display sits at 0.94 to 1.06, body at 1.6.
- **Light text on dark needs compensation on three axes**: slightly more line
  height, a touch more tracking, one step more weight. Dark-mode type set to
  light-mode metrics looks thin and blurry, and this is why.
- `text-wrap: balance` on headings, `pretty` on body.
- Display size maxes around ~6rem outside a genuine hero moment. Bigger is
  not more confident.
- **Step the hero down one rung below ~700px.** A hero `clamp()` that floors at
  3.4rem has a *desktop* floor: 390px wraps a normal hero headline into six
  lines. Give the clamp a phone-sized floor, around 2.25rem. The portrait crop
  of the image is covered in `hero-depth.md`; the portrait crop of the type is
  missed more often.
- **Hero density, decided while authoring.** Headline at most two lines at
  1440 and three at 390 — the same limit `verify.md`'s mobile-headline line
  grades and every hero composition's README states — subtext at most about 25 words,
  at most four text elements in the hero, and the
  CTA visible without scrolling. These are copy limits, not layout ones: a
  hero written past them cannot be rescued by type scale, and discovering it
  from a render costs a whole verify round. Trust logos, pricing teasers and
  micro-taglines belong in a section of their own below the fold.

**Font choice.** Inter is a discouraged default: it is the most-used face in
AI-generated pages and reads as a non-decision. Reach first for Geist,
Archivo, Outfit, Satoshi, Cabinet Grotesk, or the brand's own face. Inter is
correct when the brand asks for neutral, or when the brief is accessibility
first.

**Serif is not a synonym for premium.** "It feels editorial" is not a reason.
Use one only when the brand names it, or when the work is genuinely
editorial, luxury, or heritage and you can say why *this* serif fits *this*
brand.

**Emphasis inside a headline** uses italic or bold in the same typeface.
Dropping a serif word into a sans headline for visual interest is amateur.

---

## Colour

- **Six roles, one accent.** Canvas, surface, ink, ink-soft, accent,
  accent-ink. The accent owns a region's role; scattered tiny accents are
  confetti. No warm-grey CTA exception.
- On a page that hard-cuts between **light and dark grounds**, one accent
  physically cannot clear 4.5:1 on both from a single stop. The page carries
  a two-stop accent: one hue, two lightnesses, keyed per kind of ground (light or dark) and
  redefined per section alongside ink. Still one accent per ground, still one
  hue per page. Two different hues is not what this licenses.
- **Secondary text tinted, never flat gray.** Derive it from the foreground
  and surface hue. `#888` on a warm dark ground looks dirty.
- **No pure black.** `#000` has no air in it. Off-black is the minimum.
- Contrast, measured on the render: body ≥4.5:1, large text ≥3:1, controls
  and focus indicators ≥3:1.
- Colour drift keeps the whole page in one set of grounds; see `drift` in
  `devices.md`.

**Redefining `--color-ink` on a subtree does not re-ink text under it.**
`color` is inherited by its *computed value*, so text whose `color` already
resolved on `<body>` keeps body's ink no matter what a section redefines the
token to. Every page that inverts ground mid-page hits this, and it fails
silently: the inverted section renders bone type on concrete at 1.15:1 while
a harness that correctly classifies the line as light-on-dark grades it in
the wrong direction. The fix is one declaration on the same subtree:

```css
.section--light { --color-ink: #14110C; --color-ink-soft: #4A443A; color: var(--color-ink); }
```

Restate `color` wherever you restate the token. The same applies to any
other inherited property driven from a token on a subtree.

**The premium-consumer palette trap.** Warm cream background, brass or clay
accent, espresso near-black text is the default reach for every artisan,
food, and wellness craft brief, and it makes every brand look identical.
Off-black over cream-and-brass is fine only when the brand names those
colours.

**The AI-purple trap.** Violet-to-blue gradients, neon glow, glowing buttons.
Not unless the brand asks.

---

## Text over media

"No full-frame overlay" is the rule. Here is what to do instead, because the
rule on its own sends people to a slightly weaker full-frame overlay.

There are three shapes, and which one is right depends only on where the
copy sits:

1. **A corner** density, sized to the copy block: a radial gradient anchored
   at the copy's corner. Right when copy is anchored to a corner on a wide
   screen. An edge gradient darkens a whole band across the frame to cover
   one corner; a corner gradient puts density where the text is and leaves
   the photograph alone.
2. **A band**, transparent above roughly 58% — `hero-bleed` carries one as
   `.hero-bleed__scrim`. Right whenever copy spans the full width of the
   frame, which is what *both* corner anchors become below 860px, so a corner
   scrim switches to a band there, in the section's own CSS.
3. **A column** density under the text column, on a section where copy holds
   one side and a full-bleed image the other. Leaves the other half of the
   frame untouched.

**An `<img>`'s `width` and `height` are overridden both or neither** — usually
`width: 100%; height: auto`, or an explicit height plus `object-fit: cover` when the
frame's shape is fixed. Overriding one leaves the other at the attribute's raw pixel
value, and a 1920x1080 plate in a narrow column renders 1080px tall and pushes
everything under it off the fold.

Above all three: when a photographic ground sits behind a text column,
**mask the image away from the text** rather than laying anything over it. A
`mask-image` or `clip-path` that ends where the column begins gives the type
a clean ground and gives the photograph its full contrast back, and it beats
any scrim.

**A scrim must not be a child of the text it protects.** A verification pass
that hides the copy element hides everything inside it, photograph frame
underneath included, so a `::before` on the copy block is hidden too and the
scrim is never measured. Put it in a sibling element. See verify.md.

Then measure it. A scrim tuned by eye routinely lands at 9:1 where 4.5:1 was
needed, which throws the photograph away for nothing, or at 2.8:1 on one
frame while the clip brightens under the copy. Both are invisible until the
harness reports the number.

---

## Depth

The depth axis separates a premium page from a styled document, and it is
not one property. Five tools, used together:

1. **Shadow offset and blur.** Real raised things cast light downward. A
   zero-offset coloured halo is decoration, not depth. Tint the shadow to
   the canvas hue; pure black shadows on a coloured ground look like dirt.
2. **Edge light.** A 1px top highlight (an inset `box-shadow` one pixel
   down, in a light tint of the surface) sells a raised surface better than
   any amount of blur; real lips catch light.
3. **Scale and blur with distance.** Things further away are smaller,
   softer, lower contrast. Parallax without this reads as sliding, not depth.
4. **Overlap.** One element crossing another's boundary establishes more
   depth than shadow. Free, and underused.
5. **Grain.** A flat dark ground bands on real displays. A grain overlay at
   4-5% opacity is the difference between "a dark page" and "a lit room".

Three elevation steps, no more, each a shadow tinted to the canvas hue. If
everything is elevated, nothing is.

**Today's antidote is tomorrow's default.** Grain, film texture, asymmetry and
tactile brutalism are in every trend roundup, which means
the next generation of models is learning them as the safe answer. Reaching for
grain because it reads as anti-AI is the same move as reaching for a purple
gradient because it read as modern. What does not commoditise is the reason: a
texture chosen because this brand makes physical objects is defensible, and the
same texture chosen because it looks hand-made is decoration. State the reason in
`demo/BRIEF.md` or leave the surface flat.

---

## Cards

A card is a lazy container *when it is standing in for a decision nobody made*.
Before using one, ask what it is doing that proximity, a hairline, or space could
not.

**The failure is identical cards, not cards.** Read as a ban on cards, this
section produces hairline-separated definition lists for every section of every
page — which is the same undifferentiated shape the ban exists to prevent, wearing
different CSS. A build that followed it faithfully was reported by its client as
"so much text and basically the same structure", and every one of those sections
was a hairline list written because a card felt forbidden. A card carrying a
figure, a meter and a band name is not the tell; four identical cards carrying an
icon, a heading and a sentence are.

The same applies to icons. `icon` appears in this skill exactly once — in the
prohibition below — and an author reading only that comes away believing icons are
a slop signal. They are not. **Decorative** icons are: an icon that repeats the
heading next to it, or fills a space where a fact should be. An icon that carries
meaning, or draws itself on as its section arrives, is craft, and clients ask for
it by name.

- **Never a grid of identical icon + heading + text cards as page
  structure.** The most recognisable AI-page tell there is.
- **Never nest cards.**
- **Never three equal columns of feature cards.** Use an asymmetric grid, a
  two-column zigzag (max two in a row), a rail, or plain type on space.
- If a multi-cell grid has an empty trailing cell, the grid was planned
  wrong. Reshape it; do not paste in a blank tile.
- Pick one corner-radius scale and hold it across the page. Pill buttons on
  a square-card page is broken, not eclectic.
- **No coloured left border** on notices, notes or cards. Carry the state with a
  soft ground, a meaningful icon or the words. A blockquote, a column rule and the
  current item of a table of contents are not this.
- **A badge marks the exception.** When most items carry the same one it says
  nothing; badge only the odd one out.
- **A card with one destination is clickable as a whole**, through one real link
  stretched over it. Never nest a control inside that link.

---

## Motion

The scroll devices are the page's motion. Everything else stays small and
fast.

- `transform` and `opacity` only for anything continuous. `clip-path` is the
  sanctioned third, for wipes. Never animate width, height, margin, padding,
  top or left, never `transition: all`. Restrict continuous animation to
  transform and opacity only.
- `--motion-p` is the 0-to-1 progress the motion engine publishes on every
  scrubbed section. It is the seam anything not covered by the device kit
  hooks into via `calc()`.
- **Never `ease-in` on UI.** It delays the moment the eye is already on.
  `ease-out` at 200ms feels faster than `ease-in` at 200ms.
- Built-in CSS easings are too weak. Use `--ease-entry`, the curve
  `design-md.md` reads off the reference.
- **UI transitions under 300ms.** Hover 120-180ms, buttons 100-160ms. Scroll
  devices are exempt: paced by hand, not by duration.
- **Never `scale(0)`.** Enter from `scale(0.95)` plus `opacity: 0`. Nothing
  in the real world appears from nothing.
- Press feedback on anything pressable: `scale(0.97)` or `translateY(1px)`.
- Stagger group entrances 30 to 80ms. Longer feels slow.
- Gate hover motion behind `(hover: hover) and (pointer: fine)`.
- Every interactive element gets hover, focus-visible, active and disabled
  states. A page with only a resting state is half-built.
- **Focus-visible must be visible.** Themed accent, with offset.
- **Button text fits on one line at desktop.** A wrapped CTA is broken.
  Primary CTA labels are one to three words.
- **One label per intent.** "Get in touch" in the nav and "Let's talk" in
  the footer are the same button with two names. Pick one, use it
  everywhere.
- **Check button contrast.** White text on a light button, or a ghost button
  on a photo with no scrim, fails.
- **When a section states something quantitative, draw it.** A range, a
  proportion, a sequence, a before and an after, a weighting, a comparison —
  these are pictures, and writing them as a paragraph is the single biggest
  source of "too much text" there is. This is the one positive instruction in a
  file otherwise made of prohibitions, and its absence is why builds that obeyed
  every rule here still shipped as walls of prose: the floor said what not to do
  and never once said reach for a graphic.
  A fact published about the sector — a score range and its bands, a statutory
  timescale, a standard fee structure — is not an invented statistic. It is the
  subject. Draw it.
- **Cut inside the sentence, not at its pivot.** Told to reduce text, the
  tempting cut is the one that leaves a contrast: *"We are not a law firm. We do
  not give legal advice — the application of the law to your circumstances. For
  that, consult an attorney."* becomes *"Not a law firm. No legal advice. For
  that, see an attorney."* That removes almost no information; what it removes is
  the sentence, leaving a manufactured aphorism. Three of those in one section is
  a **cadence**, and `impeccable detect` names it. Drop modifiers, subordinate
  clauses and hedges; keep the subject and the verb.

  **The bold-lead-in list format invites this specifically.** `<b>Lead.</b> Rest
  of the sentence.` makes the lead a natural fragment, so one trim pass turns
  every row into an aphorism at once — the defect arrives as a set, not as a
  single line. Any composition shaped that way carries the risk with it, and a
  "less text" pass over one is the moment to vary sentence length deliberately.
- Real copy, not lorem. Real names, not "John Doe". Real numbers or no
  numbers.
- **No invented statistics.** Fake precision (`4.1×`, `92%`, `48k`) is a
  legal and credibility liability, not a design element.
- **Hero headlines never use the kinetic split.** A hero section is `reveal`,
  which fades its direct children in on entry — at the top of a page that is
  first paint. `kinetic` masks every word until a scroll trigger fires, and a
  visitor who never scrolls sees a headline clipped mid-word. That is what the
  first shipped craft build did.

---

## States and content

Real copy, real names, real numbers or no numbers, in every state a
component can be in: empty, loading, error, populated. A component whose
empty state was never designed will be discovered in production, not review.

- **Delete, critique, then delete again.** Drop the subtitle that repeats its heading
  and the hint that says what is already visible. Legal, price and data-loss text
  stays, and so do accessible names.
- **Never open a modal over a modal.** Replace the content of the open one, or use a
  page.
- **Nothing moves while loading.** Reserve the space of images, fonts, embeds and late
  messages.
- **One skeleton per view**, shaped like what is coming. None when the content arrives
  at once.

---

## Browser surfaces

The parts you did not draw still carry design, and this is the cheapest
signal that a page was built rather than assembled. It is also the step that
gets skipped most reliably.

Selection colour, caret colour, focus ring, scrollbar, underline offset and
thickness, tabular numerals in anything that counts or tabulates.

---

## Token source of truth

Tokens are declared once in `:root`, generated from `demo/DESIGN.md`, which
`/wp-init` carries into the theme, so a hardcoded hex in a section is a defect.

---

## The squint test

Blur the page until detail is gone. You should still be able to name the
primary element, the secondary element, and the major groups, in order.

If everything greys into one even field, the problem is hierarchy, and no
amount of shadow, gradient or motion will fix it.
