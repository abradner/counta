# The numbers the dose screen gives about a pen with no plan: how many doses
# are left (#39), and how many fit before it expires (#40).
require "rails_helper"

RSpec.describe "Dose counts on an unplanned pen", type: :system do
  before do
    load Rails.root.join("db/seeds.rb")
    visit "/"
    add_virtual_authenticator
    sign_up_through_first_run
    select "Wegovy 2.4 mg (4 doses · 9.6 mg · 3 mL)", from: "f-product"
  end

  def reopen
    visit "/"
    click_button "Unlock with passkey"
    expect(page).to have_css("#dose-card:not([hidden])", wait: 15)
  end

  def dose_on(date, clicks)
    page.evaluate_async_script(<<~JS, date, clicks)
      window.countaTest.appendDoseTo(0, arguments[0], arguments[1]).then(arguments[2]);
    JS
  end

  def doses_tile
    [ find("#stats .stat:nth-child(2) .v").text, find("#stats .stat:nth-child(2) .k").text ]
  end

  describe "doses left (#39)" do
    # 296 clicks for 9.6 mg, so a 2.4 mg dose is 74 clicks and the pen holds
    # four. The smallest common dose is 8 clicks, and it holds 37 of those.
    it "opens at the last dose taken, not at the smallest common dose" do
      save_pen(expiry: "2099-06")
      dose_on("2026-01-10", 74)
      reopen

      expect(find("#readout-big").text).to eq("74 clicks")
      expect(doses_tile).to eq([ "3", "doses at 2.4 mg" ])
    end

    it "takes the latest dose by date, not the last one entered" do
      save_pen(expiry: "2099-06")
      dose_on("2026-02-10", 74)
      dose_on("2026-01-10", 8) # entered afterwards, taken before
      reopen

      expect(find("#readout-big").text).to eq("74 clicks")
    end

    # A new pen has nothing honest to start from, so the tile has to say which
    # amount its number belongs to.
    it "names the amount the count is for when no dose has been logged yet" do
      save_pen(expiry: "2099-06")
      expect(doses_tile).to eq([ "37", "doses at 0.26 mg" ])

      fill_in "f-dose", with: "2.4"
      find("#f-dose").native.send_keys(:tab)
      expect(doses_tile).to eq([ "4", "doses at 2.4 mg" ])
    end

    it "does not call a part dose the last full dose" do
      save_pen(expiry: "2099-06")
      dose_on("2026-01-10", 200)
      dose_on("2026-01-17", 74) # 22 clicks left: less than one 74-click dose
      reopen

      expect(find("#readout-big").text).to eq("22 clicks")
      expect(doses_tile).to eq([ "0", "doses at 2.4 mg" ])
      expect(find("#warnings").text).to include("Not enough left in this pen for a full dose")
      expect(find("#warnings").text).not_to include("last full dose")
    end

    it "still calls the last full dose the last full dose" do
      save_pen(expiry: "2099-06")
      dose_on("2026-01-10", 148)
      dose_on("2026-01-17", 74) # exactly one 74-click dose left
      reopen

      expect(find("#warnings").text).to include("this is the last full dose")
    end
  end

  describe "when the amount counted on has changed" do
    # 40 clicks on a Fiasp pen is 40 U, and what this person took. On a Tresiba
    # U200 the same clicks are 80 U.
    it "doesn't carry a click count over when the product is corrected" do
      select "Fiasp 100 U/mL (3 mL · 300 U)", from: "f-product"
      save_pen(expiry: "2099-06")
      dose_on("2026-01-10", 40)
      reopen
      expect(find("#readout-sub").text).to eq("counter will show 40") # it was used before
      expect(find("#forecast-amount").text).to include("40 clicks")

      click_button "Edit this pen’s data"
      select "Tresiba 200 U/mL (3 mL · 600 U)", from: "f-product"
      save_pen(expiry: "2099-06")
      expect(find("#readout-sub").text).to eq("counter will show 10")
      expect(page).to have_css("#forecast-amount", visible: :hidden) # nor say "same as last time"
    end

    it "notices that even for the smallest dose there is" do
      select "Fiasp 100 U/mL (3 mL · 300 U)", from: "f-product"
      save_pen(expiry: "2099-06")
      dose_on("2026-01-10", 1) # 1 U, and 2 U on the Tresiba
      reopen
      click_button "Edit this pen’s data"
      select "Tresiba 200 U/mL (3 mL · 600 U)", from: "f-product"
      save_pen(expiry: "2099-06")

      expect(find("#readout-sub").text).to eq("counter will show 10")
    end

    # 74 clicks goes from 2.4 mg to 2.37 mg. Falling back to the smallest dose
    # over that would bring back the count this fixed.
    it "keeps the dose through a small correction to the click total" do
      save_pen(expiry: "2099-06")
      dose_on("2026-01-10", 74)
      reopen
      click_button "Edit this pen’s data"
      fill_in "f-clicks", with: "300"
      save_pen(expiry: "2099-06")

      expect(find("#readout-big").text).to eq("74 clicks")
      expect(doses_tile.first).to eq("3")
    end

    it "doesn't take the amount from a dose on another pen" do
      save_pen(expiry: "2099-06")
      dose_on("2026-01-10", 74)
      reopen
      select "＋ Add a pen", from: "chip"
      select "Wegovy 2.4 mg (4 doses · 9.6 mg · 3 mL)", from: "f-product"
      save_pen(expiry: "2099-06")

      expect(find("#readout-big").text).to eq("8 clicks")
    end

    it "calls a smaller dose dialled on purpose the last one, not a part of one" do
      save_pen(expiry: "2099-06")
      dose_on("2026-01-10", 162)
      dose_on("2026-01-17", 74) # 60 clicks left
      reopen
      expect(find("#warnings").text).to include("Not enough left in this pen for a full dose")

      # Asking for more than is left is not the same as choosing less.
      click_button "2.4 mg"
      expect(find("#readout-big").text).to eq("60 clicks")
      expect(find("#warnings").text).to include("Not enough left in this pen for a full dose")

      click_button "1.7 mg" # 52 clicks
      expect(doses_tile).to eq([ "1", "doses at 1.69 mg" ])
      expect(find("#warnings").text).to include("this is the last full dose")
    end

    it "puts no reminder in the calendar for what is only the end of a pen" do
      save_pen(expiry: "2099-06")
      dose_on("2026-01-10", 162)
      dose_on("2026-01-17", 74)
      reopen

      message = accept_alert do
        click_button "Add dose reminders to calendar"
        find("#ics-yes").click
      end
      expect(message).to eq("There are no doses left in this pen to schedule.")
    end
  end

  it "takes back published reminders once only the end of a pen is left" do
    save_pen(expiry: "2099-06")
    dose_on("2026-01-10", 74)
    reopen
    export = -> { page.evaluate_async_script("window.countaTest.icsPreview().then(arguments[0])") }
    expect(export.call).to include("RRULE")
    dose_on("2026-01-17", 162) # 60 clicks left
    reopen
    click_button "2.4 mg"

    expect(export.call).to include("STATUS:CANCELLED")
    expect(export.call).to be_nil # and there is nothing more to say
  end

  describe "on a pen with a plan" do
    def plan_with(steps)
      page.evaluate_async_script(<<~JS, steps.to_json)
        (async () => {
          const [row] = await window.countaTest.rows();
          const data = await window.countaTest.decryptRow(row);
          data.plan = { id: "plan", rev: 1, label: "Plan", startedOn: "2026-01-01", priorDoses: 0,
                        steps: JSON.parse(arguments[0]) };
          await window.countaTest.writeRow(row, data);
        })().then(arguments[1])
      JS
    end

    it "agrees with itself when less than the plan's dose is left" do
      save_pen(expiry: "2099-06")
      plan_with([ { units: 2.4, doses: nil } ])
      dose_on("2026-01-10", 200)
      dose_on("2026-01-17", 74) # 22 clicks left
      reopen

      expect(doses_tile).to eq([ "0", "doses at 2.4 mg" ])
      expect(find("#warnings").text).to include("Not enough left in this pen for a full dose")
    end

    it "still exports the plan's doses while the dial asks for more than is left" do
      save_pen(expiry: "2099-06")
      plan_with([ { units: 0.25, doses: nil } ])
      dose_on("2026-01-10", 236) # 60 clicks left, and the plan's dose is 8
      reopen
      click_button "2.4 mg"
      ics = page.evaluate_async_script("window.countaTest.icsPreview().then(arguments[0])")

      expect(ics).to include("dial 8 clicks", "COUNT=7")
    end

    it "stays on the final amount when a finished plan has no dose logged here" do
      save_pen(expiry: "2099-06")
      page.evaluate_async_script(<<~JS)
        (async () => {
          const [row] = await window.countaTest.rows();
          const data = await window.countaTest.decryptRow(row);
          data.plan = { id: "plan", rev: 1, label: "Plan", startedOn: "2026-01-01", priorDoses: 4,
                        steps: [ { units: 2.4, doses: 4 } ] };
          await window.countaTest.writeRow(row, data);
        })().then(arguments[0])
      JS
      reopen

      expect(find("#readout-big").text).to eq("74 clicks")
    end

    it "goes back to the last dose and the pen's own count once the plan is finished" do
      save_pen(expiry: "2099-06")
      plan_with([ { units: 2.4, doses: 1 } ])
      dose_on("2026-01-10", 74)
      dose_on("2026-01-17", 15) # after the plan ran out, a different amount
      reopen

      expect(find("#plan-line").text).to include("every step recorded")
      expect(find("#forecast-amount").text).to include("Same as your last dose, that’s 15 clicks")
      expect(find("#readout-big").text).to eq("15 clicks")
      expect(doses_tile).to eq([ "13", "doses at 0.49 mg" ]) # 207 clicks left
    end
  end

  describe "doses before expiry (#40)" do
    # Pins the page's clock to a local wall-clock moment in a real zone. Only
    # a bare `new Date()` and Date.now() are pinned; every other construction
    # is the real thing, so the zone's own transitions apply.
    def open_at(zone, year, month, day)
      cdp("Emulation.setTimezoneOverride", timezoneId: zone)
      cdp("Page.addScriptToEvaluateOnNewDocument", source: <<~JS)
        (() => {
          const Real = Date;
          const now = new Real(#{year}, #{month - 1}, #{day}, 9, 0, 0).getTime();
          window.Date = class extends Real {
            constructor(...args) { args.length ? super(...args) : super(now); }
            static now() { return now; }
          };
        })();
      JS
      reopen
      # The pin is the whole premise: prove it took before trusting a count.
      expect(find("#f-date").value).to eq(format("%04d-%02d-%02d", year, month, day))
    end

    # 3 to 31 October 2026 is 28 days: four weekly doses. Sydney's clocks go
    # forward on the 4th, so the same span is an hour short of 28 x 24.
    it "counts calendar days across a daylight saving change" do
      save_pen(expiry: "2026-10")
      open_at("Australia/Sydney", 2026, 10, 3)
      offsets = page.evaluate_script(
        "[new Date(2026, 9, 3).getTimezoneOffset(), new Date(2026, 9, 31).getTimezoneOffset()]"
      )
      expect(offsets).to eq([ -600, -660 ]) # the span really does cross it

      expect(find("#warnings").text).to include("only about 4 more doses fit before this pen expires")
    end

    it "doesn't count a dose that falls after the pen expires" do
      save_pen(expiry: "2026-10")
      open_at("Australia/Sydney", 2026, 10, 5) # 26 days: three weeks and a bit

      expect(find("#warnings").text).to include("only about 3 more doses fit before this pen expires")
    end

    it "gives the same count where the clocks do not change" do
      save_pen(expiry: "2026-10")
      open_at("Australia/Brisbane", 2026, 10, 3)

      expect(find("#warnings").text).to include("only about 4 more doses fit before this pen expires")
    end
  end
end
