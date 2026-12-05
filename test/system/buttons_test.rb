require "application_system_test_case"

class ButtonsTest < ApplicationSystemTestCase
  %w[light dark].each do |theme|
    test "a keyboard-focused button shows a solid accent-text ring in the #{theme} theme" do
      visit new_session_path
      page.execute_script("document.documentElement.dataset.theme = '#{theme}'")
      assert_equal theme, page.evaluate_script("getComputedStyle(document.documentElement).colorScheme")

      find_field("Password").send_keys(:tab)
      assert_selector "input[type=submit][value='Log in']:focus"

      ring = page.evaluate_script(<<~JS)
        (() => {
          const probe = document.createElement("span")
          probe.style.color = "var(--accent-text)"
          document.body.append(probe)
          const accent = getComputedStyle(probe).color
          probe.remove()
          const style = getComputedStyle(document.activeElement)
          return [style.outlineStyle, style.outlineWidth, style.outlineColor === accent]
        })()
      JS
      assert_equal [ "solid", "2px", true ], ring
    end
  end
end
