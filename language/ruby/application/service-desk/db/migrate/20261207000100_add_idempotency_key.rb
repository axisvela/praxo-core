class AddIdempotencyKey < ActiveRecord::Migration[8.1]
  def change
    add_column :desk_drafts, :idempotency_key, :string, limit: 120
    add_index :desk_drafts, [:tenant, :idempotency_key], unique: true
  end
end
