class ApplicationController < ActionController::Base
  include TrackPageViews
  include Noindexable

  allow_browser versions: :modern unless Rails.env.test?

  helper_method :current_user, :logged_in?, :admin_signed_in?, :forum_enabled?, :should_show_ads?,
                :forum_preview_access?, :show_forum_promo?

  # Raptive ads.min.js uses eval, SafeFrames / identity / bidder iframes, blob
  # workers, and https/data video. Google also fills some slots in same-origin
  # ("friendly") iframes that inherit this page's CSP and write inline scripts
  # and event handlers without our nonce. Browsers ignore 'unsafe-inline'
  # whenever script-src carries a nonce, so ad pages allow inline script and
  # drop the nonce. Keep the tighter nonce-based baseline on admin, forum,
  # auth, and error pages, which never load those tags.
  content_security_policy if: :should_show_ads? do |policy|
    # Rails appends 'nonce-...' after this block from
    # content_security_policy_nonce_directives. Clear that list so the nonce
    # cannot sneak back into script-src and disable 'unsafe-inline'.
    request.content_security_policy_nonce_directives = []
    policy.script_src(*(policy.directives["script-src"] + [ "'unsafe-eval'", "'unsafe-inline'" ]))
    policy.frame_src  :self, :https
    policy.worker_src :self, :blob, :https
    policy.media_src  :self, :https, :data, :blob
  end

  # Gate Raptive (and any other ad tags) off admin, forum, auth, error pages,
  # and UGC-adjacent surfaces. Forum exclusion matters most for ad-network
  # policy; admin never carries ads.
  AD_EXCLUDED_CONTROLLERS = %w[
    forum forum/base forum/categories forum/topics forum/posts
    forum/subscriptions forum/reports forum/profiles
    sessions registrations passwords email_verifications
    survivor_submissions
    errors
  ].freeze

  def should_show_ads?
    return false if controller_path.start_with?("admin")
    return false if controller_path.start_with?("forum")
    return false if AD_EXCLUDED_CONTROLLERS.include?(controller_path)
    true
  end

  def current_user
    return @current_user if defined?(@current_user)
    @current_user = load_current_user
  end

  def logged_in? = current_user.present?

  # True when the visitor is signed in as a full admin or episode_editor.
  # Used to conditionally reveal admin-only details on public pages
  # (e.g. per-survivor view counts on the Survivors index).
  def admin_signed_in?
    u = current_user
    !!(u && (u.admin? || u.episode_editor?))
  end

  # May this visitor see the forum before its public launch? Admins and
  # episode editors always could; forum_tester accounts can too, without
  # picking up any of the /admin privileges admin_signed_in? carries.
  def forum_preview_access?
    admin_signed_in? || !!current_user&.forum_tester?
  end

  # Should this page carry the "the forum is open" banner? Not on the forum
  # itself (they are already there), not in admin, not once dismissed — the
  # dismissal is a cookie rather than JS-on-load so a returning reader never
  # sees it flash up and disappear.
  def show_forum_promo?
    return false unless forum_enabled?
    return false if controller_path.start_with?("forum", "admin")
    return false if controller_path.in?(%w[sessions registrations passwords email_verifications email_changes])
    # The guidelines page is itself about the forum and links straight to it.
    return false if controller_path == "static_pages" && action_name == "guidelines"
    cookies[:forum_promo_dismissed].blank?
  end

  # Global feature flag for the fan forum. Every user-facing forum surface
  # (nav link, routes, controllers) must gate on this until the public launch.
  def forum_enabled? = ENV["FORUM_ENABLED"] == "true"

  # Redirect anonymous visitors to sign in. Used by forum controllers.
  def require_login
    return if logged_in?
    session[:return_to] = request.fullpath if request.get?
    redirect_to new_session_path, alert: "Please sign in to continue."
  end

  # Block unverified accounts from mutating actions (posting, replying).
  def require_verified_user
    return require_login unless logged_in?
    return if current_user.email_verified?
    redirect_to root_path, alert: "Please verify your email address before posting."
  end


  private

  def load_current_user
    if session[:user_id].present?
      user = User.find_by(id: session[:user_id])
      return user if user && !user.banned?
    end

    token = cookies.signed[:forum_session_id]
    if token.present?
      s = Session.authenticate_by_token(token)
      return s.user if s && !s.user.banned?
    end

    nil
  end


  # true if either the season or the series is marked continuous
  def continuous_flag_sql
    "(COALESCE(seasons.continuous_story, false) OR COALESCE(series.continuous_story, false))"
  end

  # ITEM totals: per-episode presence for continuous; sum quantities for normal.
  # Quantities come from AppearanceItem::COUNTED_UNITS_SQL (team-given items once per
  # team), so the relation MUST have gone through AppearanceItem.counted.
  def adjusted_total_expr
    <<~SQL.squish
      COUNT(DISTINCT episodes.id) FILTER (WHERE #{continuous_flag_sql})
      +
      COALESCE(SUM(#{AppearanceItem::COUNTED_UNITS_SQL}) FILTER (WHERE NOT #{continuous_flag_sql}), 0)
    SQL
  end

  def adjusted_total_sql(total_alias: "total")
    "(#{adjusted_total_expr}) AS #{total_alias}"
  end

  def adjusted_total_for_source_expr(source)
    <<~SQL.squish
      COUNT(DISTINCT episodes.id)
        FILTER (WHERE #{continuous_flag_sql} AND appearance_items.source='#{source}')
      +
      COALESCE(SUM(appearance_items.quantity)
        FILTER (WHERE NOT #{continuous_flag_sql} AND appearance_items.source='#{source}'), 0)
    SQL
  end

  def adjusted_total_for_source_sql(source, total_alias: "#{source}_total")
    "(#{adjusted_total_for_source_expr(source)}) AS #{total_alias}"
  end

  # EPISODE counts for survivors: distinct episodes for normal; 1 per series if continuous
  def adjusted_episodes_expr
    <<~SQL.squish
      COALESCE(COUNT(DISTINCT episodes.id) FILTER (WHERE NOT #{continuous_flag_sql}), 0)
      +
      COALESCE(COUNT(DISTINCT series.id)   FILTER (WHERE #{continuous_flag_sql}), 0)
    SQL
  end

  def adjusted_episodes_sql(alias_name = "episodes_adjusted_count")
    "(#{adjusted_episodes_expr}) AS #{alias_name}"
  end

  # Subquery that returns each (survivor, season) and the air_date of the
  # FIRST appearance where the admin recorded a result (any of success,
  # tap_out, medical_tap_out, elimination). Used to clip episode counts on
  # continuous-story seasons so episodes airing after a survivor's exit are
  # not counted toward their total.
  #
  # FIRST, not last: EpisodesController#show hides a survivor from every
  # episode after their earliest recorded result, so the counts have to stop at
  # the same point or the two disagree for anyone with results on more than one
  # episode. (No such survivor exists today; this keeps it that way.)
  def appearance_exits_join
    <<~SQL.squish
      LEFT JOIN (
        SELECT
          a.survivor_id,
          e.season_id,
          MIN(e.air_date) AS exit_air_date
        FROM appearances a
        JOIN episodes e ON e.id = a.episode_id
        WHERE a.result IS NOT NULL
        GROUP BY a.survivor_id, e.season_id
      ) appearance_exits
        ON appearance_exits.survivor_id = appearances.survivor_id
       AND appearance_exits.season_id   = episodes.season_id
    SQL
  end

  # COUNT(DISTINCT episodes.id) with a per-survivor tap-out clamp on
  # continuous-story seasons. Requires that the outer query also includes the
  # appearance_exits_join. For non-continuous seasons or survivors with no
  # result recorded, every appearance episode is counted as before.
  def episodes_total_capped_sql(alias_name = "episodes_total_count")
    <<~SQL.squish
      COUNT(DISTINCT episodes.id) FILTER (
        WHERE NOT #{continuous_flag_sql}
           OR appearance_exits.exit_air_date IS NULL
           OR episodes.air_date <= appearance_exits.exit_air_date
      ) AS #{alias_name}
    SQL
  end

  # DISTINCT episodes normally; collapse to 1 per season when continuous.
  def collapsed_episodes_sql(alias_name = "episodes_collapsed_count")
    <<~SQL.squish
      COUNT(DISTINCT
        CASE
          WHEN NOT #{continuous_flag_sql}
            THEN episodes.id::text
          ELSE 'season-' || seasons.id::text
        END
      ) AS #{alias_name}
    SQL
  end

  # episodes where a source appears at least once (no quantity)
  def per_episode_presence_for_source_sql(source, alias_name = "ep_count")
    <<~SQL.squish
      COUNT(DISTINCT episodes.id)
        FILTER (WHERE appearance_items.source='#{source}') AS #{alias_name}
    SQL
  end

  # optional: collapse continuous stories to 1 per season
  def collapsed_episode_presence_for_source_sql(source, alias_name = "ep_collapsed")
    <<~SQL.squish
      COUNT(DISTINCT
        CASE
          WHEN appearance_items.source='#{source}' AND NOT #{continuous_flag_sql}
            THEN episodes.id::text
          WHEN appearance_items.source='#{source}' AND #{continuous_flag_sql}
            THEN 'season-' || seasons.id::text
        END
      ) AS #{alias_name}
    SQL
  end

  def per_episode_presence_sql(alias_name = "ep_count")
    <<~SQL.squish
      COUNT(DISTINCT episodes.id) AS #{alias_name}
    SQL
  end

  # Same, but collapse continuous stories to 1 per season
  def collapsed_episode_presence_sql(alias_name = "ep_collapsed")
    <<~SQL.squish
      COUNT(DISTINCT
        CASE
          WHEN #{continuous_flag_sql} THEN ('season-' || seasons.id::text)
          ELSE episodes.id::text
        END
      ) AS #{alias_name}
    SQL
  end

  # Count presence (NOT quantities):
  # - non-continuous: distinct episodes
  # - continuous:     distinct series
  def adjusted_presence_expr
    <<~SQL.squish
      COALESCE(
        COUNT(DISTINCT episodes.id) FILTER (WHERE NOT #{continuous_flag_sql}), 0
      )
      +
      COALESCE(
        COUNT(DISTINCT series.id)   FILTER (WHERE #{continuous_flag_sql}), 0
      )
    SQL
  end

  def adjusted_presence_sql(total_alias: "total")
    "(#{adjusted_presence_expr}) AS #{total_alias}"
  end

  def adjusted_presence_for_source_expr(source)
    <<~SQL.squish
      COALESCE(
        COUNT(DISTINCT episodes.id)
          FILTER (WHERE NOT #{continuous_flag_sql} AND appearance_items.source='#{source}'), 0
      )
      +
      COALESCE(
        COUNT(DISTINCT series.id)
          FILTER (WHERE #{continuous_flag_sql} AND appearance_items.source='#{source}'), 0
      )
    SQL
  end

  def adjusted_presence_for_source_sql(source, total_alias: "#{source}_total")
    "(#{adjusted_presence_for_source_expr(source)}) AS #{total_alias}"
  end


end
