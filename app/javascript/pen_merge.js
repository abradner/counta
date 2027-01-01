// What a settings-form save may write over the pen as it is stored now (#48).
//
// The blob is saved whole, and another device may have saved since this form
// was opened. So the form never writes the pen it was opened on. It writes the
// stored one, with only the fields the person changed moved on top.
//
// Some of those fields can't be combined with anyone else's. If one device
// switches the pen to another product while a second corrects its click count,
// every automatic answer is a pen neither person described, and the result is a
// number someone doses by. Those saves are refused, and the person is told.

import { isNewerRevision } from "plan";

// What the pen is and how it doses.
const DOSING = [
  "productKey", "name", "counterStyle", "unit", "capUnits", "capMl", "totalClicks", "freqDays"
];
const FORM_FIELDS = [ ...DOSING, "strength", "decimals", "maxDialClicks", "common", "theme", "batch", "expiry" ];

// Copied from the product row by every form save, edited or not, so that a
// corrected row reaches pens that already exist. On an unlisted pen the second
// list is the person's own answers, so those move only when changed.
const FROM_ROW = [ "strength", "decimals", "maxDialClicks", "common", "theme" ];
const FROM_LISTED_ROW = [ "name", "counterStyle", "unit" ];

// Stored as a string or a number depending on which form control wrote it.
const NUMERIC = [ "capUnits", "capMl", "totalClicks", "freqDays" ];

export const same = (a, b) => JSON.stringify(a ?? null) === JSON.stringify(b ?? null);
const sameField = (field, a, b) =>
  same(a, b) || (NUMERIC.includes(field) && a != null && b != null && Number(a) === Number(b));
const differ = (fields, a, b) => fields.some(field => !sameField(field, a[field], b[field]));

export class ChangedElsewhereError extends Error {}

// The form fields the person changed. Both arguments are the form as read, not
// the stored pen: a value can differ from storage just by passing through a
// form control, and that must not count as an edit.
export function changedFields(opened, saved) {
  return FORM_FIELDS.filter(field => !same(opened[field], saved[field]));
}

// `stored` with a form edit applied and nothing else taken from the form.
//
//   from        the pen's data when the form was opened
//   form        the form's fields as saved
//   changed     which of them the person changed (changedFields)
//   plan        the form's plan, and planEdited, whether they changed it
//
// Throws ChangedElsewhereError when both sides changed what the pen is or how
// it doses. Two edits to the plan alone are the exception: `rev` exists to
// decide those, and the newer one wins (docs/data-privacy.md).
export function applyFormEdit(stored, { from, form, changed, plan, planEdited }) {
  // A change that is already stored is nobody's conflict. Both devices made the
  // same correction, or this is a second try after the first answer was lost.
  const alreadyStored = field => changed.includes(field) && sameField(field, stored[field], form[field]);
  const untouched = field => sameField(field, from[field], stored[field]);

  // On a listed pen the name, wording and unit come from the product row, and a
  // refreshed row is not a person's edit.
  const personal = from.productKey === "custom"
    ? DOSING : DOSING.filter(field => ![ ...FROM_LISTED_ROW, "capMl" ].includes(field));
  const theyChangedDosing = personal.some(field => !untouched(field) && !alreadyStored(field));
  const theyChangedPlan = !same(from.plan, stored.plan);
  const weChangedDosing = changed.some(field => DOSING.includes(field) && !alreadyStored(field));
  if ((weChangedDosing && (theyChangedDosing || theyChangedPlan)) || (planEdited && theyChangedDosing)) {
    throw new ChangedElsewhereError("both devices changed how this pen doses");
  }

  const result = { ...stored };
  const take = fields => fields.forEach(field => { result[field] = form[field]; });
  take(changed);

  // Nothing read off this form's product may reach a pen that is another one.
  // Nor may a row this tab loaded days ago undo a newer one: details the other
  // device has saved since the form was opened are left alone.
  if (result.productKey === form.productKey) {
    take(FROM_ROW.filter(untouched));
    if (form.productKey !== "custom") {
      take(FROM_LISTED_ROW.filter(untouched));
      if (sameField("capUnits", result.capUnits, form.capUnits)) take([ "capMl" ].filter(untouched));
    }
    // A pen saved before a field existed. The form showed a value for it, so
    // saving the form stores the value that was shown. Not for the two where
    // null is an answer: no volume given, and no dial limit known.
    take(FORM_FIELDS.filter(field => result[field] == null && ![ "capMl", "maxDialClicks" ].includes(field)));
  }

  // Known edge, chosen deliberately: removing a plan here while another device
  // edits it lets the edit win, because a removal has no rev to compare. That
  // errs toward keeping data the user typed, and removing again works.
  if (planEdited && !(theyChangedPlan && isNewerRevision(stored.plan, plan))) result.plan = plan;
  return result;
}

// Whether two copies of a pen disagree about what a click delivers, which makes
// a click count read off one of them wrong on the other.
export const scaleDiffers = (a, b) => differ([ "productKey", "unit", "capUnits", "totalClicks" ], a, b);
