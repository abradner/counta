# The next dose has one date and one time, whichever surface says it (#56).
# Each of these reads the forecast off the screen and the first reminder out of
# the exported file and compares the two, as well as checking the value.
require "rails_helper"

RSpec.describe "The calendar and the screen", type: :system do
  before do
    load Rails.root.join("db/seeds.rb")
    visit "/"
    add_virtual_authenticator
    sign_up_through_first_run
    select wegovy, from: "f-product"
  end

  let(:wegovy) { "Wegovy 2.4 mg (4 doses · 9.6 mg · 3 mL)" }
  let(:preset) { "Novo Nordisk published escalation (TGA product information, revised 22 Jun 2026)" }

  def browser_today
    Date.parse(page.evaluate_script("new Date().toLocaleDateString('en-CA')"))
  end

  def dosed(date, time:, clicks: 8)
    page.evaluate_async_script(<<~JS, date.iso8601, time, clicks)
      (async () => {
        const [row] = await window.countaTest.rows();
        const data = await window.countaTest.decryptRow(row);
        data.history.push({ id: crypto.randomUUID(), date: arguments[0], time: arguments[1],
                            clicks: arguments[2], units: 0.26 });
        await window.countaTest.writeRow(row, data);
      })().then(arguments[3])
    JS
    visit "/"
    click_button "Unlock with passkey"
    expect(page).to have_css("#dose-card:not([hidden])", wait: 15)
  end

  def on_screen
    "#{find("#forecast-due .forecast-date")[:datetime]} #{find("#forecast-due .forecast-time")[:datetime]}"
  end

  # At this moment, or as if pressed at a given time today.
  def export(at: nil)
    now = at && page.evaluate_script("new Date().setHours(#{at.tr(":", ",")}, 0, 0)")
    page.evaluate_async_script("window.countaTest.icsPreview(arguments[0]).then(arguments[1])", now)
  end

  # The first live dose event, as "YYYY-MM-DD HH:MM".
  def first_reminder(ics = export)
    ics[/-dose(?:-s\d|-late)?@counta\.click\r\n(?:[^\r]+\r\n){2}DTSTART:(\d{8}T\d{4})/, 1]
      .then { |at| DateTime.parse(at).strftime("%F %H:%M") }
  end

  it "count forward from the same dose on a pen swapped in partway through a plan" do
    select preset, from: "f-plan"
    page.execute_script(
      "document.getElementById('f-plan-start').value = arguments[0];" \
      "document.getElementById('f-plan-start').dispatchEvent(new Event('change', { bubbles: true }))",
      (browser_today - 30).iso8601
    )
    save_pen(batch: "PENA", expiry: "2099-06")
    last = browser_today - 2
    dosed(last, time: "18:00")
    click_button "Edit this pen’s data"
    click_button "Archive this pen"
    expect(page).to have_css("#archived-note:not([hidden])", wait: 10)
    select "＋ Add a pen", from: "chip"
    select wegovy, from: "f-product"
    select "Continue “Novo Nordisk published escalation” from your other pen", from: "f-plan"
    save_pen(batch: "PENB", expiry: "2099-06")

    expect(on_screen).to eq("#{last + 7} 18:00")
    expect(first_reminder).to eq(on_screen)
  end

  # Yesterday's dose came before the plan, so it isn't one of the plan's, and it
  # isn't on the new pen either. It was still taken yesterday.
  it "remember a dose from before the plan, on the pen before this one" do
    save_pen(batch: "PENA", expiry: "2099-06")
    last = browser_today - 1
    dosed(last, time: "18:00")
    click_button "Edit this pen’s data"
    select preset, from: "f-plan"
    select "I’m taking 1 mg now", from: "f-plan-progress"
    fill_in "f-plan-prior", with: 2
    click_button "Save pen"
    expect(page).to have_css("#dose-card:not([hidden])", wait: 15)
    click_button "Edit this pen’s data"
    click_button "Archive this pen"
    expect(page).to have_css("#archived-note:not([hidden])", wait: 10)
    select "＋ Add a pen", from: "chip"
    select wegovy, from: "f-product"
    select "Continue “Novo Nordisk published escalation” from your other pen", from: "f-plan"
    save_pen(batch: "PENB", expiry: "2099-06")

    expect(on_screen).to eq("#{last + 7} 18:00")
    expect(first_reminder).to eq(on_screen)
  end

  # 3.5 days after 08:00 is 20:00 on the third day, not 08:00 on the fourth.
  it "put a twice-weekly pen's next dose three and a half days on" do
    select "Twice a week", from: "f-freq"
    save_pen(expiry: "2099-06")
    last = browser_today - 1
    dosed(last, time: "08:00")

    expect(first_reminder).to eq("#{last + 3} 20:00")
    expect(on_screen).to eq(first_reminder)
  end

  it "roll a twice-weekly evening dose over midnight" do
    select "Twice a week", from: "f-freq"
    save_pen(expiry: "2099-06")
    last = browser_today - 1
    dosed(last, time: "18:00")

    expect(first_reminder).to eq("#{last + 4} 06:00")
    expect(on_screen).to eq(first_reminder)
  end

  # Someone joining a plan partway up starts it today, so the dose they logged
  # yesterday is not one of the plan's. It was still a dose: starting the
  # calendar today would put a reminder on the day after it.
  it "count from this pen's own last dose when the plan has none of its own yet" do
    save_pen(expiry: "2099-06")
    last = browser_today - 1
    dosed(last, time: "18:00")
    click_button "Edit this pen’s data"
    select preset, from: "f-plan"
    select "I’m taking 1 mg now", from: "f-plan-progress"
    fill_in "f-plan-prior", with: 2
    click_button "Save pen"
    expect(page).to have_css("#dose-card:not([hidden])", wait: 15)

    expect(first_reminder).to eq("#{last + 7} 18:00")
    expect(on_screen).to eq(first_reminder)
  end

  # Each occurrence of each dose event, as [day, clicks].
  def reminders(ics = export)
    ics.scan(/-dose(?:-s\d|-late)?@counta\.click\r\n(?:[^\r]+\r\n){2}DTSTART:(\d{8}).*?INTERVAL=(\d+);COUNT=(\d+).*?dial (\d+) click/m)
      .flat_map { |from, every, count, clicks| count.to_i.times.map { |n| [ Date.parse(from) + n * every.to_i, clicks.to_i ] } }
      .sort
  end

  # The ladder moves up with doses taken. A series that began on the missed
  # dates would spend its first step on days already gone, and the next
  # reminder anyone saw would name the amount after it.
  it "don't step anyone up a plan for doses they missed" do
    select preset, from: "f-plan"
    page.execute_script(
      "document.getElementById('f-plan-start').value = arguments[0];" \
      "document.getElementById('f-plan-start').dispatchEvent(new Event('change', { bubbles: true }))",
      (browser_today - 90).iso8601
    )
    save_pen(expiry: "2099-06")
    [ 50, 43, 36 ].each { |ago| dosed(browser_today - ago, time: "18:00") }

    expect(find("#forecast-amount").text).to include("8 clicks")
    expect(reminders.first(2)).to eq([ [ browser_today, 8 ], [ browser_today + 7, 15 ] ])
  end

  it "start an overdue series today, with every dose the pen has left" do
    save_pen(expiry: "2099-06")
    dosed(browser_today - 30, time: "18:00")

    ics = export(at: "09:10")
    expect(first_reminder(ics)).to eq("#{browser_today} 18:00")
    expect(reminders(ics).length).to eq(36)
  end

  it "keep the forecast's time when they start an overdue twice-weekly series" do
    select "Twice a week", from: "f-freq"
    save_pen(expiry: "2099-06")
    dosed(browser_today - 10, time: "08:00") # so the next was due at 20:00

    expect(first_reminder(export(at: "09:10"))).to eq("#{browser_today} 20:00")
  end

  # Due today at 08:00, and it is now ten past eight in the evening. A reminder
  # for 08:00 would never be seen, and the dose it stood for would be skipped.
  describe "when today's dose is already late" do
    before do
      save_pen(expiry: "2099-06")
      dosed(browser_today - 7, time: "08:00")
    end

    def events(ics)
      ics.scan(/-(dose[^@]*)@counta\.click\r\n(?:[^\r]+\r\n){2}DTSTART:(\d{8}T\d{4}).*?COUNT=(\d+)/m)
        .map { |slot, at, count| [ slot, DateTime.parse(at).strftime("%F %H:%M"), count.to_i ] }
    end

    it "remind of it at the next half hour, and of the rest on their usual days" do
      expect(events(export(at: "20:10"))).to eq([
        [ "dose-late", "#{browser_today} 20:30", 1 ],
        [ "dose", "#{browser_today + 7} 08:00", 35 ]
      ])
    end

    it "never put a late dose next to the one after it" do
      click_button "Edit this pen’s data"
      select "Every day", from: "f-freq"
      click_button "Save pen"
      expect(page).to have_css("#dose-card:not([hidden])", wait: 15)
      tomorrow = [ "dose", "#{browser_today + 1} 08:00", 36 ]

      # Nearer to its own time than to tomorrow's, and then the other way round.
      expect(events(export(at: "11:10"))).to eq([
        [ "dose-late", "#{browser_today} 11:30", 1 ], [ "dose", "#{browser_today + 1} 08:00", 35 ]
      ])
      expect(events(export(at: "21:10"))).to eq([ tomorrow ])
      expect(events(export(at: "23:50"))).to eq([ tomorrow ])
    end

    it "take that reminder back in the next export" do
      export(at: "20:10")
      dosed(browser_today, time: "20:30")
      ics = export(at: "20:40")

      expect(events(ics)).to eq([ [ "dose", "#{browser_today + 7} 20:30", 35 ] ])
      expect(ics).to match(/-dose-late@counta\.click\r\n(?:[^\r]+\r\n){3}STATUS:CANCELLED/)
    end

    it "don't spend a plan's last dose at a step on a moment that has gone" do
      page.evaluate_async_script(<<~JS)
        (async () => {
          const [row] = await window.countaTest.rows();
          const data = await window.countaTest.decryptRow(row);
          data.plan = { id: "plan", rev: 1, label: "Plan", startedOn: "2020-01-01", priorDoses: 2,
                        steps: [ { units: 0.25, doses: 4 }, { units: 0.5, doses: 4 } ] };
          await window.countaTest.writeRow(row, data);
        })().then(arguments[0])
      JS
      visit "/"
      click_button "Unlock with passkey"
      expect(page).to have_css("#plan-block:not([hidden])", wait: 15)
      expect(find("#plan-line").text).to include("1 more dose at this amount")

      expect(reminders(export(at: "20:10")).first(2)).to eq([ [ browser_today, 8 ], [ browser_today + 7, 15 ] ])
      expect(events(export(at: "20:10")).first(2).map(&:first)).to eq(%w[dose-late dose-s1])
    end
  end

  it "name the same time after a guess has gone stale on screen" do
    save_pen(expiry: "2099-06")
    page.evaluate_async_script("window.countaTest.appendDose(arguments[0]).then(arguments[1])", browser_today.iso8601)
    visit "/"
    click_button "Unlock with passkey"
    expect(page).to have_css("#dose-card:not([hidden])", wait: 15)
    drawn = on_screen
    # Six hours pass, in whichever direction stays inside today.
    page.execute_script(<<~JS)
      const Real = Date, now = new Real();
      now.setHours(now.getHours() < 12 ? now.getHours() + 6 : now.getHours() - 6);
      window.Date = class extends Real {
        constructor(...args) { args.length ? super(...args) : super(now.getTime()); }
      };
    JS
    click_button "Add dose reminders to calendar"
    find("#ics-yes").click

    expect(page).to have_no_css("#forecast-due .forecast-time[datetime='#{drawn.split.last}']", wait: 10)
    expect(first_reminder).to eq(on_screen)
  end

  it "start today on a pen with no dose to count from" do
    save_pen(expiry: "2099-06")

    expect(page).to have_css("#forecast", visible: :hidden)
    expect(first_reminder).to start_with(browser_today.iso8601)
  end

  # RFC 5545 §3.1: no line over 75 octets, longer ones folded with CRLF and a
  # space. Tolerant calendars cope without it; strict ones reject the file (#9).
  it "folds long lines without breaking a character in two" do
    select "Something else…", from: "f-product"
    fill_in "f-name", with: "Übergangslösung — Semaglutid für wöchentliche Anwendung, größere Stärke 💉💉💉💉💉💉💉💉"
    fill_in "f-cap-units", with: "10"
    fill_in "f-clicks", with: "100"
    save_pen(expiry: "2099-06")
    raw = page.evaluate_async_script("window.countaTest.icsFile().then(arguments[0])")

    too_long = raw.split("\r\n").select { |line| line.bytesize > 75 }
    expect(too_long).to eq([])
    expect(raw).not_to include("\uFFFD")
    # Put back together, it says exactly what it should.
    expect(raw.gsub("\r\n ", "")).to include("SUMMARY:Buy more Übergangslösung — Semaglutid für wöchentliche Anwendung\\, größere Stärke 💉💉💉💉💉💉💉💉 — current pen almost finished\r\n")
  end
end
