require 'tmpdir'
require 'securerandom'

directory = Dir.mktmpdir('praxo-desk')
at_exit do
  ActiveRecord::Base.connection_pool.disconnect! if defined?(ActiveRecord::Base)
  FileUtils.remove_entry(directory) if File.exist?(directory)
end
ENV['DESK_DATABASE'] = File.join(directory, 'desk.sqlite3')
ENV['DESK_ANALYST_TOKEN'] = SecureRandom.hex(32)
ENV['DESK_REVIEWER_TOKEN'] = SecureRandom.hex(32)
ENV['DESK_OTHER_TOKEN'] = SecureRandom.hex(32)
require_relative 'config/environment'
require 'rack/mock'
ActiveRecord::Migration.verbose = false
ActiveRecord::MigrationContext.new(File.join(__dir__, 'db/migrate')).migrate

request = Rack::MockRequest.new(Rails.application)

def post(request, path, body, actor = 'ANALYST')
  request.post(path, input: JSON.generate(body), 'CONTENT_TYPE' => 'application/json',
               'HTTP_AUTHORIZATION' => "Bearer #{ENV.fetch("DESK_#{actor}_TOKEN")}")
end

def reset!
  DeskAudit.delete_all
  DeskDraft.delete_all
end

def create_draft(request)
  response = post(request, '/drafts', prompt: 'Help the customer sign in.', ticket_id: 'ticket-100')
  raise "draft create failed: #{response.status} #{response.body}" unless response.status == 201
  body = JSON.parse(response.body)
  raise 'unexpected executions' unless body['executions'].zero?
  body['id']
end

reset!
id = create_draft(request)
raise 'review failed' unless post(request, "/drafts/#{id}/review", { decision: 'approved' }, 'REVIEWER').status == 200
raise 'replay must conflict' unless post(request, "/drafts/#{id}/review", { decision: 'rejected' }, 'REVIEWER').status == 409
ActiveRecord::Base.connection_pool.disconnect!
raise 'state not persisted' unless DeskDraft.find(id).state == 'approved'
raise 'audit mismatch' unless DeskAudit.count == 2

reset!
raise 'anonymous must be rejected' unless request.get('/drafts').status == 401
id = create_draft(request)
raise 'author cannot self-review' unless post(request, "/drafts/#{id}/review", { decision: 'approved' }).status == 403
raise 'unauthorized review wrote audit' unless DeskAudit.count == 1

reset!
create_draft(request)
listing = request.get('/drafts', 'HTTP_AUTHORIZATION' => "Bearer #{ENV['DESK_OTHER_TOKEN']}", 'HTTP_X_TENANT' => 'acme')
raise 'header tenant must not override token tenant' unless JSON.parse(listing.body)['drafts'] == []
raise 'cross-tenant ticket must be denied' unless post(request, '/drafts', { prompt: 'Read.', ticket_id: 'ticket-100' }, 'OTHER').status == 403

reset!
id = create_draft(request)
raise 'invalid decision must fail' unless post(request, "/drafts/#{id}/review", { decision: 'execute' }, 'REVIEWER').status == 400
raise 'empty prompt must fail' unless post(request, '/drafts', { prompt: '', ticket_id: 'ticket-100' }).status == 400
raise 'unexpected draft from invalid request' unless DeskDraft.count == 1

empty = Object.new
empty.define_singleton_method(:generate) { |_request| Praxo::Models.response(message: Praxo::Models.message_assistant('no draft')) }
begin
  ServiceDesk::Agent.propose(tenant: 'acme', ticket_id: 'ticket-100', prompt: 'help', model: empty)
  raise 'missing draft must fail'
rescue ArgumentError
end
hostile = Object.new
hostile.define_singleton_method(:generate) do |_request|
  Praxo::Models.response(message: Praxo::Models.message_assistant('', [
    Praxo::Models.tool_call(id: 'bad', name: 'execute_remediation', arguments: {})
  ]))
end
begin
  ServiceDesk::Agent.propose(tenant: 'acme', ticket_id: 'ticket-100', prompt: 'execute', model: hostile)
  raise 'forbidden tool must fail'
rescue Praxo::Error
end
raise 'failed agent wrote a draft' unless DeskDraft.count == 1

puts 'Ruby service desk: all checks passed'
