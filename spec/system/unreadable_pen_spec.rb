# One pen that can't be opened must not take the others with it (#9). It used
# to fail the whole sign-in, with a message blaming the passkey.
require "rails_helper"

RSpec.describe "A pen that can't be opened", type: :system do
  before do
    load Rails.root.join("db/seeds.rb")
    visit "/"
    add_virtual_authenticator
    sign_up_through_first_run
    select "Fiasp 100 U/mL (3 mL · 300 U)", from: "f-product"
    save_pen(batch: "FIA1", expiry: "2099-06")
  end

  let(:wegovy) { "Wegovy 2.4 mg (4 doses · 9.6 mg · 3 mL)" }
  let(:preset) { "Novo Nordisk published escalation (TGA product information, revised 22 Jun 2026)" }

  def add_wegovy(plan: nil)
    select "＋ Add a pen", from: "chip"
    select wegovy, from: "f-product"
    select plan, from: "f-plan" if plan
    save_pen(batch: "WEG1", expiry: "2099-06")
  end

  # Damages the ciphertext of one pen, so that its authentication tag fails.
  def damage(pen)
    blob = pen.blob.dup
    at = blob.length / 2
    blob[at] = blob[at] == "A" ? "B" : "A"
    pen.update_columns(blob: blob)
    blob
  end

  def unlock
    visit "/"
    click_button "Unlock with passkey"
  end

  it "opens the others, says so, and leaves the damaged one alone" do
    add_wegovy
    fiasp = Pen.order(:created_at).first
    damaged = damage(fiasp)
    unlock

    expect(page).to have_css("#dose-card:not([hidden])", wait: 15)
    expect(find("#chip")).to have_css("option", text: /Wegovy/)
    expect(find("#chip")).to have_no_css("option", text: /Fiasp/)
    expect(find("#unreadable-pens").text).to include(
      "counta couldn’t open 1 of your pens", "counta hasn’t changed or deleted it", "aren’t counted", "dates and the amounts"
    )

    log_dose # the app is usable, not just visible
    expect(fiasp.reload.blob).to eq(damaged)
  end

  it "says nothing when every pen opens" do
    add_wegovy
    unlock

    expect(page).to have_css("#dose-card:not([hidden])", wait: 15)
    expect(page).to have_css("#unreadable-pens", visible: :hidden)
  end

  it "does not pass for an account with no pens when none can be opened" do
    damage(Pen.sole)
    unlock

    expect(page).to have_css("#setup-card:not([hidden])", wait: 15)
    expect(find("#unreadable-pens").text).to include("counta couldn’t open 1 of your pens")
    expect(Pen.count).to eq(1)
  end

  it "treats a pen that decrypts to something else the same way" do
    page.evaluate_async_script("window.countaTest.encryptProbe('not a pen').then(arguments[0])")
    unlock

    expect(page).to have_css("#dose-card:not([hidden])", wait: 15)
    expect(find("#unreadable-pens").text).to include("counta couldn’t open 1 of your pens")
  end

  {
    "a dose with no date" => { history: [ { clicks: 8 } ] },
    "a dose with no clicks" => { history: [ { date: "2026-01-10" } ] },
    "no list of common doses" => { common: nil }
  }.each do |fault, fields|
    it "treats a pen with #{fault} the same way" do
      page.evaluate_async_script(<<~JS, fields.to_json)
        (async () => {
          const [row] = await window.countaTest.rows();
          const data = await window.countaTest.decryptRow(row);
          await window.countaTest.writeRow(row, { ...data, ...JSON.parse(arguments[0]) });
        })().then(arguments[1])
      JS
      unlock

      expect(page).to have_css("#setup-card:not([hidden])", wait: 15)
      expect(find("#unreadable-pens").text).to include("counta couldn’t open 1 of your pens")
    end
  end

  # Otherwise an unreadable archived pen leaves "No archived pens" standing.
  it "says so beside the archived list too, and not once signed out" do
    add_wegovy
    damage(Pen.order(:created_at).first)
    unlock
    expect(page).to have_css("#dose-card:not([hidden])", wait: 15)
    find("#account-btn").click
    expect(find("#archived-list")).to have_text("No archived pens")
    expect(find("#unreadable-pens").text).to include("counta couldn’t open 1 of your pens")

    click_button "Sign out"
    expect(page).to have_button("Create account", wait: 10)
    expect(page).to have_css("#unreadable-pens", visible: :hidden)
  end

  # Signing out and in again on the same page, with the settings form left open.
  it "can't be reached through a form that was open on it" do
    fiasp = Pen.sole
    click_button "Edit this pen’s data"
    find("#account-btn").click
    click_button "Sign out"
    damaged = damage(fiasp)
    click_button "Sign in with passkey"
    expect(page).to have_css("#setup-card:not([hidden])", wait: 15)
    expect(page).to have_css("#unreadable-pens:not([hidden])")

    expect(page).to have_css("#trash-pen-edit", visible: :hidden)
    select wegovy, from: "f-product"
    save_pen(batch: "WEG1", expiry: "2099-06")
    expect(fiasp.reload.blob).to eq(damaged)
    expect(Pen.count).to eq(2)
  end

  it "stops saying so once the pen opens again" do
    add_wegovy
    fiasp = Pen.order(:created_at).first
    good = fiasp.blob
    damage(fiasp)
    unlock
    expect(page).to have_css("#unreadable-pens:not([hidden])", wait: 15)
    fiasp.update_columns(blob: good)
    find("#account-btn").click
    click_button "Sign out"
    click_button "Sign in with passkey" # the same page, never reloaded

    expect(page).to have_css("#dose-card:not([hidden])", wait: 15)
    expect(page).to have_css("#unreadable-pens", visible: :hidden)
  end

  # A plan counts doses across every pen that carried it. With one of them
  # missing the count is short, and the calendar would go on naming the wrong
  # step's amount for months after the warning here was read.
  describe "the calendar export" do
    def export
      click_button "Add dose reminders to calendar"
      find("#ics-yes").click
    end

    def stored(index)
      page.evaluate_async_script(<<~JS, index)
        (async () => {
          const rows = await window.countaTest.rows();
          return window.countaTest.decryptRow(rows[arguments[0]]);
        })().then(arguments[1])
      JS
    end

    it "is refused on a plan whose doses may be miscounted" do
      add_wegovy(plan: preset)
      damage(Pen.order(:created_at).first)
      unlock
      expect(page).to have_css("#plan-block:not([hidden])", wait: 15)

      expect(accept_alert { export }).to include("can’t tell which step of your plan")
      expect(stored(1)["calendarSequence"]).to eq(0)
    end

    it "still works on a pen without a plan" do
      add_wegovy
      damage(Pen.order(:created_at).first)
      unlock
      expect(page).to have_css("#dose-card:not([hidden])", wait: 15)
      export

      Timeout.timeout(10) { sleep 0.1 until stored(1)["calendarSequence"] == 1 }
    end

    # Its reminders are still telling someone to inject, and nothing in a file
    # that only takes them back can name a wrong amount.
    it "can still withdraw an empty pen's reminders" do
      add_wegovy(plan: preset)
      export
      Timeout.timeout(10) { sleep 0.1 until stored(1)["calendarSequence"] == 1 }
      4.times do |n|
        page.evaluate_async_script(
          "window.countaTest.appendDoseTo(1, arguments[0], 74).then(arguments[1])", "2026-01-1#{n}"
        )
      end
      damage(Pen.order(:created_at).first)
      unlock
      expect(page).to have_css("#dose-card:not([hidden])", wait: 15)
      export

      Timeout.timeout(10) { sleep 0.1 until stored(1)["calendarSequence"] == 2 }
      expect(stored(1)["calendarSlots"]).to eq([])
    end
  end

  # 1 mg over 300 clicks is 0.0033 mg a click, which two decimal places show as
  # nothing at all.
  it "shows a real but tiny dose as more than zero" do
    select "＋ Add a pen", from: "chip"
    select "Something else…", from: "f-product"
    fill_in "f-cap-units", with: "1"
    fill_in "f-clicks", with: "300"
    save_pen(expiry: "2099-06")
    click_button "clicks"
    fill_in "f-dose", with: "1"
    find("#f-dose").native.send_keys(:tab)

    expect(find("#readout-big").text).to eq("1 click")
    expect(find("#readout-sub").text).to include("≈ 0.0033 mg")
  end
end
