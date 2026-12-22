require "test_helper"

class AutolinkBioUrlsTest < ActionView::TestCase
  include ApplicationHelper

  test "bare https URLs become outbound links and keep surrounding text" do
    html = autolink_bio_urls("His official website is https://www.stevenkelly.uk, with more at https://www.stevenkelly.uk/naked-and-afraid.")
    assert_includes html, %(<a href="https://www.stevenkelly.uk" target="_blank" rel="noopener noreferrer">https://www.stevenkelly.uk</a>,)
    assert_includes html, %(<a href="https://www.stevenkelly.uk/naked-and-afraid" target="_blank" rel="noopener noreferrer">https://www.stevenkelly.uk/naked-and-afraid</a>.)
    assert_equal "His official website is https://www.stevenkelly.uk, with more at https://www.stevenkelly.uk/naked-and-afraid.",
                 Nokogiri::HTML::DocumentFragment.parse(html).text
  end

  test "existing anchors and their hrefs are left alone" do
    source = %(See <a href="https://example.com/a" target="_blank" rel="noopener noreferrer">https://example.com/a</a> and a blog.)
    assert_equal source, autolink_bio_urls(source)
  end

  test "a URL inside strong is linked without dropping the markup" do
    html = autolink_bio_urls("Read <strong>https://example.com/notes</strong> next.")
    assert_includes html, "<strong>"
    assert_includes html, %(href="https://example.com/notes")
    assert_includes html, "</strong>"
  end

  test "query strings stay in the href" do
    html = autolink_bio_urls("Source: https://example.com/search?q=kelly&lang=en")
    assert_includes html, %(href="https://example.com/search?q=kelly&amp;lang=en")
  end

  test "plain bios without URLs are unchanged" do
    source = "Plain bio with no links."
    assert_equal source, autolink_bio_urls(source)
  end
end
