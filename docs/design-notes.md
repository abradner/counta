# counta.click — UI/UX design notes

Working notes from the design phase (2026-08-03/04). The clickable reference is `assets/counta-prototype.html`; the canonical pen graphic is `assets/counta-pen.svg` (IDs + CSS-variable theming documented in its header comment).

## Locked decisions

- Two modes, one screen: pen setup is a one-time flow; daily use shows dose + remaining + "Dose now" only. The pen graphic is the constant anchor; flipping it to its back side IS the mode transition.
- Dose entry is dual-unit (mg/U ⇄ clicks) but **clicks are canonical** in the data model; units are derived display. The readout always leads with clicks — the action performed on the pen.
- Total clicks per pen: prepopulated from the product preset, user-overridable (custom pens).
- Click math reference (Wegovy 2.4 mg FlexTouch): 74 clicks = 2.4 mg dial; 4 doses/pen = 296 clicks = 9.6 mg / 3 mL. mg→clicks rounds to nearest; the app then displays the true mg for the chosen clicks (8 clicks ≈ 0.26 mg). Insulin FlexTouch: 1 click = 1 U (verify per product); Tresiba U200: 1 click = 2 U (verify).

## Dose-counter copy: numeric vs progress pens

Products need a `counter_style` flag:

- `numeric` (insulin FlexTouch): the window shows real numbers. Copy: "counter will show 12".
- `progress` (Wegovy, likely other GLP-1 FlexTouch): the window is binary — a 0/priming glyph, a long blank scroll, and the full-dose mark. Nothing readable in between; **the click count is the only measure**. Copy must not imply the window shows the dose.

Proposed copy for `progress` pens (dose readout, in order of preference):

1. `8 clicks` / "≈ 0.26 mg · the window shows no number — your click count is the dose"
2. `8 clicks` / "≈ 0.26 mg · dial sits about 1/9 of the way to the 2.4 mark" (position hint = digitized version of the dot-on-pen trick)
3. Confirmation modal: "Did you dial **8 clicks**? The scroll should sit just past the 0 mark."

Enhancement worth building: a mini window-scroll widget under the readout — a horizontal bar with the 0 glyph and full-dose mark, and a marker at `clicks / clicks_per_full_dose` (8/74 ≈ 11%) showing where the real dial should visually sit. Doubles as a sanity check before injecting.

## Pen flip ("spin") v2 — to really sell it

Current: label text squash-swaps, selector ribs shift 4 px. Needed:

