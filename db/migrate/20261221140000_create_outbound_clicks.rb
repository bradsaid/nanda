# First-party count of clicks on links that leave this site.
# Deliberately anonymous: no IP, no user agent, no visitor or session id.
class CreateOutboundClicks < ActiveRecord::Migration[8.0]
  def change
    create_table :outbound_clicks do |t|
      t.string  :destination_url,  null: false
      t.string  :destination_host, null: false
      t.string  :destination_path
      t.string  :referring_path
      t.string  :link_text
      t.boolean :is_mobile, null: false, default: false
      t.datetime :created_at, null: false, default: -> { "CURRENT_TIMESTAMP" }
    end
    add_index :outbound_clicks, :created_at
    add_index :outbound_clicks, :destination_host
    add_index :outbound_clicks, :referring_path
  end
end
