module ApplicationHelper
  # Query parameters that select genuinely different content for a page (a filtered
  # list), as opposed to sorting/searching/limiting the same list, per "controller#action".
  # Only these survive into canonical and og:url, so /survivors?sort=name and /survivors
  # both canonicalise to /survivors instead of splitting ranking. A page that ignores a
  # parameter must not list it: /survivors?foo=1 is /survivors. Anything not listed here
  # keeps no parameters at all.
  #
  # `page` is deliberately not in these lists. It is kept (beyond page 1) only where the
  # page really paginates, see canonical_page_number.
  CANONICAL_PARAMS = {
    "episodes#index"      => %w[location_id],
    "items#index"         => %w[country source],
    "items#show"          => %w[country],
    "items#type"          => %w[country],
    "locations#index"     => %w[location_id country],
    "food_sources#index"  => %w[category]
  }.freeze

  # Paginated lists that predate Paginatable (they never set @page_number). Their
  # ?page=N is real, so it stays in the canonical URL. None left: every paginated list
  # (forum thread, member directory, forum index, ...) now uses Paginatable.
  LEGACY_PAGINATED_ACTIONS = [].freeze

  # Absolute canonical URL of the page being rendered, from the request host and path
  # plus only the parameters that change what the page shows. The root keeps its
  # trailing slash; every other path has none.
  def canonical_request_url
    allowed = CANONICAL_PARAMS.fetch("#{controller_path}##{action_name}", [])
    keep = request.query_parameters.slice(*allowed).select { |_, v| v.is_a?(String) && v.present? }
    page = canonical_page_number
    keep = keep.merge("page" => page.to_s) if page > 1
    url = "#{request.base_url}#{request.path}"
    keep.any? ? "#{url}?#{keep.sort.to_h.to_query}" : url
  end

  # The page number to put in the canonical URL: > 1 only on a page that truly paginates
  # (Paginatable sets @page_number after validating it); 1 everywhere else, where a
  # ?page= is ignored and so must not produce its own canonical.
  def canonical_page_number
    return @page_number.to_i if @page_number
    return 1 unless LEGACY_PAGINATED_ACTIONS.include?("#{controller_path}##{action_name}")
    raw = request.query_parameters["page"].to_s
    raw.match?(/\A[1-9]\d*\z/) ? raw.to_i : 1
  end

  # Structured data wants absolute, lasting URLs: the canonical-host proxy URL of the blob
  # (see ShareImageHelper), not a bare /rails/active_storage redirect path.
  def absolute_blob_url(attachment)
    permanent_storage_url(attachment)
  end

  # One place for the address shown on the contact page and used as the
  # recipient by ContactMailer and ForumMailer.
  def contact_email_address = ENV.fetch("CONTACT_EMAIL", "brad@nakedandafraidfan.com")

  def format_duration(seconds)
    return "—" if seconds.blank? || seconds <= 0
    mins = seconds.to_i / 60
    secs = seconds.to_i % 60
    mins > 0 ? "#{mins}m #{secs}s" : "#{secs}s"
  end

  def linkify_survivors(text, survivors)
    return text if text.blank?
    survivors = Array(survivors)
    escaped = ERB::Util.html_escape(text)

    # 1) Markdown-style italics: *foo* → <em>foo</em>. Runs before any link
    # substitution so subsequent regexes can still find name matches inside
    # the emphasis. Non-greedy, single-line, avoids **bold** on both sides.
    escaped = escaped.gsub(/(?<!\*)\*([^*\n]+)\*(?!\*)/) { "<em>#{$1}</em>" }

    # 2) Cast-scoped survivor aliases (full name, last name, unambiguous
    # first-two-words for 3+ word names, unambiguous first name).
    # Partial names (surname, first name, first two words) are only used when
    # they point at exactly one cast member, and only when written with the
    # capitalisation the name has. Without that, two cast members sharing a
    # surname both got the first one's link, and a cast member called Short or
    # Hall turned every "short" or "hall" in the prose into a survivor link.
    name_suffixes = %w[jr jr. sr sr. ii iii iv v].to_set
    parts_of = ->(s) { s.full_name.to_s.split }
    surname_of = lambda do |s|
      parts = parts_of.(s)
      parts.pop while parts.size > 1 && name_suffixes.include?(parts.last.downcase)
      parts.size > 1 ? parts.last : nil
    end

    first_name_counts = survivors.each_with_object(Hash.new(0)) do |s, h|
      h[parts_of.(s).first.to_s.downcase] += 1
    end
    surname_counts = survivors.each_with_object(Hash.new(0)) do |s, h|
      sn = surname_of.(s)
      h[sn.downcase] += 1 if sn
    end
    two_word_counts = survivors.each_with_object(Hash.new(0)) do |s, h|
      parts = parts_of.(s)
      h[parts.first(2).join(" ").downcase] += 1 if parts.size >= 3
    end

    # [text, path, match_case]
    aliases = []
    survivors.each do |s|
      parts = parts_of.(s)
      next if parts.empty?
      path = survivor_path(s)
      aliases << [s.full_name, path, false]
      sn = surname_of.(s)
      aliases << [sn, path, true] if sn && surname_counts[sn.downcase] == 1
      if parts.size >= 3
        two = parts.first(2).join(" ")
        aliases << [two, path, true] if two_word_counts[two.downcase] == 1
      end
      if parts.size > 1 && first_name_counts[parts.first.downcase] == 1
        aliases << [parts.first, path, true]
      end
    end

    # 3) Whole-DB fallback: full-name matches for survivors NOT in the
    # episode cast (Steven Lee Hall Jr in an LOS-history reference, etc.).
    # Full-name-only to avoid the false-positive risk of matching common
    # first/last names across 385 people.
    cast_ids = survivors.map(&:id).to_set
    Survivor.where.not(id: cast_ids.to_a).pluck(:full_name, :slug, :id).each do |name, slug, id|
      next if name.blank?
      aliases << [name, "/survivors/#{slug.presence || id}", false]
    end

    # 4) Series aliases: full name + short name (name with the "Naked and
    # Afraid" prefix stripped, so "Naked and Afraid Last One Standing"
    # also matches "Last One Standing" in prose). Series routes by :id.
    Series.pluck(:name, :id).each do |name, id|
      next if name.blank?
      series_path = "/series/#{id}"
      full = name
      short = name.sub(/\ANaked and Afraid[: ]*/i, "").strip
      [full, short].uniq.reject { |n| n.length < 3 }.each do |alias_name|
        aliases << [alias_name, series_path, false]
      end
    end

    # Apply longest-first so multi-word matches beat their shorter aliases.
    aliases.sort_by { |alias_name, _, _| -alias_name.length }.each do |alias_name, path, match_case|
      pattern = Regexp.new("\\b#{Regexp.escape(alias_name)}\\b(?![^<]*<\\/a>)", match_case ? nil : Regexp::IGNORECASE)
      escaped = escaped.gsub(pattern) do |match|
        %Q(<a href="#{path}" class="link-primary fw-medium">#{ERB::Util.html_escape(match)}</a>)
      end
    end
    simple_format(escaped.html_safe)
  end

  # Linkify survivor names mentioned in a bio. Unlike linkify_survivors,
  # this takes already-sanitized HTML (the bio may contain admin-authored
  # <a>, <em>, etc.) and the corpus is every survivor in the DB, minus the
  # subject of the bio. Full names always link; first names only link when
  # unambiguous franchise-wide. Last names are skipped to avoid collisions
  # with common words.
  # Where a table row's item should send you: the survivor's own product card, when the
  # catalog documents one. If that card is already on this page (in the page's shop
  # shelf) the link jumps to it here; otherwise it goes to the card on the Shop page.
  # nil when there is no such product.
  def shop_card_path_for(item, survivor, episode: nil, shelf: nil)
    product = ShopCatalog.specific_for(item&.name, survivor&.full_name, episode: episode)
    return unless product
    anchor = ShopCatalog.anchor(product)
    shelf && shelf.include?(product) ? "##{anchor}" : shop_path(anchor: anchor)
  end

  def shop_card_link_title(path) = path.start_with?("#") ? "Jump to this gear on this page" : "See this gear on the Shop page"

  # "🔥 bow drill kit×2" for one AppearanceItem row, linked to the survivor's product card
  # (see shop_card_path_for) when there is one. nil when the item has no name.
  def appearance_item_label(appearance_item, survivor:, episode: nil, shelf: nil)
    name = appearance_item.display_name
    return unless name
    q = appearance_item.quantity.to_i
    text = q > 1 ? "#{item_icon(appearance_item.item)} #{name}×#{q}" : "#{item_icon(appearance_item.item)} #{name}"
    path = shop_card_path_for(appearance_item.item, survivor, episode: episode, shelf: shelf)
    path ? link_to(text, path, title: shop_card_link_title(path)) : text
  end

  # What a team-given item means on a page: "shared with team" in a one-team episode,
  # "one per team (4 teams)" when the arrangement (3+3+3+3) says several teams each got one.
  def team_given_wording(episode)
    n = episode&.team_count.to_i
    n > 1 ? "one per team (#{n} teams)" : "shared with team"
  end

  # Subtle note after a given item on a survivor's own page: that row is still theirs, but
  # it is the team's item (one per team in a multi-team episode), not one each. nil for
  # every other row.
  def given_team_note(appearance_item)
    return unless appearance_item.given_to_team?
    episode = appearance_item.appearance&.episode
    tag.span(" (#{team_given_wording(episode)})", class: "small opacity-75",
             title: episode&.multi_team? ? "One item given to each of the episode's #{episode.team_count} teams" : "One item given to the whole team")
  end

  # Subtle tag for the given rows of one episode: "shared with team" / "one per team (4
  # teams)" for team items, "one each" when everyone got their own. nil when nothing is
  # classified (brought rows, or given rows the backfill has not reached). Pass any
  # enumerable of AppearanceItem from one episode.
  def given_scope_badge(appearance_items)
    items  = Array(appearance_items)
    scopes = items.map(&:given_scope).compact.uniq
    return if scopes.empty?
    episode = items.first&.appearance&.episode
    labels  = scopes.sort.map { |sc| sc == "team" ? team_given_wording(episode) : "one each" }
    title   = if scopes == ["team"]
      episode&.multi_team? ? "One item given to each of the #{episode.team_count} teams, counted once per team" : "One item given to the whole team, counted once"
    else
      "Counted per person"
    end
    tag.span(labels.join(" / "), class: "badge bg-secondary-subtle text-secondary-emphasis fw-normal ms-1", title: title)
  end

  # "🛒 4" next to an item's name when the catalog has products for it; links to the
  # item page's shop card. nil otherwise.
  def shop_badge(item_name, id: nil)
    @shop_item_counts ||= ShopCatalog.item_counts
    n = @shop_item_counts[item_name.to_s.downcase].to_i
    return if n.zero?
    id ||= Item.where("LOWER(name) = ?", item_name.to_s.downcase).pick(:id)
    return unless id
    link_to "🛒 #{n}", item_path(id, anchor: "item-shop"), class: "badge bg-warning-subtle text-dark border text-decoration-none ms-2",
            title: "#{n} #{'product'.pluralize(n)} you can buy"
  end

  # "🛒 Gear used by Ky (5)", linking to that survivor's products on the Shop page.
  # nil when the catalog has nothing for them (or the survivor record is missing).
  def survivor_gear_link(survivor, **options)
    return unless survivor
    @shop_survivor_counts ||= ShopCatalog.survivor_counts
    n = @shop_survivor_counts[survivor.full_name.to_s.downcase].to_i
    return if n.zero?
    link_to "🛒 Gear used by #{survivor.full_name.split.first} (#{n})", shop_path(q: survivor.full_name),
            title: "#{n} #{'product'.pluralize(n)} tied to #{survivor.full_name}", **options
  end

  # An outbound retail link. Amazon addresses get our Associates tag; every one is
  # marked sponsored. Use this for any "Buy on ..." link outside the Shop.
  def affiliate_link_to(label, url, **options)
    options = { class: "btn btn-outline-primary btn-sm", target: "_blank",
                rel: "sponsored noopener noreferrer nofollow" }.merge(options)
    link_to label, ShopCatalog.tagged_url(url), **options
  end

  # Bare http(s) URLs in already-sanitized bio HTML become links. Existing <a>
  # tags are left as written. Trailing sentence punctuation stays outside the
  # href. New outbound links match the survivor page: target=_blank and
  # rel="noopener noreferrer". Bios with no raw URLs are returned unchanged so
  # stored markup is not rewritten.
  BIO_URL_RE = %r{https?://[^\s<>"']+}i

  def autolink_bio_urls(sanitized_html)
    html = sanitized_html.to_s
    return sanitized_html if html.blank? || !html.match?(BIO_URL_RE)

    fragment = Nokogiri::HTML::DocumentFragment.parse(html)
    text_nodes = []
    fragment.traverse do |node|
      next unless node.text?
      next if node.ancestors.any? { |ancestor| ancestor.element? && ancestor.name == "a" }
      next unless node.content.match?(BIO_URL_RE)
      text_nodes << node
    end
    return sanitized_html if text_nodes.empty?

    text_nodes.each do |node|
      node.replace(Nokogiri::HTML::DocumentFragment.parse(link_bio_urls_in_text(node.content)))
    end
    fragment.to_html.html_safe
  end

  # Tags the Amazon links inside already-sanitized bio HTML.
  def affiliate_bio_links(sanitized_html)
    ShopCatalog.tag_html_links(sanitized_html.to_s).html_safe
  end

  def linkify_bio(sanitized_html, exclude_survivor: nil)
    return sanitized_html if sanitized_html.blank?

    all_survivors = Survivor.select(:id, :full_name, :slug).to_a

    # Count first names across the *full* corpus so excluding the bio's
    # subject doesn't artificially make their first name unambiguous.
    first_name_counts = all_survivors.each_with_object(Hash.new(0)) do |s, h|
      h[s.full_name.to_s.split.first.to_s.downcase] += 1
    end

    survivors = exclude_survivor ? all_survivors.reject { |s| s.id == exclude_survivor.id } : all_survivors

    # Tokens from the bio subject's own name. Skip any first-name alias that
    # collides with one of these tokens, otherwise e.g. on Christopher James's
    # bio the unambiguous first-name "James" (from James Lewis) would auto-link
    # his own surname to a different survivor.
    subject_tokens = exclude_survivor ? exclude_survivor.full_name.to_s.downcase.split : []

    # A survivor's full_name is often shorter than the given name that appears
    # in the bio's opening (e.g. "EJ Snyder" is the display name but the bio
    # opens with "Errol James 'EJ' Snyder Jr."). To catch middle names and
    # alternate spellings, scan the first stretch of the bio up to and
    # including the subject's last_name and pull every capitalized word out
    # as an additional protected token. Lazy match so it stops at the first
    # mention of the last name and doesn't sweep in unrelated capitalized
    # words that appear later (which could suppress legitimate cross-links).
    if exclude_survivor
      last_name = exclude_survivor.full_name.to_s.split.last.to_s
      if last_name.length > 1
        opening = sanitized_html.to_s.match(/\A(.{0,160}?\b#{Regexp.escape(last_name)}\b)/im)&.[](1)
        if opening
          extra = opening.scan(/\b[A-Z][A-Za-z]+\b/).map(&:downcase)
          subject_tokens = (subject_tokens + extra).uniq
        end
      end
    end

    # First-two-words aliases (see linkify_survivors for rationale). Same
    # unambiguity gate as first-name aliases.
    two_word_counts = all_survivors.each_with_object(Hash.new(0)) do |s, h|
      parts = s.full_name.to_s.split
      h[parts.first(2).join(" ").downcase] += 1 if parts.size >= 3
    end

    aliases = []
    survivors.each do |s|
      parts = s.full_name.to_s.split
      next if parts.empty?
      aliases << [s.full_name, s]
      if parts.size >= 3
        two = parts.first(2).join(" ")
        two_lc = two.downcase
        if two_word_counts[two_lc] == 1 && !subject_tokens.include?(two_lc)
          aliases << [two, s]
        end
      end
      if parts.size > 1 && first_name_counts[parts.first.downcase] == 1
        next if subject_tokens.include?(parts.first.downcase)
        aliases << [parts.first, s]
      end
    end

    # Bios were written with /episodes/<id> and /episodes/by_country/<Name> links; point them
    # at the slug URLs so readers and crawlers skip the redirect.
    result = slug_internal_links(sanitized_html.to_s)
    aliases.sort_by { |alias_name, _| -alias_name.length }.each do |alias_name, s|
      # First-name-only aliases (single word) should not match when directly
      # followed by another capitalized word — that pattern indicates a
      # different person's surname (e.g. "Jennifer Garner" should not link
      # "Jennifer" to Jennifer Pearce). Full-name aliases don't need this
      # guard because they already include the surname.
      is_first_name_only = !alias_name.include?(" ")
      pattern = if is_first_name_only
                  /\b#{Regexp.escape(alias_name)}\b(?! [A-Z][a-z])(?![^<]*<\/a>)/i
                else
                  /\b#{Regexp.escape(alias_name)}\b(?![^<]*<\/a>)/i
                end
      result = result.gsub(pattern) do |match|
        "<a href=\"#{survivor_path(s)}\" class=\"link-primary fw-medium\">#{ERB::Util.html_escape(match)}</a>"
      end
    end

    # Auto-link quoted episode titles. Quoted-only to avoid false positives
    # on short titles like "Threesome" or "Frozen". Matches both straight
    # and curly quotes; preserves whichever quote style the admin wrote.
    episode_titles = Episode.where.not(title: [nil, ""]).pluck(:id, :title)
    episode_titles.sort_by { |_, t| -t.length }.each do |ep_id, title|
      escaped_title = Regexp.escape(title)
      pattern = /["“]#{escaped_title}["”](?![^<]*<\/a>)/i
      result = result.gsub(pattern) do |match|
        "<a href=\"#{episode_path(ep_id)}\" class=\"link-primary fw-medium\">#{ERB::Util.html_escape(match)}</a>"
      end
    end

    result.html_safe
  end

  # Renders a season intro as HTML, auto-linking three kinds of entities to
  # their internal pages: quoted episode titles → episode show, survivor
  # full names + unambiguous first names → survivor show, country names that
  # appear in the season's filming locations → by-country episode index.
  # Intro text is stored as plain paragraphs separated by blank lines; this
  # helper HTML-escapes the raw text and wraps <a> tags around matches only.
  def linkify_season_intro(intro_text, season)
    return "".html_safe if intro_text.blank?

    escaped = ERB::Util.html_escape(intro_text.to_s)

    # --- Episode titles (quoted only, longest-first). The intro text is
    # already HTML-escaped by this point so straight quotes now read as
    # &quot; — the regex has to match that, not the raw " character. ---
    ep_pairs = Episode.where(season_id: season.id)
                      .where.not(title: [nil, ""])
                      .pluck(:id, :title)
                      .sort_by { |_, t| -t.length }
    ep_pairs.each do |ep_id, title|
      # Allow one trailing punctuation character before the closing quote —
      # American style tucks commas and periods inside the quotes, so the
      # text "Frozen in Fear," lands as &quot;Frozen in Fear,&quot; after
      # escape.
      pattern = /(&quot;|“)#{Regexp.escape(title)}[,.;!?]?(&quot;|”)(?![^<]*<\/a>)/i
      escaped = escaped.gsub(pattern) do |match|
        %Q(<a href="#{episode_path(ep_id)}" class="link-primary fw-medium">#{match}</a>)
      end
    end

    # --- Survivor names — full names + unambiguous first names, drawn from
    # this season's cast so the shortlist stays scoped and less likely to
    # false-positive. ---
    survivor_ids = Appearance.joins(:episode)
                             .where(episodes: { season_id: season.id })
                             .distinct.pluck(:survivor_id)
    cast = Survivor.where(id: survivor_ids).pluck(:id, :full_name, :slug)
    first_name_counts = cast.each_with_object(Hash.new(0)) do |(_, name, _), h|
      h[name.to_s.split.first.to_s.downcase] += 1
    end
    aliases = []
    cast.each do |id, name, slug|
      parts = name.to_s.split
      next if parts.empty?
      aliases << [name, id, slug]
      if parts.size > 1 && first_name_counts[parts.first.downcase] == 1
        aliases << [parts.first, id, slug]
      end
    end
    aliases.sort_by { |alias_name, _, _| -alias_name.length }.each do |alias_name, id, slug|
      pattern = /\b#{Regexp.escape(alias_name)}\b(?![^<]*<\/a>)/i
      escaped = escaped.gsub(pattern) do |match|
        %Q(<a href="/survivors/#{slug || id}" class="link-primary fw-medium">#{ERB::Util.html_escape(match)}</a>)
      end
    end

    # --- Countries — only those that actually appear in this season's
    # filming locations, so a passing mention of "Discovery" or a generic
    # place name doesn't over-link. ---
    countries = Episode.where(season_id: season.id)
                       .joins(:location)
                       .distinct.pluck("locations.country")
                       .compact.uniq
    countries.sort_by { |c| -c.length }.each do |country|
      pattern = /\b#{Regexp.escape(country)}\b(?![^<]*<\/a>)/
      escaped = escaped.gsub(pattern) do |match|
        %Q(<a href="#{by_country_episodes_path(country)}" class="link-primary fw-medium">#{ERB::Util.html_escape(match)}</a>)
      end
    end

    escaped.html_safe
  end

  # Item names are stored lowercase; titles, headings and meta descriptions show them title-cased.
  def item_display_name(item_or_name)
    name = item_or_name.respond_to?(:name) ? item_or_name.name : item_or_name
    name.to_s.titleize
  end

  def item_icon(item)
    name = item.is_a?(String) ? item : item&.name.to_s
    case name
    when /\A\?\z/                            then "❓"
    # Short words are matched as whole words: bare /pan/ and /pot/ caught
    # "pants" and "potato", and /saw/ and /axe/ caught "seesaw" and "taxed".
    when /\baxes?\b|tomahawk|hatchet|pulaski/ then "🪓"
    when /sword/                             then "⚔️"
    when /\bsaws?\b/                         then "🪚"
    when /knife|machete|kukri|blade/         then "🔪"
    when /\bpans?\b/                         then "🍳"
    when /\bpots?\b|pottery/                 then "🍲"
    when /jar/                               then "🫙"
    when /sack|burlap/                       then "🧺"
    when /blow\s*gun/                        then "🪈"
    when /bow drill/                         then "🔥"
    when /permanganate/                      then "🔥"
    when /magnif|glass.*lens/                then "🔍"
    when /fire|lighter|flint/                then "🔥"
    when /\bbow\b|arrow/                     then "🏹"
    when /spear|atlatl|dart/                 then "🗡️"
    when /sling/                             then "🎯"
    when /snare/                             then "🪤"
    when /hook/                              then "🪝"
    when /cast.*net|\bnet\b/                 then "🕸️"
    when /snorkel|diving mask|scuba/         then "🤿"
    when /goggle/                            then "🥽"
    when /\bfins?\b/                         then "🩴"
    when /slack\s*line/                      then "🪢"
    when /fish|line(?!n)/                    then "🎣"
    when /rope/                              then "🪢"
    when /cord|string|paracord/              then "🪢"
    when /hammock/                           then "🛏️"
    when /tent/                              then "⛺"
    when /tarp/                              then "🛖"
    when /shelter/                           then "🛖"
    when /duct/                              then "🩹"
    when /mosquito/                          then "🦟"
    when /beaver/                            then "🦫"
    when /buffalo|bison/                     then "🦬"
    when /\bhide\b|pelt|skin|\bfurs?\b/      then "🦌"
    when /shovel/                            then "⛏️"
    when /boat/                              then "🛶"
    when /paddle/                            then "🛶"
    when /fabric|cloth(?!ing)/               then "🧵"
    when /shirt|jacket|coat|pants|clothing|underwear/ then "👕"
    when /purse/                             then "👜"
    when /bottle/                            then "🧴"
    when /hammer/                            then "🔨"
    when /chisel/                            then "🪛"
    when /cotton/                            then "☁️"
    when /\bsalt\b/                          then "🧂"
    when /flash\s*light|torch/               then "🔦"
    when /bailer|bucket/                     then "🪣"
    when /lens/                              then "🔍"
    when /mask/                              then "🤿"
    else
      type = item.respond_to?(:item_type) ? (item.item_type rescue nil) : nil
      case type
      when "blade"              then "🔪"
      when "pot"                then "🍲"
      when "fire starting tool" then "🔥"
      when "hunting weapon"     then "🏹"
      when "fishing tool"       then "🎣"
      when "cordage"            then "🪢"
      when "comfort item"       then "🛖"
      when "digging tool"       then "⛏️"
      when "cotton"             then "🧺"
      when "clothing"           then "👕"
      when "container"          then "🫙"
      when "carpentry tool"     then "⚒️"
      else "🔧"
      end
    end
  end

  def food_icon(food_source)
    food_icon_by_name(food_source.name, food_source.category)
  end

  def food_icon_by_name(name, category)
    n = name.to_s.downcase
    case n
    when /snake/                          then "🐍"
    when /lizard|iguana/                  then "🦎"
    when /caiman|crocodile|alligator/     then "🐊"
    when /turtle|tortoise/                then "🐢"
    when /frog|toad/                      then "🐸"
    when /crab/                           then "🦀"
    when /lobster|crayfish|crawfish/      then "🦞"
    when /shrimp|prawn/                   then "🦐"
    when /clam|mussel|oyster|shellfish/   then "🐚"
    when /snail|conch/                    then "🐌"
    when /fish|piranha|catfish|trout|bass|tilapia|perch|minnow/ then "🐟"
    when /\beels?\b/                      then "🐍"
    when /bird|chicken|duck|goose|pigeon|dove|parrot/ then "🐦"
    when /pig|boar|hog|peccary/           then "🐗"
    when /deer|elk|moose/                 then "🦌"
    when /goat/                           then "🐐"
    when /rabbit|hare/                    then "🐇"
    when /\brats?\b|mouse|mice/           then "🐀"
    when /monkey/                         then "🐒"
    when /scorpion/                       then "🦂"
    when /spider/                         then "🕷️"
    when /\bants?\b|termite/              then "🐜"
    when /beetle|cricket|grasshopper/     then "🦗"
    when /worm|grub|larva|maggot/         then "🪱"
    when /shark/                          then "🦈"
    when /octopus|squid/                  then "🐙"
    when /jellyfish/                      then "🪼"
    when /urchin/                         then "🟣"
    when /coconut/                        then "🥥"
    when /banana/                         then "🍌"
    when /mango/                          then "🥭"
    when /papaya/                         then "🍈"
    when /pineapple/                      then "🍍"
    when /berry|berries/                  then "🫐"
    when /fruit/                          then "🍇"
    when /yam|potato|tuber|taro|cassava/  then "🍠"
    when /mushroom|fungus|fungi/          then "🍄"
    when /corn/                           then "🌽"
    when /rice/                           then "🍚"
    when /nut/                            then "🥜"
    when /bamboo/                         then "🎋"
    when /cactus/                         then "🌵"
    when /seaweed|kelp|algae/             then "🌊"
    when /herb|mint|basil|sage/           then "🥗"
    else
      category.to_s == "animal" ? "🍖" : "🥕"
    end
  end

  private

  def link_bio_urls_in_text(text)
    out = +""
    last = 0
    text.to_enum(:scan, BIO_URL_RE).each do
      match = Regexp.last_match
      out << ERB::Util.html_escape(text[last...match.begin(0)])
      url, trailing = split_bio_url_trailing(match[0])
      if url.match?(%r{\Ahttps?://.+}i)
        href = ERB::Util.html_escape(url)
        out << %(<a href="#{href}" target="_blank" rel="noopener noreferrer">#{href}</a>)
        out << ERB::Util.html_escape(trailing)
      else
        out << ERB::Util.html_escape(match[0])
      end
      last = match.end(0)
    end
    out << ERB::Util.html_escape(text[last..])
    out
  end

  def split_bio_url_trailing(raw)
    url = raw.dup
    trailing = +""
    loop do
      break if url.empty?
      last = url[-1]
      if ".,;:!?".include?(last)
        trailing.prepend(last)
        url = url[0...-1]
      elsif last == ")" && url.count("(") < url.count(")")
        trailing.prepend(last)
        url = url[0...-1]
      elsif last == "]" && url.count("[") < url.count("]")
        trailing.prepend(last)
        url = url[0...-1]
      else
        break
      end
    end
    [url, trailing]
  end
end
