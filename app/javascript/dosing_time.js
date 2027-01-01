import { daysBetween } from "plan";

// The "dosing time" proxy: when the user has never been asked what time they
// dose (asking would cost a screen — AGENTS.md §2's "trivially easy" rule),
// the moment they press an action that implies dosing (export today, and the
// #37 next-dose forecast tomorrow) stands in for it. Kept as its own function,
// not inlined into ics.js, so #37 calls this instead of re-deriving the same
// rounding rule a second time (see issue #14).
//
// Rounds to the NEAREST half hour: 17:47 -> 18:00, 17:44 -> 17:30. Ties round
// up (17:15 -> 17:30, 17:45 -> 18:00), matching the 17:47 -> 18:00 example in
// the issue. Operates on LOCAL wall-clock fields (getHours/getMinutes, not
// getTime()/UTC), so it rolls over hours/days the same way a person reading a
// clock would, and is agnostic to the surrounding date — see AGENTS.md §9.6:
// no UTC-instant arithmetic standing in for local wall-clock time.
export function roundToNearestHalfHour(date) {
  const rounded = new Date(date);
  rounded.setSeconds(0, 0);
  const minutes = rounded.getMinutes();
  const remainder = minutes % 30;
  rounded.setMinutes(remainder < 15 ? minutes - remainder : minutes - remainder + 30);
  return rounded;
}

const pad = n => String(n).padStart(2, "0");

// The rounded local wall-clock time as "HH:MM", for storing against a dose.
//
// A wall-clock string, deliberately, not an instant: "18:00" is what the
// person's routine is, and it stays 18:00 across a daylight-saving change and
// across a move to another timezone. An instant would silently become 17:00 or
// 19:00 (AGENTS.md §9.6), which is exactly the mistake #14 avoided in the ICS
// by using floating local time.
//
// Never rounded into tomorrow. A dose at 23:50 belongs to today's date, and
// "00:00" beside that date is 24 hours earlier: a daily pen would be due again
// ten minutes after the dose.
export function captureDosingTime(now) {
  const rounded = roundToNearestHalfHour(now);
  if (rounded.getDate() !== now.getDate()) return "23:30";
  return `${pad(rounded.getHours())}:${pad(rounded.getMinutes())}`;
}

// The most recent dose that actually carries a time, or null.
//
// Entries predate the field, and backdated ones never get one (a dose entered
// for last Tuesday was not taken at this moment), so the newest entry is often
// not the one to read. Sorted by date because doses are appended in entry
// order, not date order.
function lastTimedDose(entries) {
  return [ ...(entries ?? []) ].filter(entry => entry.time)
    .sort((a, b) => a.date.localeCompare(b.date)).at(-1) ?? null;
}

export function lastDoseTime(entries) {
  return lastTimedDose(entries)?.time ?? null;
}

// THE dosing time, for every surface that needs one — the on-screen forecast
// and the calendar export both call this, which is what #37 means by the two
// never disagreeing. Best available source first:
//
//   1. the time of the last dose that recorded one — an actual observation of
//      when this person doses;
//   2. otherwise the moment they are here now, rounded — the original #14
//      proxy, on the reasoning that people interact with counta around their
//      dosing routine.
//
// Callers choose which entries to offer (app.js#scheduleEntries), but the rule
// for turning them into a time lives only here.
export function dosingTime(entries, now) {
  return lastDoseTime(entries) ?? captureDosingTime(now);
}

/* ============ cadence ============ */

// Whole hours a fractional cadence recurs by. Rounded ONCE, here, and used both
// to write the RRULE and to step between segments — the two must be the same
// integer or they disagree about where a segment ends. Rounding the whole span
// instead (`round(doses * freqDays * 24)`) is the bug that hid here: at
// freqDays 1.1 the rule steps 26 h an occurrence, so two doses land 52 h apart,
// while the span rounds 52.8 to 53 and starts the next segment an hour late,
// compounding down the ladder. Floored at 1 because INTERVAL=0 is not a legal
// recurrence and would make the whole file unparseable.
export function stepHours(freqDays) {
  return Math.max(1, Math.round(freqDays * 24));
}

