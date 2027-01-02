require "rails_helper"

# Phone-width layout. Every assertion here is geometry read back from the
# rendered page, because nothing else in the suite runs narrower than the
# driver's 1200px window.
RSpec.describe "Phone layout", type: :system do
  PHONE_WIDTHS = [ 375, 360, 344, 320 ].freeze

  before do
    load Rails.root.join("db/seeds.rb")
    visit "/"
    add_virtual_authenticator
    sign_up_through_first_run
    select "Wegovy 2.4 mg (4 doses · 9.6 mg · 3 mL)", from: "f-product"
    save_pen
    # A history row doesn't wrap, so a logged dose is part of what has to fit.
    log_dose
  end

  def resize_to(width)
    page.driver.resize_window_to(page.driver.current_window_handle, width, 812)
    # Headless Chromium may clamp a minimum window size, which would turn
    # every check below into a check of some wider layout.
    expect(page.evaluate_script("window.innerWidth")).to eq(width)
  end

  def expect_header_to_fit(width)
    button_right = page.evaluate_script("document.getElementById('account-btn').getBoundingClientRect().right")
    expect(button_right).to be <= width, "account button ends at #{button_right}px in a #{width}px viewport"

    scroll_width = page.evaluate_script("document.documentElement.scrollWidth")
    expect(scroll_width).to be <= width, "page is #{scroll_width}px wide in a #{width}px viewport"
  end

  PHONE_WIDTHS.each do |width|
    it "keeps the account button on screen at #{width}px, on the dose and account screens (#41)" do
      resize_to(width)
      expect(page).to have_css("#dose-card:not([hidden])")
      expect_header_to_fit(width)

      # Fitting the page must not be bought by cutting off the dose number.
      clipped = page.evaluate_script("(() => { const i = document.getElementById('f-dose'); return i.scrollWidth - i.clientWidth; })()")
      expect(clipped).to be <= 0, "dose input #{page.find('#f-dose').value} is clipped by #{clipped}px at #{width}px"

      find("#account-btn").click
      expect(page).to have_css("#account-screen:not([hidden])")
      expect_header_to_fit(width)
    end
  end

  it "puts account deletion last, well clear of the everyday buttons (#57)" do
    resize_to(375)
    find("#account-btn").click
    expect(page).to have_css("#account-screen:not([hidden])")

    layout = page.evaluate_script(<<~JS)
      (() => {
        const signOut = document.getElementById("sign-out");
        const del = document.getElementById("delete-account");
        return {
          followsInDom: Boolean(signOut.compareDocumentPosition(del) & Node.DOCUMENT_POSITION_FOLLOWING),
          gap: del.getBoundingClientRect().top - signOut.getBoundingClientRect().bottom,
          height: del.getBoundingClientRect().height
        };
      })()
    JS

    expect(layout["followsInDom"]).to be(true), "delete comes before sign out in keyboard and reading order"
    expect(layout["gap"]).to be >= 40
    expect(layout["height"]).to be >= 44

    find("#delete-account").click
    expect(page).to have_css("#delete-dlg[open]")
  end
end
