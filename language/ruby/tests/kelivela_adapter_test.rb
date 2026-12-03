sdk = ENV['KELIVELA_OPEN_SDK_PATH']
if sdk.nil? || sdk.empty?
  puts 'Ruby KELIVELA adapter test skipped (KELIVELA_OPEN_SDK_PATH not set)'
  exit 0
end
$LOAD_PATH.unshift(File.join(sdk, 'lib'))
require 'kelivela'
require_relative '../lib/praxo'

files = {}
transport = lambda do |method, url, _headers, body|
  path = URI.parse(url).path
  query = URI.parse(url).query.to_s
  target = URI.decode_www_form(query).to_h['path'].to_s
  send = ->(status, payload) { [status, payload.nil? ? '' : JSON.generate(payload)] }
  next send.call(202, { 'id' => 'sbx-1', 'state' => 'creating' }) if path == '/sandbox/v1/sandboxes'
  next send.call(200, { 'id' => 'sbx-1', 'state' => 'ready' }) if path == '/sandbox/v1/sandboxes/sbx-1'
  if path.end_with?('/files')
    if method == 'PUT'
      files[target] = JSON.parse(body)['contentBase64']
      next send.call(200, { 'path' => target, 'name' => target, 'size' => 5 })
    end
    if method == 'DELETE'
      files.delete(target)
      next send.call(204, nil)
    end
    next send.call(200, { 'path' => target, 'name' => target, 'contentBase64' => files[target] })
  end
  if path.end_with?('/entries')
    next send.call(200, { 'entries' => files.keys.map { |name| { 'path' => name, 'name' => name } } })
  end
  next send.call(202, { 'id' => 'op-1', 'sandboxId' => 'sbx-1', 'kind' => 'command', 'state' => 'queued' }) if path.end_with?('/operations')
  next send.call(200, { 'id' => 'op-1', 'sandboxId' => 'sbx-1', 'kind' => 'command',
    'state' => 'succeeded', 'exitCode' => 0, 'stdout' => 'ok' }) if path.start_with?('/sandbox/v1/operations/')
  send.call(404, { 'error' => { 'code' => 'NOT_FOUND' } })
end

client = Kelivela::Client.new('http://127.0.0.1:18080', 'token', transport: transport)
config = Praxo::Adapters::KelivelaConfig.new(
  endpoint: 'http://127.0.0.1:18080', token: 'token',
  template_id: 'reference', template_version: '1'
)
# Inject the fake client through the public constructor path.
sandbox = client.create_sandbox('create', {
  'templateId' => 'reference', 'templateVersion' => '1', 'ttlSeconds' => 60,
  'capabilities' => %w[files.read files.write commands.execute],
  'requirements' => { 'network' => 'deny', 'isolation' => 'none' }
})
session = Praxo::Adapters::KelivelaSession.new(client, sandbox, 'destroy')
tools = session.tools.to_h { |tool| [tool.name, tool] }
raise 'tools' unless tools.keys == %w[fs.read fs.write fs.list fs.delete fs.execute]
tools['fs.write'].invoke('path' => 'a.txt', 'content' => 'hello')
raise 'read' unless tools['fs.read'].invoke('path' => 'a.txt')['content'] == 'hello'
raise 'list' unless tools['fs.list'].invoke({})['entries'].length == 1
raise 'execute' unless tools['fs.execute'].invoke('command' => %w[echo ok])['stdout'] == 'ok'
tools['fs.delete'].invoke('path' => 'a.txt')
raise 'delete' unless files.empty?
config.validate
puts 'Ruby KELIVELA adapter self-test passed'
