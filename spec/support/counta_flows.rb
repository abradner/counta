# Shared system-spec flows. Each returns after the app screen is reachable.
require "timeout"

module CountaFlows
  # Full first-run: disclaimer → passkey (virtual authenticator must already
  # be added) → recovery-kit ceremony. Lands in setup mode (no pens yet).
  # Returns the kit words + account id for recovery scenarios.
  def sign_up_through_first_run
    click_button "Create account"
    within("#disclaimer-dlg") { click_button "I understand — continue" }
    expect(page).to have_css("#kit-dlg[open]", wait: 15)
    find("#kit-words-toggle").click # words live behind the optional toggle
    words = page.all("#kit-words li").map(&:text)
    account_id = find("#kit-account").text
    check "kit-saved-check"
    click_button "Continue"
    expect(page).to have_css("#setup-card", wait: 15)
    { words: words, account_id: account_id }
  end

  # Saves a pen from setup mode with the currently selected product.
  # The month input can't be keystroked headlessly (locale-formatted typing),
  # so its value is set directly; the app still reads it through its own path.
  def save_pen(batch: "LP1234", expiry: "2027-06")
    fill_in "f-batch", with: batch
    set_expiry(expiry)
    click_button "Save pen"
    expect(page).to have_css("#dose-card:not([hidden])", wait: 15)
  end

  def set_expiry(expiry)
    page.execute_script(
      "document.getElementById('f-expiry').value = arguments[0];" \
      "document.getElementById('f-expiry').dispatchEvent(new Event('change', { bubbles: true }))",
      expiry
    )
    expect(page.evaluate_script("document.getElementById('f-expiry').value")).to eq(expiry)
  end

  # Setting a custom capacity on a listed product, so a spec can give two pens
  # of the same product different clicks-per-unit ratios — the thing a plan
  # has to survive when someone moves to a different-strength pen.
  def use_custom_capacity(units)
    select "Custom…", from: "f-capacity"
    fill_in "f-cap-units", with: units
  end

  # Waits for this dose, by its announcement. A history row is there from the
  # first one, so waiting for that let a spec read the screen before the second
  # dose had been saved.
  def log_dose
    announced = -> { find("#sr-live", visible: :all).text(:all) }
    before = announced.call
    click_button "Dose now"
    within("#confirm-dlg") { click_button "Yes, I dosed" }
    Timeout.timeout(15) { sleep 0.05 until announced.call.start_with?("Dose recorded") && announced.call != before }
    expect(page).to have_css("#history li strong")
  end

  # window.countaTest is installed by a dynamic import (test_hooks.js) that
  # resolves microtasks after app.js first runs, so a spec that calls it
  # before any other UI interaction (nothing else here has waited long
  # enough for that promise to settle) needs its own wait.
  def wait_for_test_hooks
    expect(page).to have_css("body", wait: 1) # cheap: just get past initial load
    Timeout.timeout(Capybara.default_max_wait_time) do
      sleep 0.05 until page.evaluate_script("typeof window.countaTest !== 'undefined'")
    end
  end
end

RSpec.configure do |config|
  config.include CountaFlows, type: :system
end
