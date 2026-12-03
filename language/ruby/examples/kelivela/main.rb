sdk = ENV['KELIVELA_OPEN_SDK_PATH']
if sdk.nil? || sdk.empty?
  warn 'set KELIVELA_OPEN_SDK_PATH to the kelivela-open Ruby sdk'
  exit 1
end
$LOAD_PATH.unshift(File.join(sdk, 'lib'))
require 'kelivela'
require_relative '../../lib/praxo'

files = {}
closed = false
transport = lambda do |method, url, _headers, body|
  uri = URI.parse(url)
  path = uri.path
  target = URI.decode_www_form(uri.query.to_s).to_h['path'].to_s
  send = ->(status, payload) { [status, payload.nil? ? '' : JSON.generate(payload)] }
  next send.call(202, { 'id' => 'sbx-demo', 'state' => 'creating' }) if path == '/sandbox/v1/sandboxes'
  if path == '/sandbox/v1/sandboxes/sbx-demo'
    next send.call(200, { 'id' => 'sbx-demo', 'state' => closed ? 'closed' : 'ready' })
  end
  if path.end_with?('/files')
    if method == 'PUT'
      payload = JSON.parse(body)
      files[target] = payload['contentBase64']
      next send.call(200, { 'path' => target, 'name' => target, 'size' => 19 })
    end
    if method == 'DELETE'
      files.delete(target)
      next send.call(204, nil)
    end
    next send.call(200, { 'path' => target, 'name' => target, 'contentBase64' => files[target] })
  end
  if path.end_with?('/entries')
    next send.call(200, {
      'entries' => files.keys.map { |name| { 'path' => name, 'name' => name } }
    })
  end
  if path.end_with?('/operations')
    next send.call(202, {
      'id' => 'op-demo', 'sandboxId' => 'sbx-demo',
      'kind' => 'command', 'state' => 'queued'
    })
  end
  if path.start_with?('/sandbox/v1/operations/')
    next send.call(200, {
      'id' => 'op-demo', 'sandboxId' => 'sbx-demo', 'kind' => 'command',
      'state' => 'succeeded', 'exitCode' => 0, 'stdout' => "ok\n"
    })
  end
  if path.end_with?('/close')
    closed = true
    next send.call(200, { 'id' => 'sbx-demo', 'state' => 'closed' })
  end
  send.call(404, { 'error' => { 'code' => 'NOT_FOUND' } })
end

client = Kelivela::Client.new('http://127.0.0.1:18080', 'demo-token', transport: transport)
sandbox = {
  'id' => 'sbx-demo', 'state' => 'ready',
  'idempotency' => 'none'
}
session = Praxo::Adapters::KelivelaSession.new(client, sandbox, 'destroy')
tools = session.tools.to_h { |tool| [tool.name, tool] }
raise 'tools' unless tools.keys == %w[fs.read fs.write fs.list fs.delete fs.execute]

tools['fs.write'].invoke('path' => 'notes.txt', 'content' => 'hello from KELIVELA')
raise 'read' unless tools['fs.read'].invoke('path' => 'notes.txt')['content'] == 'hello from KELIVELA'
raise 'list' unless tools['fs.list'].invoke({})['entries'].length == 1
raise 'execute' unless tools['fs.execute'].invoke('command' => ['sh', '-c', 'printf ok'])['stdout'] == "ok\n"

session.close
raise 'close' unless closed

puts 'kelivela example: ok'
