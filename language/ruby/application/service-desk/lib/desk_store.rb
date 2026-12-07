class DeskDraft < ActiveRecord::Base
  validates :tenant, :owner, :ticket_id, :proposal, presence: true
  validates :proposal, length: { maximum: 2000 }
end

class DeskAudit < ActiveRecord::Base
  belongs_to :desk_draft
end

module ServiceDesk
  class Denied < StandardError; end
  class Conflict < StandardError; end

  class Store
    def self.create(identity, ticket_id, proposal)
      DeskDraft.transaction do
        draft = DeskDraft.create!(tenant: identity[:tenant], owner: identity[:name],
                                 ticket_id: ticket_id, proposal: proposal)
        DeskAudit.create!(desk_draft: draft, actor: identity[:name], action: 'created')
        draft
      end
    end

    def self.review(identity, id, decision)
      raise Denied unless identity[:reviewer]
      raise ArgumentError, 'invalid decision' unless %w[approved rejected].include?(decision)

      DeskDraft.transaction do
        scope = DeskDraft.where(id: id, tenant: identity[:tenant]).where.not(owner: identity[:name])
        raise Conflict unless scope.where(state: 'pending').update_all(state: decision, updated_at: Time.now.utc) == 1

        DeskAudit.create!(desk_draft_id: id, actor: identity[:name], action: decision)
      end
    end
  end
end
