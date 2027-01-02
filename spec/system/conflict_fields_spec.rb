# What survives when two devices save the same pen at once (#48). The dose
# history has always been merged; these are the other fields in the blob. The
# server holds ciphertext, so a value lost here cannot be recovered.
#
# In every spec "the other device" writes through the real API, which leaves
# this tab's copy out of date, and this tab then saves into a real 409.
require "rails_helper"

RSpec.describe "Two devices saving the same pen", type: :system do
  before do
    load Rails.root.join("db/seeds.rb")
    visit "/"
    add_virtual_authenticator
    sign_up_through_first_run
  end

  let(:preset) { "Novo Nordisk published escalation (TGA product information, revised 22 Jun 2026)" }

  def save_wegovy
    select "Wegovy 2.4 mg (4 doses · 9.6 mg · 3 mL)", from: "f-product"
    save_pen(batch: "MINE01", expiry: "2099-06")
  end

  def save_planned_wegovy
    select "Wegovy 2.4 mg (4 doses · 9.6 mg · 3 mL)", from: "f-product"
    select preset, from: "f-plan"
    save_pen(batch: "MINE01", expiry: "2099-06")
  end

  def save_custom_pen
    select "Something else…", from: "f-product"
    fill_in "f-name", with: "Mine"
    fill_in "f-cap-units", with: "10"
    fill_in "f-clicks", with: "100"
    save_pen(batch: "MINE01", expiry: "2099-06")
  end

  # Another device changes some fields. The write goes to the server only.
  def other_device_sets(fields)
    page.evaluate_async_script(<<~JS, fields.to_json)
      (async () => {
        const [row] = await window.countaTest.rows();
        const data = await window.countaTest.decryptRow(row);
        await window.countaTest.writeRow(row, { ...data, ...JSON.parse(arguments[0]) });
      })().then(arguments[1])
    JS
  end

  # What a device holding this product would have written.
  def product(id)
    p = Product.find(id)
    { productKey: p.id, name: p.name, strength: p.strength, unit: p.unit, decimals: p.decimals,
      counterStyle: p.counter_style, capUnits: p.capacity_units.to_f, capMl: p.capacity_ml.to_f,
      totalClicks: p.total_clicks, maxDialClicks: p.max_dial_clicks, common: p.common_doses, theme: p.theme }
  end

  def stored
    page.evaluate_async_script(<<~JS)
      window.countaTest.rows()
        .then(rows => window.countaTest.decryptRow(rows[0])).then(arguments[0]);
    JS
  end

  # The pen as this tab holds it, which is what its next save starts from.
  def in_this_tab = page.evaluate_script("window.countaTest.penData()")

  def open_form
    click_button "Edit this pen’s data"
    expect(page).to have_css("#setup-card:not([hidden])")
  end

  def edit_pen
    open_form
    yield
    click_button "Save pen"
    expect(page).to have_css("#dose-card:not([hidden])", wait: 15)
  end

  # Saves the form and expects it to be refused, leaving it open on the pen as
  # the other device left it.
  def edit_refused
    open_form
    yield
    message = accept_alert { click_button "Save pen" }
    expect(message).to include("changed on another device", "nothing from this form has been saved")
    expect(page).to have_css("#setup-card:not([hidden])")
  end

  def press_dose
    click_button "Dose now"
    within("#confirm-dlg") { click_button "Yes, I dosed" }
  end

  def export
    page.evaluate_async_script(
      "window.countaTest.icsPreview().then(arguments[0], e => arguments[0]('failed: ' + e.message))"
    )
  end

  def cancelled(ics)
    ics.scan(/UID:counta-[^\r]*?-(dose[^@]*)@counta\.click\r\n(?:[^\r]+\r\n){3}STATUS:CANCELLED/).flatten
  end

  # Holds or fails this tab's own saves, by number, so that a spec can choose
  # the order two of them overlap in. `hold` stops a request before it is sent,
  # `delay` stops its answer on the way back, and release(name) lets it go.
  # `lose` lets the server act on it and then drops the connection, for that one
  # answer; `offline` does the same and leaves it down. `late` drops the
  # connection first, and the server acts on the save once it is released.
  def control_saves(rules)
    page.execute_script(<<~JS, rules.to_json)
      const rules = JSON.parse(arguments[0]), real = window.fetch, gates = {};
      const gate = name => (gates[name] ??= Promise.withResolvers());
      window.releaseSave = name => gate(name).resolve();
      window.saves = [];
      window.fetch = async (url, init) => {
        if (window.offline) throw new TypeError("Failed to fetch");
        if (init?.method !== "PUT" || window.actingAsOtherDevice) return real(url, init);
        const save = { answered: false };
        const rule = rules[window.saves.push(save)] ?? {};
        if (rule.late) {
          gate(rule.late).promise.then(() => real(url, { ...init, signal: undefined })).then(() => { save.answered = true; });
          throw new TypeError("Failed to fetch");
        }
        if (rule.hold) {
          const givenUp = new Promise((_, fail) =>
            init.signal?.addEventListener("abort", () => fail(init.signal.reason)));
          await Promise.race([ gate(rule.hold).promise, givenUp ]);
        }
        const answer = rule.fail ? new Response("{}", { status: 500 }) : await real(url, init);
        save.answered = true;
        if (rule.offline) window.offline = true;
        if (rule.lose || rule.offline) throw new TypeError("Failed to fetch");
        if (rule.delay) await gate(rule.delay).promise;
        return answer;
      };
    JS
  end

  def wait_until_sent(number)
    Timeout.timeout(10) { sleep 0.05 until page.evaluate_script("window.saves.length") >= number }
  end

  def release(name) = page.execute_script("window.releaseSave(arguments[0])", name)

  def wait_for_save(number)
    Timeout.timeout(10) { sleep 0.05 until page.evaluate_script("!!window.saves[#{number - 1}]?.answered") }
  end

  def reopen
    visit "/"
    click_button "Unlock with passkey"
    expect(page).to have_css("#dose-card:not([hidden])", wait: 15)
  end

  describe "when this tab logs a dose" do
    it "keeps the batch, expiry and cadence the other device corrected" do
      save_wegovy
      other_device_sets(batch: "THEIRS", expiry: "2098-01", freqDays: 14)
      log_dose

      expect(stored).to include("batch" => "THEIRS", "expiry" => "2098-01", "freqDays" => 14)
      expect(stored["history"].length).to eq(1) # and the dose itself landed
      # This tab adopts them too, or its next save would undo them.
      expect(in_this_tab).to include("batch" => "THEIRS", "expiry" => "2098-01", "freqDays" => 14)
    end

    it "keeps an unlisted pen's name, counter wording and capacity" do
      save_custom_pen
      other_device_sets(name: "Theirs", counterStyle: "numeric", capUnits: 20, totalClicks: 200)
      log_dose

      expect(stored).to include("name" => "Theirs", "counterStyle" => "numeric",
                                "capUnits" => 20, "totalClicks" => 200)
    end

    it "keeps a field this version of counta has never heard of" do
      save_wegovy
      other_device_sets(addedByANewerVersion: { "kept" => true })
      log_dose

      expect(stored["addedByANewerVersion"]).to eq("kept" => true)
    end

    it "shows the pen as the other device left it" do
      save_wegovy
      other_device_sets(common: [ 1, 2 ], expiry: "2020-01")
      log_dose

      expect(all("#chips button").map(&:text)).to eq([ "1 mg", "2 mg" ])
      expect(find("#warnings").text).to include("This pen expired")
    end

    # 20 clicks is 20 U on a Fiasp and 40 U on a Tresiba U200.
    it "starts the dial again, and says so, when a click has come to mean another amount" do
      select "Fiasp 100 U/mL (3 mL · 300 U)", from: "f-product"
      save_pen(expiry: "2099-06")
      fill_in "f-dose", with: "20"
      find("#f-dose").native.send_keys(:tab)
      expect(find("#readout-sub").text).to eq("counter will show 20")
      other_device_sets(product("tresiba"))
      message = accept_alert { press_dose }

      expect(message).to include("Your dose of 20 clicks is recorded", "changed on another device")
      expect(stored["history"].map { |h| h.slice("clicks", "units") }).to eq([ { "clicks" => 20, "units" => 20 } ])
      expect(find("#readout-sub").text).to eq("counter will show 10") # the smallest, not 40
      expect(export).to include("dial 5 clicks")
    end

    # A listed pen's dial limit and wording come from its product row, so a
    # device that saved after the row was corrected has the right ones.
    it "keeps product details the other device refreshed" do
      save_wegovy
      other_device_sets(maxDialClicks: 60, counterStyle: "numeric", common: [ 9 ])
      log_dose

      expect(stored).to include("maxDialClicks" => 60, "counterStyle" => "numeric", "common" => [ 9 ])
    end
  end

  describe "when this tab saves the settings form" do
    it "writes only what was changed in the form" do
      save_wegovy
      other_device_sets(batch: "THEIRS", freqDays: 14)
      edit_pen { set_expiry("2097-03") }

      expect(stored).to include("batch" => "THEIRS", "freqDays" => 14, "expiry" => "2097-03")
    end

    it "lets the later save win a field both devices changed, and nothing else" do
      save_wegovy
      other_device_sets(batch: "THEIRS", expiry: "2098-01")
      edit_pen { fill_in "f-batch", with: "MINE02" }

      expect(stored).to include("batch" => "MINE02", "expiry" => "2098-01")
    end

    it "puts a batch number on the pen even if it has become another product" do
      save_wegovy
      other_device_sets(product("tresiba").merge(freqDays: 1))
      edit_pen { fill_in "f-batch", with: "MINE02" }

      expect(stored).to include("batch" => "MINE02", "name" => "Tresiba", "unit" => "U", "decimals" => 0,
                                "capUnits" => 600, "totalClicks" => 300, "maxDialClicks" => 80,
                                "counterStyle" => "numeric", "freqDays" => 1)
    end

    it "doesn't put back product details the other device refreshed" do
      save_wegovy
      other_device_sets(totalClicks: 300, maxDialClicks: 75, counterStyle: "numeric")
      edit_pen { fill_in "f-batch", with: "MINE02" }

      expect(stored).to include("batch" => "MINE02", "totalClicks" => 300, "maxDialClicks" => 75,
                                "counterStyle" => "numeric")
    end

    it "doesn't put this form's volume beside the other device's capacity" do
      save_wegovy
      other_device_sets(capUnits: 4.8, capMl: nil)
      edit_pen { fill_in "f-batch", with: "MINE02" }

      expect(stored).to include("batch" => "MINE02", "capUnits" => 4.8, "capMl" => nil)
    end

    # Together these say what a click delivers and how often. Whatever mixture
    # of the two edits was stored, it would be one nobody entered.
    describe "after both devices changed how the pen doses" do
      it "refuses a click count when the other device changed the capacity" do
        save_custom_pen # 10 mg over 100 clicks
        other_device_sets(capUnits: 20, totalClicks: 200)
        theirs = stored
        edit_refused { fill_in "f-clicks", with: "50" }

        expect(stored).to eq(theirs)
        # Filled in again with the pen as it is, ready for the change to be redone.
        expect(find("#f-clicks").value).to eq("200")
        fill_in "f-clicks", with: "150"
        click_button "Save pen"
        expect(page).to have_css("#dose-card:not([hidden])", wait: 15)
        expect(stored).to include("capUnits" => 20, "totalClicks" => 150)
      end

      it "refuses a click count when an unlisted pen became another medicine" do
        save_custom_pen
        other_device_sets(name: "Insulin", unit: "U", counterStyle: "numeric")
        theirs = stored
        edit_refused { fill_in "f-clicks", with: "50" }

        expect(stored).to eq(theirs)
      end

      it "refuses a cadence chosen for a different product" do
        save_wegovy
        other_device_sets(product("tresiba").merge(freqDays: 1))
        theirs = stored
        edit_refused { find("#f-freq option[value='14']").select_option }

        expect(stored).to eq(theirs)
      end

      it "refuses a dose plan chosen for a different product" do
        save_wegovy
        other_device_sets(product("fiasp").merge(freqDays: 1))
        theirs = stored
        edit_refused { select preset, from: "f-plan" }

        expect(stored).to eq(theirs)
        expect(stored["plan"]).to be_nil
      end

      it "refuses a product change when the other device added a dose plan" do
        save_wegovy
        other_device_sets(plan: { id: "theirs", rev: 1, label: "Theirs", startedOn: "2026-01-01",
                                  priorDoses: 0, steps: [ { units: 0.5, doses: nil } ] })
        theirs = stored
        edit_refused { select "Fiasp 100 U/mL (3 mL · 300 U)", from: "f-product" }

        expect(stored).to eq(theirs)
      end

      it "does not mistake a refreshed product row for somebody's edit" do
        save_wegovy
        other_device_sets(counterStyle: "numeric", name: "Wegovy FlexTouch", batch: "THEIRS")
        edit_pen { find("#f-freq option[value='14']").select_option }

        expect(stored).to include("freqDays" => 14, "batch" => "THEIRS")
      end

      it "has nothing to refuse when both devices made the same change" do
        save_wegovy
        other_device_sets(freqDays: 14, batch: "THEIRS")
        edit_pen { find("#f-freq option[value='14']").select_option }

        expect(stored).to include("freqDays" => 14, "batch" => "THEIRS")
      end

      it "does not mistake the same capacity stored as text for a change" do
        save_wegovy
        other_device_sets(capUnits: "9.6")
        reopen
        other_device_sets(capUnits: 9.6, batch: "THEIRS")
        edit_pen { find("#f-freq option[value='14']").select_option }

        expect(stored).to include("freqDays" => 14, "batch" => "THEIRS")
      end
    end

    it "removes a plan even though the other device logged a dose meanwhile" do
      save_planned_wegovy
      page.evaluate_async_script("window.countaTest.simulateOtherDevice('2026-12-01').then(arguments[0])")
      edit_pen { select "No plan — same dose each time", from: "f-plan" }

      expect(stored["plan"]).to be_nil
      expect(stored["history"].length).to eq(1)
    end

    it "does not bring back a plan the other device removed" do
      save_planned_wegovy
      other_device_sets(plan: nil)
      edit_pen { fill_in "f-batch", with: "MINE02" }

      expect(stored).to include("batch" => "MINE02", "plan" => nil)
    end
  end

  describe "when nobody else saved" do
    # The form only writes what was changed in it, with two exceptions that an
    # ordinary save has to go on carrying.
    it "still brings a corrected product row to an existing pen" do
      save_wegovy
      other_device_sets(counterStyle: "numeric", maxDialClicks: 9) # as if the row said so then
      reopen
      edit_pen { fill_in "f-batch", with: "MINE02" }

      expect(stored).to include("counterStyle" => "progress", "maxDialClicks" => 74)
    end

    it "stores the counter wording the form showed for a pen that had none" do
      save_custom_pen
      other_device_sets(counterStyle: nil)
      reopen
      edit_pen { fill_in "f-batch", with: "MINE02" }

      expect(stored).to include("counterStyle" => "progress")
    end
  end

  describe "when this tab exports the calendar" do
    it "publishes the cadence the other device corrected" do
      save_wegovy
      log_dose
      other_device_sets(freqDays: 14)

      expect(export).to include("RRULE:FREQ=DAILY;INTERVAL=14;")
    end

    # The dial was set against the old capacity, so whatever it is worth now is
    # not an amount this person chose. They get to see it before it is published.
    it "publishes nothing when a click has come to mean a different amount" do
      save_wegovy
      log_dose
      3.times { find("#plus").click } # 11 clicks, 0.36 mg
      other_device_sets(capUnits: 4.8)
      theirs = stored
      message = accept_alert do
        click_button "Add dose reminders to calendar"
        find("#ics-yes").click
      end

      expect(message).to include("changed on another device", "hasn’t made a calendar file")
      expect(stored).to eq(theirs)
      # Back to the start, since the last dose was logged at the old capacity too.
      expect(find("#readout-big").text).to eq("15 clicks")
      expect(find("#readout-sub").text).to include("0.24 mg")
      expect(export).to include("dial 15 clicks (≈ 0.24 mg)") # having looked
    end

    it "counts from a dose the other device logged" do
      save_wegovy
      page.evaluate_async_script("window.countaTest.simulateOtherDevice('2099-01-15').then(arguments[0])")

      expect(export).to match(/-dose@counta\.click\r\n(?:[^\r]+\r\n){2}DTSTART:20990122T/)
    end

    it "keeps the amount dialled when a click is still worth the same" do
      save_wegovy
      other_device_sets(capUnits: "9.6")
      reopen
      log_dose
      3.times { find("#plus").click }
      other_device_sets(capUnits: 9.6, batch: "THEIRS") # text before, a number now

      expect(export).to include("dial 11 clicks")
    end

    it "doesn't schedule what the other device's doses left behind as a dose" do
      save_wegovy
      fill_in "f-dose", with: "2.4"
      find("#f-dose").native.send_keys(:tab)
      other_device_sets(history: [ { id: "a", date: "2026-01-10", clicks: 260, units: 8.43 } ]) # 36 left

      expect(export).to be_nil
      expect(stored["calendarSequence"]).to eq(0)
    end

    it "stays within a dial limit the other device brought" do
      save_custom_pen # no limit known
      fill_in "f-dose", with: "9"
      find("#f-dose").native.send_keys(:tab) # 90 clicks
      other_device_sets(maxDialClicks: 40)

      expect(export).to include("dial 40 clicks")
    end

    # A reminder is taken back only by a cancellation naming its UID, so the
    # list of what is live has to come from whoever exported last.
    it "cancels what the other device published and this tab never knew about" do
      save_wegovy
      log_dose
      other_device_sets(calendarUid: "shared-uid", calendarSequence: 3, calendarSlots: %w[dose-s0 dose-s1])
      ics = export

      expect(ics).to include("UID:counta-shared-uid-dose-s0@counta.click", "SEQUENCE:4")
      expect(cancelled(ics)).to match_array(%w[dose-s0 dose-s1])
      expect(stored["calendarSlots"]).to eq([ "dose" ])
    end

    it "also takes back what this tab published, in case it went to another calendar" do
      save_wegovy
      other_device_sets(calendarUid: "shared-uid", calendarSequence: 1, calendarSlots: %w[dose-s0])
      reopen
      other_device_sets(calendarSequence: 2, calendarSlots: %w[dose])

      expect(cancelled(export)).to eq(%w[dose-s0])
      expect(cancelled(export)).to eq([]) # once
    end

    it "publishes nothing when the save fails, and cancels nothing it never published" do
      save_planned_wegovy
      other_device_sets(plan: nil)
      control_saves(2 => { fail: true })
      expect(export).to start_with("failed")

      expect(cancelled(export)).to eq([])
    end

    it "publishes nothing when the pen changes again during the retry" do
      save_wegovy
      log_dose
      other_device_sets(freqDays: 14)
      control_saves(2 => { hold: "retry" })
      page.execute_script("window.exported = window.countaTest.icsPreview().catch(e => 'failed: ' + e.message)")
      wait_until_sent(2) # refused once, and about to try again
      page.execute_script("window.actingAsOtherDevice = true")
      other_device_sets(freqDays: 1)
      page.execute_script("window.actingAsOtherDevice = false")
      release("retry")

      expect(page.evaluate_async_script("window.exported.then(arguments[0])")).to eq("failed: API 409: request failed")
      expect(stored).to include("freqDays" => 1, "calendarSequence" => 0)
    end

    # The same number of clicks, and of units, of a different medicine.
    it "publishes nothing when the pen has become another medicine" do
      select "Fiasp 100 U/mL (3 mL · 300 U)", from: "f-product"
      save_pen(expiry: "2099-06")
      other_device_sets(product("novorapid"))

      expect(export).to start_with("failed")
    end

    # Unlisted pens all have the same product, so only the name tells them apart.
    it "publishes nothing when an unlisted pen has been given another name" do
      save_custom_pen
      other_device_sets(name: "Something else")
      theirs = stored
      message = accept_alert do
        click_button "Add dose reminders to calendar"
        find("#ics-yes").click
      end

      expect(message).to include("changed on another device", "hasn’t made a calendar file")
      expect(stored).to eq(theirs)
      expect(export).to include("Something else") # having looked
    end

    it "publishes nothing when another pen was opened before the file was built" do
      save_wegovy
      select "＋ Add a pen", from: "chip"
      select "Fiasp 100 U/mL (3 mL · 300 U)", from: "f-product"
      save_pen(expiry: "2099-06")
      control_saves(1 => { hold: "dose" })
      press_dose
      page.execute_script("window.exported = window.countaTest.icsPreview().catch(e => 'failed: ' + e.message)")
      find("#chip").find(:option, text: /Wegovy/).select_option
      release("dose")

      expect(page.evaluate_async_script("window.exported.then(arguments[0])")).to start_with("failed: another pen")
    end

    it "shows the pen the file was made from" do
      save_wegovy
      log_dose
      page.evaluate_async_script("window.countaTest.simulateOtherDevice('2026-12-01').then(arguments[0])")
      click_button "Add dose reminders to calendar"
      find("#ics-yes").click

      expect(find("#stats")).to have_text((296 - 16).to_s, wait: 10)
      expect(stored["calendarSequence"]).to eq(1)
    end

    # A plan that arrives with the merge was not there when the button was
    # pressed, and its step can't be found without the unreadable pen's doses.
    it "won't schedule a plan that arrives while a pen is unreadable" do
      save_wegovy
      select "＋ Add a pen", from: "chip"
      select "Fiasp 100 U/mL (3 mL · 300 U)", from: "f-product"
      save_pen(expiry: "2099-06")
      fiasp = Pen.order(:created_at).last
      fiasp.update_columns(blob: fiasp.blob.reverse)
      reopen
      other_device_sets(plan: { id: "theirs", rev: 1, label: "Theirs", startedOn: "2026-01-01",
                                priorDoses: 0, steps: [ { units: 0.25, doses: 4 } ] })
      message = accept_alert do
        click_button "Add dose reminders to calendar"
        find("#ics-yes").click
      end

      expect(message).to include("can’t tell which step of your plan")
      expect(stored["calendarSequence"]).to eq(0)
    end
  end

  # The server acts on a save and the connection drops before it can say so. The
  # tab looks at what is stored rather than guess.
  describe "when the answer to a save is lost" do
    it "sees that the dose was recorded, and records it once" do
      save_wegovy
      control_saves(1 => { lose: true })
      log_dose

      expect(find("#sr-live", visible: :all).text(:all)).to start_with("Dose recorded: 8 clicks.")
      expect(find("#stats").text).to include((296 - 8).to_s)
      expect(stored["history"].length).to eq(1)
      log_dose # the same amount again straight away is another dose
      expect(stored["history"].length).to eq(2)
    end

    it "says the dose was not recorded only when it wasn't" do
      save_wegovy
      control_saves(1 => { fail: true })
      message = accept_alert { press_dose }

      expect(message).to include("your dose of 8 clicks", "hasn’t been recorded")
      expect(stored["history"]).to eq([])
    end

    it "says it can't tell when it can't look either" do
      save_wegovy
      control_saves(1 => { offline: true })
      message = accept_alert { press_dose }
      page.execute_script("window.offline = false")

      expect(message).to include("can’t tell whether that was saved", "before you enter it again")
      expect(stored["history"].length).to eq(1) # it had been, this time
    end

    # The connection drops, the tab looks, and only then does the save arrive.
    it "says it can't tell when the save may still be on its way" do
      save_wegovy
      control_saves(1 => { late: "dose" })
      message = accept_alert { press_dose }
      expect(message).to include("can’t tell whether that was saved")

      release("dose")
      wait_for_save(1)
      expect(stored["history"].length).to eq(1)
    end

    it "sees that a form was saved" do
      save_wegovy
      control_saves(1 => { lose: true })
      edit_pen do
        find("#f-freq option[value='14']").select_option
        select preset, from: "f-plan"
      end

      expect(stored).to include("freqDays" => 14)
      expect(stored["plan"]["rev"]).to eq(1)
    end

    it "sees whether an archive was saved" do
      save_wegovy
      control_saves(1 => { lose: true }, 2 => { fail: true })
      open_form
      click_button "Archive this pen"
      expect(page).to have_css("#archived-note:not([hidden])", wait: 10)
      expect(Pen.sole.archived_at).to be_present

      accept_alert { click_button "Unarchive this pen" }
      expect(page).to have_css("#archived-note:not([hidden])")
    end

    # Nothing was downloaded, so the calendar still holds the old series even
    # though the stored pen says otherwise.
    it "still takes back the reminders an export was replacing" do
      save_wegovy
      expect(export).to include("-dose@counta.click")
      edit_pen { select preset, from: "f-plan" }
      control_saves(1 => { lose: true })
      expect(export).to start_with("failed")

      expect(cancelled(export)).to eq([ "dose" ])
    end

    # The other device's change moves the dial, and the dose was five clicks
    # whatever they are worth now.
    it "keeps the dose that was taken on the dial when the pen changed as well" do
      save_custom_pen # 5 clicks is 0.5 mg
      click_button "clicks"
      fill_in "f-dose", with: "5"
      find("#f-dose").native.send_keys(:tab)
      other_device_sets(capUnits: 20)
      control_saves(2 => { fail: true })
      message = accept_alert { press_dose }

      expect(message).to include("5 clicks", "changed on another device")
      expect(find("#readout-big").text).to eq("5 clicks")
    end

    # Told to trust the dial, the person would record 74.
    it "doesn't claim the dial shows a dose the pen can no longer be set to" do
      select "Fiasp 100 U/mL (3 mL · 300 U)", from: "f-product"
      save_pen(expiry: "2099-06")
      fill_in "f-dose", with: "80"
      find("#f-dose").native.send_keys(:tab)
      other_device_sets(product("wegovy24"))
      control_saves(2 => { fail: true })
      message = accept_alert { press_dose }

      expect(find("#readout-big").text).to eq("74 clicks")
      expect(message).to include("your dose of 80 clicks", "can’t be set to 80 clicks")
      expect(message).not_to include("still shows")
    end

    # "Please try again" would put the dose on the pen that is open now.
    it "names the pen when another one has been opened since" do
      save_wegovy
      select "＋ Add a pen", from: "chip"
      select "Fiasp 100 U/mL (3 mL · 300 U)", from: "f-product"
      save_pen(expiry: "2099-06")
      find("#chip").find(:option, text: /Wegovy/).select_option
      control_saves(1 => { hold: "dose", fail: true })
      press_dose
      find("#chip").find(:option, text: /Fiasp/).select_option
      message = accept_alert { release("dose") }

      expect(message).to include("your dose of 8 clicks", "Wegovy", "hasn’t been recorded", "Open that pen")
      expect(message).not_to include("dial")
      expect(find("#readout-sub").text).to eq("counter will show 2") # the Fiasp, untouched
    end

    it "says so as well when the other device's doses leave too little" do
      save_wegovy
      fill_in "f-dose", with: "2.4"
      find("#f-dose").native.send_keys(:tab)
      other_device_sets(history: [ { id: "a", date: "2026-01-10", clicks: 260, units: 8.43 } ]) # 36 left
      control_saves(2 => { fail: true })

      expect(accept_alert { press_dose }).to include("can’t be set to 74 clicks")
    end
  end

  # Two saves from one tab can overlap: a dose still on its way when the form is
  # saved. Each has to be built on the other, not beside it.
  describe "when two saves from this tab overlap" do
    it "keeps a form edit made while a dose was being merged" do
      save_wegovy
      other_device_sets(freqDays: 14)
      control_saves(1 => { delay: "dose" })
      press_dose
      wait_for_save(1)
      open_form
      fill_in "f-batch", with: "MINE02"
      click_button "Save pen"
      release("dose")
      expect(page).to have_css("#dose-card:not([hidden])", wait: 15)

      expect(stored).to include("batch" => "MINE02", "freqDays" => 14)
      expect(stored["history"].length).to eq(1)
    end

    it "keeps a form edit saved while a dose was failing" do
      save_wegovy
      other_device_sets(expiry: "2098-01")
      control_saves(2 => { hold: "dose", fail: true })
      press_dose
      wait_for_save(1)
      open_form
      fill_in "f-batch", with: "MINE02"
      click_button "Save pen"
      accept_alert { release("dose") }
      expect(page).to have_css("#dose-card:not([hidden])", wait: 15)
      expect(stored).to include("batch" => "MINE02", "expiry" => "2098-01")

      log_dose # built on the edit, not on the pen from before it
      expect(stored).to include("batch" => "MINE02", "expiry" => "2098-01")
      expect(stored["history"].length).to eq(1)
    end

    it "keeps a plan that arrived while the form was open" do
      save_wegovy
      other_device_sets(plan: { id: "theirs", rev: 1, label: "Theirs", startedOn: "2026-01-01",
                                priorDoses: 0, steps: [ { units: 0.5, doses: nil } ] })
      control_saves(1 => { delay: "dose" })
      press_dose
      wait_for_save(1)
      open_form
      release("dose")
      wait_for_save(2)
      fill_in "f-batch", with: "MINE02"
      click_button "Save pen"
      expect(page).to have_css("#dose-card:not([hidden])", wait: 15)

      expect(stored["plan"]).to include("label" => "Theirs")
      expect(stored["batch"]).to eq("MINE02")
    end

    # A screen reader user has only the announcement to go by.
    it "announces a dose with its own pen's count when another pen is open by then" do
      save_wegovy
      select "＋ Add a pen", from: "chip"
      select "Fiasp 100 U/mL (3 mL · 300 U)", from: "f-product"
      save_pen(expiry: "2099-06")
      find("#chip").find(:option, text: /Wegovy/).select_option
      control_saves(1 => { hold: "dose" })
      press_dose
      find("#chip").find(:option, text: /Fiasp/).select_option
      release("dose")

      expect(find("#sr-live", visible: :all)).to have_text("Dose recorded: 8 clicks. 288 clicks remain.", wait: 10)
      expect(find("#chip")).to have_css("option", text: /Wegovy.*97%/)
      expect(find("#readout-sub").text).to eq("counter will show 2")
    end

    it "saves the form once however often the button is pressed" do
      save_wegovy
      control_saves(1 => { hold: "form" })
      open_form
      find("#f-freq option[value='14']").select_option
      2.times { click_button "Save pen" }
      release("form")
      expect(page).to have_css("#dose-card:not([hidden])", wait: 15)

      expect(stored["freqDays"]).to eq(14)
      expect(page.evaluate_script("window.saves.length")).to eq(1)
    end

    describe "with a form on its way for each of two pens" do
      before do
        save_wegovy
        select "＋ Add a pen", from: "chip"
        select "Something else…", from: "f-product"
        fill_in "f-name", with: "Second"
        fill_in "f-cap-units", with: "10"
        fill_in "f-clicks", with: "100"
        save_pen(expiry: "2099-06")
        find("#chip").find(:option, text: /Wegovy/).select_option
        control_saves(1 => { hold: "first" })
        open_form
        fill_in "f-batch", with: "MINE02"
        click_button "Save pen"
        wait_until_sent(1)
        find("#chip").find(:option, text: /Second/).select_option
        open_form
        fill_in "f-cap-units", with: "20"
      end

      def second_pen = page.evaluate_async_script("window.countaTest.decryptRowAt(1).then(arguments[0])")

      it "saves the second without waiting for the first" do
        click_button "Save pen"
        expect(page).to have_css("#dose-card:not([hidden])", wait: 15)

        expect(second_pen["capUnits"]).to eq(20)
        release("first")
        wait_for_save(1)
        expect(stored["batch"]).to eq("MINE02")
      end

      it "leaves the second form open, as typed, when the first lands" do
        release("first")
        expect(find("#sr-live", visible: :all)).to have_text("Pen saved", wait: 10)

        expect(find("#f-cap-units").value).to eq("20")
        click_button "Save pen"
        expect(page).to have_css("#dose-card:not([hidden])", wait: 15)
        expect(second_pen["capUnits"]).to eq(20)
      end
    end

    # Cancel goes back to the dose screen while the save is still on its way.
    it "redraws the dose screen when a cancelled form turns out to be saved" do
      save_custom_pen # 8 clicks is 0.8 mg
      control_saves(1 => { hold: "form" })
      open_form
      fill_in "f-cap-units", with: "20"
      click_button "Save pen"
      wait_until_sent(1)
      click_button "Cancel"
      expect(find("#readout-sub").text).to include("0.8 mg")
      release("form")

      expect(find("#readout-sub")).to have_text("1.6 mg", wait: 10)
    end

    it "starts the dial again when that save changed what a click delivers" do
      save_custom_pen
      click_button "clicks"
      fill_in "f-dose", with: "30"
      find("#f-dose").native.send_keys(:tab)
      control_saves(1 => { hold: "form" })
      open_form
      fill_in "f-cap-units", with: "20"
      click_button "Save pen"
      wait_until_sent(1)
      click_button "Cancel"
      fill_in "f-dose", with: "30" # 3 mg, until the save lands
      find("#f-dose").native.send_keys(:tab)
      release("form")

      expect(find("#readout-big")).to have_text("8 clicks", wait: 10)
    end

    it "doesn't leave a dose waiting behind a save that never ends" do
      save_wegovy
      page.execute_script("const real = AbortSignal.timeout; AbortSignal.timeout = () => real.call(AbortSignal, 500)")
      control_saves(1 => { hold: "never" })
      open_form
      fill_in "f-batch", with: "MINE02"
      # It may still arrive, so nobody gets to say it wasn't stored.
      expect(accept_alert { click_button "Save pen" }).to include("can’t tell whether that was saved")
      click_button "Cancel"
      log_dose

      expect(stored["history"].length).to eq(1)
    end

    # The fourth dose of a step is on its way when the next one is confirmed.
    # Its arrival moves the dial on to the next step's amount.
    it "records the dose the dialog asked about, not where the dial went" do
      save_wegovy
      other_device_sets(plan: { id: "plan", rev: 1, label: "Plan", startedOn: "2020-01-01", priorDoses: 3,
                                steps: [ { units: 0.25, doses: 4 }, { units: 0.5, doses: 4 } ] })
      reopen
      control_saves(1 => { hold: "fourth" })
      press_dose
      click_button "Dose now"
      expect(find("#confirm-clicks").text).to eq("8 clicks")
      release("fourth")
      expect(find("#readout-big", visible: :all)).to have_text("15 clicks", wait: 10)
      within("#confirm-dlg") { click_button "Yes, I dosed" }
      wait_for_save(2)

      expect(stored["history"].map { |h| h["clicks"] }).to eq([ 8, 8 ])
    end

    it "cancels the old schedule when a dose was saved during the export" do
      save_wegovy
      expect(export).to include("-dose@counta.click")
      edit_pen { select preset, from: "f-plan" }
      control_saves(1 => { hold: "export" })
      page.execute_script("window.exported = window.countaTest.icsPreview()")
      press_dose
      release("export")
      ics = page.evaluate_async_script("window.exported.then(arguments[0])")

      expect(cancelled(ics)).to eq([ "dose" ])
      expect(page).to have_css("#history li strong", wait: 10)
      expect(stored["history"].length).to eq(1)
    end
  end

  it "leaves a stored pen it cannot make sense of alone" do
    save_wegovy
    other_device_sets(history: nil)
    theirs = Pen.sole.blob
    accept_alert { press_dose }

    expect(Pen.sole.blob).to eq(theirs)
  end

  # After a failed save the tab has to hold what the server holds. An older pen
  # under the newer version stamp would be written by the next save unopposed.
  it "is left with the stored pen, and without the dose, when the retry fails" do
    save_wegovy
    log_dose
    other_device_sets(batch: "THEIRS", freqDays: 14, addedByANewerVersion: 1)
    control_saves(2 => { fail: true })
    accept_alert { press_dose }

    expect(in_this_tab).to eq(stored)
    expect(stored["history"].length).to eq(1)
  end
end
