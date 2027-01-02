// Client-generated ICS export (docs/data-privacy.md "Reminders"): a download,
// never a hosted subscription URL — the schedule must not pass through the
// server. Deterministic UIDs per pen so a re-export replaces cleanly.

import { t } from "i18n";
import { advance, stepHours } from "dosing_time";

function pad(n) { return String(n).padStart(2, "0"); }

function icsDate(d) {
  return `${d.getFullYear()}${pad(d.getMonth() + 1)}${pad(d.getDate())}`;
}

// Floating local time: no "Z", no TZID. A dose reminder set for 18:00 has to
// keep reading 18:00 across a DST transition, which a UTC instant would
// silently shift (AGENTS.md §9.6) and which most calendar clients render in
// the viewer's own zone anyway.
function icsDateTime(d) {
  return `${icsDate(d)}T${pad(d.getHours())}${pad(d.getMinutes())}${pad(d.getSeconds())}`;
}

function escapeText(s) {
  return String(s).replace(/\\/g, "\\\\").replace(/;/g, "\\;").replace(/,/g, "\\,").replace(/\n/g, "\\n");
}

// RFC 5545 §3.1: a content line holds at most 75 octets, and a longer one
// continues on the next line after a space. Octets, not characters: an em dash
// is three. Counted a code point at a time so that a fold never lands inside
// one, which would corrupt it for a reader that decodes before unfolding.
function fold(line) {
  const utf8 = new TextEncoder();
  let out = "", room = 75;
  for (const char of line) {
    const size = utf8.encode(char).length;
    if (size > room) {
      out += "\r\n ";
      room = 74; // the leading space counts
    }
    out += char;
    room -= size;
  }
  return out;
}

function rrule(freqDays, count) {
  return Number.isInteger(freqDays)
    ? `RRULE:FREQ=DAILY;INTERVAL=${freqDays};COUNT=${count}`
    : `RRULE:FREQ=HOURLY;INTERVAL=${stepHours(freqDays)};COUNT=${count}`;
}

