class CreateReviews < ActiveRecord::Migration[8.1]
  def change
    create_table :desk_drafts do |table|
      table.string :tenant, null: false
      table.string :owner, null: false
      table.string :ticket_id, null: false
      table.text :proposal, null: false
      table.string :state, null: false, default: 'pending'
      table.timestamps
    end
    add_index :desk_drafts, [:tenant, :state]
    create_table :desk_audits do |table|
      table.references :desk_draft, null: false, foreign_key: true
      table.string :actor, null: false
      table.string :action, null: false
      table.timestamps
    end
  end
end
