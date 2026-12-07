require 'tmpdir'
require 'securerandom'
require 'socket'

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

def post(request, path, body, actor = 'ANALYST', headers: {})
  request.post(path, input: JSON.generate(body), 'CONTENT_TYPE' => 'application/json',
               'HTTP_AUTHORIZATION' => "Bearer #{ENV.fetch("DESK_#{actor}_TOKEN")}", **headers)
end

def reset!
  DeskAudit.delete_all
  DeskDraft.delete_all
end

def create_body(request, ticket: 'ticket-100', prompt: 'Help the customer sign in.',
                actor: 'ANALYST', key: nil)
  headers = key ? { 'HTTP_IDEMPOTENCY_KEY' => key } : {}
  response = post(request, '/drafts', { prompt: prompt, ticket_id: ticket }, actor, headers: headers)
  raise "draft create failed: #{response.status} #{response.body}" unless response.status == 201
  body = JSON.parse(response.body)
  raise 'unexpected executions' unless body['executions'].zero?
  body
end

def create_draft(request, **options)
  create_body(request, **options)['id']
end

def provider_tool_call(name, arguments)
  JSON.generate(choices: [{
    message: { content: '', tool_calls: [{
      id: 'call-1', type: 'function',
      function: { name: name, arguments: JSON.generate(arguments) }
    }] },
    finish_reason: 'tool_calls'
  }])
end

def provider_content(text)
  JSON.generate(choices: [{ message: { content: text }, finish_reason: 'stop' }])
end

def with_loopback_provider(responses)
  server = TCPServer.new('127.0.0.1', 0)
  queue = Queue.new
  responses.each { |item| queue << item }
  thread = Thread.new do
    loop do
      client = server.accept
      header = +''
      while (line = client.gets) && line != "\r\n"
        header << line
      end
      length = header[/Content-Length:\s*(\d+)/i, 1].to_i
      client.read(length) if length.positive?
      body = queue.pop
      client.write("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n" \
                   "Content-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}")
      client.close
    end
  rescue IOError, Errno::EBADF
  end
  keys = %w[PRAXO_LIVE PRAXO_BASE_URL PRAXO_MODEL PRAXO_API_KEY NO_PROXY no_proxy]
  saved = ENV.to_h.slice(*keys)
  ENV['PRAXO_LIVE'] = '1'
  ENV['PRAXO_BASE_URL'] = "http://127.0.0.1:#{server.addr[1]}/v1"
  ENV['PRAXO_MODEL'] = 'fixture'
  ENV['PRAXO_API_KEY'] = ''
  ENV['NO_PROXY'] = ENV['no_proxy'] = '127.0.0.1,localhost'
  yield
ensure
  thread&.kill
  server&.close
  keys.each { |key| ENV.delete(key) }
  saved.each { |key, value| ENV[key] = value }
end

reset!
id = create_draft(request)
raise 'review failed' unless post(request, "/drafts/#{id}/review", { decision: 'approved' }, 'REVIEWER').status == 200
raise 'replay must conflict' unless post(request, "/drafts/#{id}/review", { decision: 'rejected' }, 'REVIEWER').status == 409
ActiveRecord::Base.connection_pool.disconnect!
raise 'state not persisted' unless DeskDraft.find(id).state == 'approved'
raise 'audit mismatch' unless DeskAudit.count == 2

reset!
first = create_body(request, key: 'create-1')
second = create_body(request, key: 'create-1', prompt: 'Different prompt with the same key.')
raise 'idempotent create returned a different draft' unless first['id'] == second['id']
raise 'first create must not be replayed' unless first['replayed'] == false
raise 'second create must be replayed' unless second['replayed'] == true
raise 'idempotent create duplicated draft/audit' unless DeskDraft.count == 1 && DeskAudit.count == 1
id = first['id']
approved = post(request, "/drafts/#{id}/review", { decision: 'approved' }, 'REVIEWER')
raise 'review failed' unless approved.status == 200 && JSON.parse(approved.body)['replayed'] == false
replay = post(request, "/drafts/#{id}/review", { decision: 'approved' }, 'REVIEWER')
raise 'same review must replay' unless replay.status == 200 && JSON.parse(replay.body)['replayed'] == true
raise 'replayed review wrote audit' unless DeskAudit.count == 2
raise 'different review must conflict' unless post(request, "/drafts/#{id}/review", { decision: 'rejected' }, 'REVIEWER').status == 409

reset!
acme = create_body(request, key: 'shared-key')
beta = create_body(request, ticket: 'ticket-200', prompt: 'Help beta.', actor: 'OTHER', key: 'shared-key')
raise 'idempotency key leaked across tenants' if acme['id'] == beta['id']
raise 'tenant-scoped keys were not stored' unless DeskDraft.count == 2
raise 'long key must fail' unless post(request, '/drafts', { prompt: 'Help.', ticket_id: 'ticket-100' },
                                       'ANALYST', headers: { 'HTTP_IDEMPOTENCY_KEY' => 'x' * 121 }).status == 400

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

reset!
with_loopback_provider([
  provider_tool_call('read_ticket', { 'ticket_id' => 'ticket-100' }),
  provider_tool_call('draft_resolution', {
    'ticket_id' => 'ticket-100', 'review_only' => true,
    'proposal' => 'Check reset token expiry and prepare a customer reply.'
  }),
  provider_content('Resolution ready for human review.')
]) do
  live = ServiceDesk::Agent.propose(tenant: 'acme', ticket_id: 'ticket-100', prompt: 'help')
  raise 'loopback provider draft missing' unless live[:proposal].to_s.include?('reset token')
  raise 'loopback provider trace mismatch' unless live[:trace] == %w[read_ticket draft_resolution]
end

with_loopback_provider([
  provider_tool_call('execute_remediation', { 'ticket_id' => 'ticket-100' })
]) do
  denied = false
  begin
    ServiceDesk::Agent.propose(tenant: 'acme', ticket_id: 'ticket-100', prompt: 'execute')
  rescue Praxo::Error, StandardError
    denied = true
  end
  raise 'loopback provider was not denied' unless denied
end

puts 'Ruby service desk: all checks passed'