// pen: decrypted pen data; penId: server row id, used only as a UID fallback
// for pens that predate calendarUid (see below). start: when the first dose
// falls (dosing_time.js#seriesStart).
//
// `series` is what the caller worked out should be scheduled, already in the
// order it happens:
//
//   { events:    [ { slot, doses, summary, at } ],   // slot names the UID
//     cancelled: [ slot, ... ] }                     // tombstones, see below
//
// `at` is only set on a dose that can't be reminded of at its place in the
// series, because that moment has passed.
//
// A pen with no plan passes one event on slot "dose"; a laddered one passes a
// "dose-s{n}" event per step it reaches (#45). This module does not know what a
// plan is — it lays out dates and writes RFC 5545 — so the ladder lives in
// plan.js#penDoseSegments and the copy in app.js, and neither leaks in here.
//
// Returns null if there is nothing left to schedule.
export function buildIcs(pen, penId, series, start) {
  const events = series?.events ?? [];
  const cancelled = series?.cancelled ?? [];
  const totalDoses = events.reduce((sum, e) => sum + e.doses, 0);
  // Nothing to say only when there is nothing to schedule AND nothing to
  // retire. A pen that has run out still owes the user an export: its old
  // reminders are still in the calendar telling them to inject, and a
  // cancellation-only file is the only thing that takes them back.
  if (totalDoses < 1 && !cancelled.length) return null;

  // DTSTAMP is a real UTC instant per RFC 5545 — building it from the local
  // calendar date and suffixing "Z" put it on the wrong day for anyone whose
  // local date differs from UTC's.
  const stamp = new Date().toISOString().replace(/[-:]|\.\d{3}/g, "");
  // calendarUid/calendarSequence live in the pen's own encrypted blob —
  // minted/incremented by the caller before this runs — rather than being
  // derived from the server row id, so a pen recreated from a preserved blob
  // keeps superseding its own old events instead of leaving them orphaned,
  // and every re-export carries a fresh SEQUENCE (RFC 5545 §3.8.7.4) so a
  // client isn't free to ignore the update. See #14 "Re-export shouldn't
  // duplicate". penId is only a fallback for pens saved before calendarUid
  // existed.
  const uidSuffix = pen.calendarUid || penId;
  const sequence = pen.calendarSequence || 0;
  const lines = [
    "BEGIN:VCALENDAR",
    "VERSION:2.0",
    "PRODID:-//counta.click//counta//EN",
    "CALSCALE:GREGORIAN",
    "METHOD:PUBLISH"
  ];

  // Every event's date is measured from the ORIGINAL anchor by a running dose
  // ordinal — the same figure the refill nudge below counts back from, so the
  // two cannot disagree about where the series ends. Both branches of `advance`
  // are exact integer field arithmetic (whole calendar days, or whole hours via
  // stepHours), which is what lets the ordinal be applied in one hop instead of
  // accumulated segment by segment.
  let ordinal = 0;
  const description = escapeText(t("ics.description"));

  for (const event of events) {
    const from = event.at ?? advance(start, ordinal, pen.freqDays);
    const to = new Date(from);
    // Field arithmetic, not `+5*60*1000`: adding an instant to a floating local
    // time re-crosses the §9.6 hazard the rest of this file avoids.
    to.setMinutes(to.getMinutes() + 5);

    // The wording must follow counter_style exactly as the in-app readout does
    // (docs/design-notes.md). Saying "counter set to N clicks" is dangerous on
    // a numeric pen where clicks != units: on a Tresiba U200 one click is 2 U,
    // so a 12 U dose is 6 clicks, and a user dialling until the window reads 6
    // would take half their dose. This text is read months later, in a
    // calendar, without the app open — it has to stand alone. The caller builds
    // it per event, because a laddered pen says something different each step.
    const summary = escapeText(event.summary);
    lines.push(
      "BEGIN:VEVENT",
      `UID:counta-${uidSuffix}-${event.slot}@counta.click`,
      `SEQUENCE:${sequence}`,
      `DTSTAMP:${stamp}`,
      `DTSTART:${icsDateTime(from)}`,
      `DTEND:${icsDateTime(to)}`
    );
    lines.push(rrule(pen.freqDays, event.doses));
    lines.push(
      `SUMMARY:${summary}`,
      `DESCRIPTION:${description}`,
      // Fires at event time. Some clients silently drop an alarm missing
      // ACTION or DESCRIPTION, so both are set explicitly rather than relying
      // on TRIGGER alone.
      "BEGIN:VALARM",
      "ACTION:DISPLAY",
      `DESCRIPTION:${summary}`,
      "TRIGGER:PT0M",
      "END:VALARM",
      "END:VEVENT"
    );
    ordinal += event.doses;
  }

  // Tombstones. Advancing a step stops emitting the step before it, which would
  // otherwise leave its occurrences sitting in the user's calendar forever.
  // STATUS:CANCELLED inside METHOD:PUBLISH rather than a METHOD:CANCEL message:
  // this is a downloaded file, not an iTIP exchange, and one file cannot carry
  // two METHODs. What makes a client honour it is the shared SEQUENCE above,
  // which is strictly higher than the export that created the event.
  for (const slot of cancelled) {
    lines.push(
      "BEGIN:VEVENT",
      `UID:counta-${uidSuffix}-${slot}@counta.click`,
      `SEQUENCE:${sequence}`,
      `DTSTAMP:${stamp}`,
      `DTSTART:${icsDateTime(start)}`,
      "STATUS:CANCELLED",
      "END:VEVENT"
    );
  }

  // "Buy more" lands ~2 doses before the pen stops being able to follow the
  // plan — which on a ladder is earlier than the barrel running dry, because
  // the last step it can fund usually leaves clicks stranded behind a dose it
  // can't afford. That is the right moment to nudge: you need the next pen
  // before the ladder stalls, not before the pen is empty. It's a nudge for the
  // week, not a moment, so it stays all-day.
  //
  // On a cancellation-only export it is withdrawn rather than moved: it was
  // published alongside the doses being retired, so leaving it live would keep
  // telling someone to restock for a schedule that no longer exists. Its
  // lifecycle stays here, with the event it belongs to, rather than in the
  // caller's slot bookkeeping — nothing else decides whether a refill exists.
  if (totalDoses > 0) {
    const refill = advance(start, Math.max(0, totalDoses - 2), pen.freqDays);
    lines.push(
      "BEGIN:VEVENT",
      `UID:counta-${uidSuffix}-refill@counta.click`,
      `SEQUENCE:${sequence}`,
      `DTSTAMP:${stamp}`,
      `DTSTART;VALUE=DATE:${icsDate(refill)}`,
      `SUMMARY:${escapeText(t("ics.refill", { name: pen.name }))}`,
      "END:VEVENT"
    );
  } else {
    lines.push(
      "BEGIN:VEVENT",
      `UID:counta-${uidSuffix}-refill@counta.click`,
      `SEQUENCE:${sequence}`,
      `DTSTAMP:${stamp}`,
      `DTSTART;VALUE=DATE:${icsDate(start)}`,
      "STATUS:CANCELLED",
      "END:VEVENT"
    );
  }
  lines.push("END:VCALENDAR");
  return lines.map(fold).join("\r\n") + "\r\n";
}