// The moment `doses` occurrences after `from` at the pen's frequency. Whole-day cadences step by calendar days so a 25-hour day still lands
// on the right date; fractional ones (3.5 = twice weekly) step the wall clock by
// hours, matching how a floating FREQ=HOURLY rule is read (AGENTS.md §9.6).
export function advance(from, doses, freqDays) {
  const d = new Date(from);
  if (Number.isInteger(freqDays)) d.setDate(d.getDate() + doses * freqDays);
  else d.setHours(d.getHours() + doses * stepHours(freqDays));
  return d;
}

// When the next dose falls due: the latest of `entries` plus one cadence, at the
// dosing time. Null when there is no dose to count from.
//
// THE next dose, for every surface that names one. The screen and the calendar
// export used to work it out separately, and disagreed twice over (#56): on a
// pen swapped in partway through a plan the calendar started today rather than
// a cadence after the last dose, and on a twice-weekly pen it rounded 3.5 days
// up to 4 before stepping by 84 hours.
//
// A fractional cadence moves the time as well as the day. 3.5 days after 08:00
// on Monday is 20:00 on Thursday, so a caller has to show the time that comes
// back, not the dosing time it started from.
//
// The latest by DATE: doses can be backdated, so the last one entered isn't
// always the last one taken.
export function nextDoseAt(entries, freqDays, now) {
  const last = (entries ?? []).map(entry => entry.date).sort().at(-1);
  if (!last) return null;
  const wholeDays = Number.isInteger(freqDays);
  let [ hour, minute ] = dosingTime(entries, now).split(":").map(Number);

  // The time may have been observed on an earlier dose than the last one. On a
  // fractional cadence the time of day moves with every dose, so carry it
  // forward: 08:00 on Monday makes Thursday's 20:00, and Monday's 08:00 again.
  const timed = lastTimedDose(entries);
  if (timed && !wholeDays) {
    const since = Math.round(daysBetween(timed.date, last) / freqDays);
    hour = (hour + since * stepHours(freqDays)) % 24;
  }

  // Built in one go from the fields of the date, never by stepping from the
  // dose itself: new Date("2026-03-01") would parse as UTC (AGENTS.md §9.6), and
  // a dose logged in the hour the clocks skip has no moment to step from.
  return new Date(
    +last.slice(0, 4), +last.slice(5, 7) - 1, +last.slice(8, 10) + (wholeDays ? freqDays : 0),
    hour + (wholeDays ? 0 : stepHours(freqDays)), minute
  );
}

// Where an exported series starts, and whether its first dose is late.
//
// It starts at the dose the screen is forecasting, from the same function, so
// the two cannot name different days or times (#37, #56). Two things move it:
//
// - With no dose to count from, or one that was due before today, it starts
//   today. Counting reminders off on missed dates would use up doses nobody
//   took, and on a ladder the next one to appear would name an amount this
//   person has not reached. Counting doses, not weeks, is what keeps a gap from
//   moving anyone up (docs/architecture.md decision 3).
// - If today's moment has already passed, its reminder would never be seen,
//   and would use up a dose the same way. `late` is the next half hour, for
//   that one dose. The rest of the series keeps its days and its time.
//   Unless that would be nearer to the next dose than to its own: then the
//   series starts at the next one. A daily pen due at 08:00 and exported late
//   in the evening gets one reminder in the morning, not two doses overnight.
//
// With nothing observed the time is the moment of export, rounded, which can be
// a few minutes ago. That is "now", not late.
export function seriesStart(entries, freqDays, now) {
  const today = new Date(now);
  today.setHours(0, 0, 0, 0);
  const due = nextDoseAt(entries, freqDays, now);
  let start = due;
  if (!due || due < today) {
    const [ hour, minute ] = due
      ? [ due.getHours(), due.getMinutes() ]
      : dosingTime(entries, now).split(":").map(Number);
    start = new Date(today);
    start.setHours(hour, minute);
  }

  const justNow = new Date(now);
  justNow.setMinutes(justNow.getMinutes() - (lastTimedDose(entries) ? 0 : 30));
  if (start >= justNow) return { start, late: null };
  const late = new Date(now);
  late.setMinutes(late.getMinutes() < 30 ? 30 : 60, 0, 0);
  const next = advance(start, 1, freqDays);
  return next - late < late - start ? { start: next, late: null } : { start, late };
}
