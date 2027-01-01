# UI tour

What each screen is for, and what it looks like. Generated from the running
app rather than mocked, so these can't drift from what it renders:

```sh
SCREENSHOTS=1 mise exec -- bundle exec rspec spec/system/screenshots_spec.rb
```

Design rules behind these screens live in [`design-notes.md`](design-notes.md);
the reasoning behind the data model is in [`architecture.md`](architecture.md).

## First run

Signing up is a first-time flow, not just a passkey ceremony. The disclaimer
carries the descriptive-tool framing and a plain-language summary of the data
model *before* an account exists, because the recovery-kit warning that follows
only makes sense if you already know nobody can read or reset your data.

| Landing | Disclaimer | Recovery kit |
|---|---|---|
| ![Landing](screenshots/01-landing.png) | ![Disclaimer](screenshots/02-disclaimer.png) | ![Recovery kit](screenshots/03-recovery-kit.png) |

The kit is shown **once**. The file download is the primary action and the 24
words sit behind a toggle — the words are there for anyone who wants a paper
copy, but leading with them made the ceremony feel long, and a QR code was
dropped entirely because nothing consumes it (a phone camera just web-searches
the payload).

![Recovery kit words](screenshots/04-recovery-kit-words.png)

## Setting up a pen

A one-time flow. The pen graphic flips to its back, which *is* the mode
transition — the graphic is the constant anchor of the interface, not
decoration.

![Pen setup](screenshots/05-pen-setup.png)

Total clicks pre-fills from the product but stays overridable, because a pen
that isn't in the list still needs to be countable. An unlisted pen is also
asked whether its counter shows a readable number, since counta can't know —
and guessing wrong would tell someone to dial to a number their pen never
displays.

## Dose plan

Optional, and off by default. counta ships the manufacturer's published
escalation as a preset so it can be **transcribed accurately**, labelled with
the document and revision it came from — it never picks a ladder, never rates
one, and never says yours differs from the preset. The week headings on each
step are quoted from that document's own table rather than computed, so they
stay true even for someone who is weeks behind.

![Dose plan](screenshots/05b-dose-plan.png)

Hardly anyone transcribing an escalation is on week one — most people find
counta partway up the ramp. So the card asks where they are, defaulting to
"just starting" so a genuinely new user answers nothing extra. The question is
**which amount you're taking now** and **how many you've already had at it**,
both facts already known; asking what the *next* dose will be would make the
user work out whether they're due to step up, which is the thing counta is for.
Answering from either side of a step boundary gives the same result, so the
off-by-one reading of the question can't land someone a dose out — and the app
says the answer back before anything is saved.

Those earlier doses often happened on a starter pen, on tablets, or on a pen
counta never saw, so they're kept with the **plan**, not written into any pen's
dose log. The start date accordingly means "when counta starts counting", not
when the journey began.

![Joining a plan partway](screenshots/05c-dose-plan-partway.png)

The page states which jurisdiction the feature follows. That isn't decoration:
the Australian product information allows five days to catch up a missed dose
and says re-initiation "should be considered", while the US label says two days
and "reinitiate". No single paraphrase is true of both, so counta writes
neither — it reports your own gap in days and links the document.

Writing a ladder step by step isn't built yet, and the hint says so rather than
leaving an editable-looking control that isn't.

## Daily use

The dose screen leads with **clicks**, the thing you do to the pen, with the
derived milligrams underneath. This pen is `progress`-style, so the copy says
the window shows no number rather than implying a reading it can't give. It
opens at the last dose logged on this pen, and the doses tile names the amount
it is counting.

With a plan, the dial opens already set to the plan's next dose, a caption
under the readout says which step that is, and the doses tile counts doses at
the step's amount, because counta stops forecasting at a step boundary rather than guessing what the next strength's pen holds.

Once there's a dose to count forward from, two more lines appear: when the next
one falls due, and what it will be. The day is the last dose plus the pen's
cadence; the amount comes from the plan when there is one, and otherwise says
plainly that it's a repeat of last time rather than implying a schedule nobody
set up.

The **time** is the same proxy the calendar uses, and both read it from one
function so they can't name different times. Pressing "Dose now" is someone
dosing as they press it, so that moment — rounded to the half hour — is kept
with the dose and read back here. Before counta has seen a dose it guesses from
the clock and says that's what it's doing. Backdated doses record no time: a
dose entered for last Tuesday wasn't taken at this moment, and the calendar
sets real reminders from this.

![Next-dose forecast](screenshots/06b-next-dose-forecast.png)

| Dose screen | Confirm | Calendar export |
|---|---|---|
| ![Dose screen](screenshots/06-dose-screen.png) | ![Confirm](screenshots/07-confirm-dose.png) | ![Calendar export](screenshots/08-calendar-export.png)|

The calendar dialog is explicit that your calendar provider ends up holding the
schedule — a real tradeoff, and the user's to make, so it's stated rather than
buried.

## More than one medication

The header chip is the pen switcher and the way to add another pen. This one is
an insulin pen with a `numeric` counter, so its copy reads "counter will show"
— compare with the Wegovy screen above.

![Second pen](screenshots/09-second-pen-insulin.png)

## Account and data

One panel: passkeys, archived pens, and delete-everything. Adding a passkey
only works while unlocked, because the data key has to be in memory to wrap for
the new credential.

![Account panel](screenshots/10-account-panel.png)

## Desktop

Same screens, wider layout.

![Desktop](screenshots/11-desktop.png)
