class DeskDraft < ActiveRecord::Base
  validates :tenant, :owner, :ticket_id, :proposal, presence: true
  validates :proposal, length: { maximum: 2000 }
  validates :idempotency_key, length: { maximum: 120 }, allow_nil: true
end

class DeskAudit < ActiveRecord::Base
  belongs_to :desk_draft
end

module ServiceDesk
  class Denied < StandardError; end
  class Conflict < StandardError; end

  class Store
    def self.find_by_key(tenant, key)
      return nil if key.to_s.empty?

      DeskDraft.find_by(tenant: tenant, idempotency_key: key)
    end

    def self.create(identity, ticket_id, proposal, idempotency_key: nil)
      existing = find_by_key(identity[:tenant], idempotency_key)
      return [existing, true] if existing

      DeskDraft.transaction do
        draft = DeskDraft.create!(tenant: identity[:tenant], owner: identity[:name],
                                  ticket_id: ticket_id, proposal: proposal,
                                  idempotency_key: idempotency_key)
        DeskAudit.create!(desk_draft: draft, actor: identity[:name], action: 'created')
        [draft, false]
      end
    rescue ActiveRecord::RecordNotUnique
      existing = find_by_key(identity[:tenant], idempotency_key)
      raise unless existing

      [existing, true]
    end

    def self.review(identity, id, decision)
      raise Denied unless identity[:reviewer]
      raise ArgumentError, 'invalid decision' unless %w[approved rejected].include?(decision)

      DeskDraft.transaction do
        scope = DeskDraft.where(id: id, tenant: identity[:tenant]).where.not(owner: identity[:name])
        if scope.where(state: 'pending').update_all(state: decision, updated_at: Time.now.utc) == 1
          DeskAudit.create!(desk_draft_id: id, actor: identity[:name], action: decision)
          return false
        end

        draft = DeskDraft.find_by(id: id, tenant: identity[:tenant])
        raise Conflict if draft.nil? || draft.owner == identity[:name]
        return true if draft.state == decision

        raise Conflict
      end
    end
  end
end
