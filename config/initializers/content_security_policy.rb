# config/initializers/content_security_policy.rb
#
# Non-ad pages (admin, forum, auth, errors) keep a per-request nonce in
# script-src (see the nonce settings at the bottom). The layout still stamps
# that nonce on the gtag.js loader, its inline config, the Raptive head/email
# tags and the importmap scripts. Ad-bearing public pages drop the nonce and
# add 'unsafe-inline' in ApplicationController so Google/Raptive friendly
# iframes can run the inline scripts they inherit from this policy.
#
# `:https` is deliberately still in script-src/connect-src/img-src/style-src/font-src: ad
# scripts load further scripts from a changing set of Google / bidder hosts at runtime, and
# the nonce alone does not cover them (no 'strict-dynamic'). Dropping `:https` from
# script-src needs a Report-Only run on production traffic first.
#
# Baseline frame-src does NOT include `:https` — list every iframe host explicitly.
# worker-src and media-src are set here so they do not fall back to default-src 'self'.
# Ad-bearing public pages loosen frame-src / worker-src / media-src and add
# 'unsafe-eval' plus 'unsafe-inline' in ApplicationController: Raptive
# SafeFrames, identity/bidder iframes, blob workers, the video player, and
# same-origin Google ad iframes load from a rotating set of hosts that a
# static allowlist cannot keep up with.
Rails.application.configure do
  config.content_security_policy do |p|
    p.default_src :self
    p.script_src  :self, :https,
                  'https://www.googletagmanager.com',
                  'https://www.google-analytics.com',
                  'https://analytics.google.com',
                  'https://fundingchoicesmessages.google.com',
                  'https://pagead2.googlesyndication.com',
                  'https://googleads.g.doubleclick.net',
                  'https://securepubads.g.doubleclick.net',
                  'https://ads.adthrive.com',
                  'https://ads.rapt-c-0.net',
                  'https://ads.rapt-c-1.net'
    p.style_src   :self, :https, :unsafe_inline
    p.img_src     :self, :https, :data,
                  'https://www.google-analytics.com',
                  'https://www.googletagmanager.com',
                  'https://www.google.com',
                  'https://ads.adthrive.com',
                  'https://ads.rapt-c-0.net',
                  'https://ads.rapt-c-1.net'
    p.frame_src   :self,
                  'https://www.googletagmanager.com',
                  'https://fundingchoicesmessages.google.com',
                  'https://googleads.g.doubleclick.net',
                  'https://securepubads.g.doubleclick.net',
                  'https://www.google.com',
                  'https://ads.adthrive.com',
                  'https://ads.rapt-c-0.net',
                  'https://ads.rapt-c-1.net',
                  'https://track.adthrive.com'
    p.font_src    :self, :https, :data
    p.connect_src :self, :https,
                  'https://www.googletagmanager.com',
                  'https://www.google-analytics.com',
                  'https://region1.google-analytics.com',
                  'https://analytics.google.com',
                  'https://region1.analytics.google.com',
                  'https://www.google.com',
                  'https://stats.g.doubleclick.net',
                  'https://fundingchoicesmessages.google.com',
                  'https://pagead2.googlesyndication.com',
                  'https://securepubads.g.doubleclick.net',
                  'https://ads.adthrive.com',
                  'https://ads.rapt-c-0.net',
                  'https://ads.rapt-c-1.net'
    p.worker_src  :self
    p.media_src   :self
  end
end

# Keep these (do NOT hardcode a nonce string)
Rails.application.config.content_security_policy_nonce_generator  = ->(_req) { SecureRandom.base64(16) }
Rails.application.config.content_security_policy_nonce_directives = %w(script-src)
