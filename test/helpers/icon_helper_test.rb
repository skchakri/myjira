require "test_helper"

class IconHelperTest < ActionView::TestCase
  test "an icon is hidden from screen readers unless it is the only thing that says what it means" do
    plain = Nokogiri::HTML5.fragment(icon("trash")).at("svg")
    assert_equal "true", plain["aria-hidden"]
    assert_nil plain["aria-label"]

    labelled = Nokogiri::HTML5.fragment(icon("clock", label: "Merging")).at("svg")
    assert_equal %w[img Merging], [labelled["role"], labelled["aria-label"]]
    assert_nil labelled["aria-hidden"]
  end

  test "a misspelled icon name fails loudly" do
    assert_raises(KeyError) { icon("trsh") }
  end

  test "icon_text escapes its text and can put the icon last" do
    assert_match %r{</svg><span>A &lt;b&gt;</span>\z}, icon_text("plus", "A <b>")
    assert_match %r{\A<span>Open</span><svg}, icon_text("external", "Open", trailing: true)
  end

  test "every icon the views ask for exists" do
    asked = Rails.root.glob("app/{views,helpers}/**/*.{erb,rb}").flat_map { |f| f.read.scan(/\bicon(?:_text)?\(\s*"([\w-]+)"/) }.flatten.uniq
    assert_operator asked.size, :>, 20
    assert_empty asked - IconHelper::ICONS.keys.map(&:to_s)
  end
end