- The **whole label sticker swaps**, not just the text: `#label-front` and `#label-back` each get their own sticker bg (back = plain white reverse sticker, no accent stripes), both scaleX-squashing through 0 at the midpoint.
- **Ribs travel far**: author extra ribs beyond both edges of the selector, clip with a mask to the selector rect, translate the rib group ~1.5 rib-spacings during the flip (then snap back — the eye can't tell). Same treatment for the insulin-scale ticks.
- **Counter window, dose pointer and dose text disappear** on the back (they're front-face features): squash/fade with the label.
- `prefers-reduced-motion`: instant swap, no travel.

## Multi-pen

- **A pen that can't be opened never hides the others (#9, 2027-01-02).** One damaged blob used to fail the whole sign-in, with a message about the passkey. The pens that open are shown, and a notice above every signed-in screen says how many didn't, that counta hasn't changed or deleted them, and that the step, dates and amounts may be wrong without their doses. That matters most on a plan, whose step is found by counting doses on every pen that carried it, so scheduling a plan in the calendar is refused rather than left naming a step that may be wrong. An empty pen can still withdraw reminders it published.
- Accessible primary control: the header chip becomes a pen switcher — a real `<select>` (or ARIA listbox) listing pens as "Wegovy · 9.6 mg · 62%". Zero a11y risk, works tonight.
- Enhancement: swipeable carousel (per mockup, adjacent pens peeking) — `scroll-snap-type: x mandatory` + `scroll-padding` for the peek, each pen a focusable element in a listbox/tablist with roving tabindex and arrow-key support, changes announced via `aria-live`, chip stays in sync as the alternative input. Carousel is presentation; the chip/select remains the guaranteed path.

## History

The recent-doses list stays capped (5) on the main screen; "View all" opens a history modal: full log, basic filters (date range, this-pen/all-pens), **implicit missed doses** derived from frequency gaps (rendered as ghost rows, clearly inferred-not-recorded), and export (CSV + the ICS schedule).

## Mobile sizing silver bullet (prototype only)

Everything is px-sized; rather than a rem refactor before the real codebase exists:

```css
@media (max-width: 430px){ .app { zoom: 0.82; } }
```

`zoom` is supported in Chrome/Safari/Firefox 126+. Do the proper rem/container-query pass in the real codebase.

## Roadmap

Feature tracking lives in [GitHub issues](https://github.com/abradner/counta/issues), not this file.

**Anti-roadmap** — standing policy, so it stays here: no weight tracking, symptom dashboards, community feeds, AI coaching, or interaction checkers. Every GLP-1 app does these; they are other ponies' tricks, and most expand the sensitive-data surface the privacy design exists to avoid.

Added 2026-08-09 with the dose plan (#21): **no multi-injection dosing.** The AU product information's top Wegovy maintenance dose is 7.2 mg given as *three separate 2.4 mg injections*. That is not a dial position — it is a procedure, 222 clicks against a 74-click dial, and modelling it means counta reasoning about how many injections make a dose. We're a click counter, not a medical practitioner. The shipped preset stops at 2.4 mg, and a plan step is one dial of one pen.

## Account panel (#57)

- **Everyday actions first, deletion last and apart.** "Back to pens" and "Sign out" are grouped. "Delete account & all data" comes after them, under its own "Danger zone" heading, with space and a divider between. It used to sit above them as an identical full-width button, and got tapped by mistake.
- **Quieter, not smaller.** It is a left-aligned, underlined text button in the red ink, not a bordered block. It keeps a 44px hit target, the focus ring and full-strength contrast, and DOM order matches what's on screen. The confirmation dialog is unchanged.

## Next-dose forecast (#37)

- **One notion of dosing time, in one function.** `dosing_time.js#dosingTime` is what both the on-screen forecast and the calendar export call. Pressing "Dose now" is the best observation counta can get without asking a question nobody wants — the person is dosing as they press it — so that moment, rounded to the half hour, is stored against the dose as a wall-clock `HH:MM` and preferred everywhere. With nothing observed yet it falls back to #14's original proxy, the moment you're here now, and the copy says it's a guess.
- **Stored as wall-clock, never an instant.** "18:00" stays 18:00 across a daylight-saving change and across a move to another timezone, which an instant would not (§9.6) — the same reason #14's ICS uses floating local time.
- **One notion of the next dose, too (#56, 2027-01-02).** Sharing the time of day was not enough: the screen and the export each chose which dose to count from and how to round the cadence. On a pen swapped in partway through a plan, the calendar started on the day of export instead of a cadence after the last dose. `dosing_time.js#nextDoseAt` now gives both of them one date and time from one list of doses: this pen's own, or on a plan those of every pen that carries it, including any from before the plan started.
- **No reminder is spent on a moment that has gone.** When the next dose is overdue, the screen still names the day it was due, and the exported series starts today. If today's time has passed too, that one dose gets a reminder at the next half hour and the rest keep their usual days and time, unless the next dose is nearer, in which case the series starts there. Otherwise each missed reminder uses up a dose, and after a gap on a plan the next one anyone saw would name a later step's amount.
- **Twice a week means every 3.5 days, so the time moves as well as the day.** After 08:00 on Monday comes 20:00 on Thursday, then 08:00 on Monday. Both surfaces used to round the first gap up to four days while the calendar stepped by 84 hours from there, which made every reminder half a day late.
- **Backdated doses record no time.** A dose entered for last Tuesday wasn't taken at this moment; stamping the present on it would invent an observation that the calendar then sets real reminders from.
- **The dial opens at the dose this person is on, and "doses left" names its amount (#39, 2027-01-02).** On a pen with no plan the dial used to open at the smallest common dose, so someone on 2.4 mg read "37 doses left" on a pen holding four. It now opens at the latest dose logged on that pen, falling back to the smallest common dose only when there isn't one, and the tile always says which amount it is counting. A dose is not used if it was on another pen, or if correcting this pen's product or capacity has changed what its clicks deliver. The forecast doesn't offer that dose as "same as last time" either.
- **The end of a pen is not a dose.** "Doses left" divides by the dose that was asked for, not by what the dial could reach. When less than that is left, the dial holds at the remainder, the tile says 0, the warning says there isn't enough for a full dose, and the calendar export schedules nothing for it. Dialling a smaller amount on purpose counts as a dose.
- **The amount degrades honestly.** The plan supplies it while the ladder has something left to say; otherwise the copy states it's a repeat of the last dose rather than implying a plan exists.

## Dose plans (#21)

- A plan is **transcription, never suggestion.** counta ships one preset per listed product — the manufacturer's published escalation, labelled with the document and revision it came from — and it is never applied automatically: the setup select defaults to "No plan". counta does not generate, rank, smooth or comment on a ladder, and never tells a user theirs differs from the preset. `spec/i18n_spec.rb` enforces the wording half of that mechanically, with a positive control.
- **Jurisdiction is declared on the page.** Plan features follow the current **Australian** product information, and the setup card says so. This is not decoration: the AU PI allows five days to catch up a missed dose and says re-initiation "should be considered", while the US label says two days and "reinitiate". One paraphrase cannot be true of both — so counta paraphrases neither, states the user's own gap in days, and links the document it is calibrated to.
- **Ladders are not required to ascend.** Both labels describe deliberate down-steps (lowering to the previous dose while symptoms settle; dropping from 2.4 mg to 1.7 mg for maintenance, re-escalating later). A step with no dose count is an open-ended hold, which covers "delay escalation" too. Any validation that steps must increase would be a bug, not a tightening.
- **Numbers stop at the step boundary — but only the plan's number.** "Doses left" on a planned pen is doses left *at this amount*, and the tile names the amount, because forecasting past a step change would mean guessing what the next strength's pen holds. Everything that is a question about the *pen* rather than the plan — the expiry projection, the running-low warnings — keeps counting the whole pen at the size actually dialled. Collapsing the two silently truncated the calendar and made a full pen claim it had nothing left; they are separate functions in `app.js` now, with the distinction written above them. *(This list named **the calendar export** too, until 2026-08-11. It no longer does — see the next bullet. Corrected in place rather than rewritten, per AGENTS.md §10 meta-rules 1–2.)*
- **The calendar export walks the ladder (#45, 2026-08-11).** The rule above was right that the plan's number must not leak into the pen's, and wrong about which question the calendar asks. Counting the whole pen *at the size actually dialled* assumes the user ignores their own plan: a Wegovy pen exported 37 reminders all reading "dial 8 clicks", when the ladder they had just transcribed changes the amount after four. Both failures — the truncation that fix was reacting to, and the flat repetition it produced — are avoided by walking the ladder against **this pen's** clicks-per-unit ratio and emitting one event per step. What made that safe was noticing the export never needed the thing #19 blocks: `calendarUid` is per-pen, so a series only ever describes the pen in front of the user, and the next pen mints its own. The same Wegovy pen now exports 4+4+4+1 = 13 doses and puts "buy more" 77 days out instead of 245. A step this pen cannot dial has no laddered answer, so the export falls back to the flat count rather than scheduling nothing.
- **Most people join partway up.** Someone transcribing a published escalation has usually been on it for weeks, so the card asks which amount they're taking now and how many they've already had at it — defaulting to "just starting", which costs a genuinely new user nothing. The other framing (what your *next* dose will be) was rejected: it makes the user work out whether they're due to step up, which is precisely the thing the ladder exists to work out for them. Answers from either side of a step boundary converge on the same position, and the app restates the result before saving, so the ±1 reading can't land anyone a dose out.
- **Prior doses belong to the plan, not to a pen.** They were often taken on a freebie starter pen, on tablets, or on a pen counta was never told about. Backdating them into some pen's dose log would record events that pen never saw, so they're a single count on the plan that travels with it onto every later pen — added once, never per pen. The plan's start date therefore means "when counta starts counting", not when the ramp began.
- **A plan is never offered between unlisted pens.** Every "Something else…" pen shares one product key, so donor matching on it would hand an unlisted insulin pen the milligram ladder from an unlisted GLP-1. Nothing records that two unlisted pens hold the same drug, so counta doesn't guess — the plan is transcribed again by hand.

## Tone

All copy descriptive, never prescriptive ("counter will show…", "you dialled…"), per the medical-device boundary noted in `data-privacy.md`. Footer disclaimer stays.
