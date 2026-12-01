require "base64"
require "json"
require "net/http"
require "securerandom"
require "uri"

TERMINAL = %w[succeeded failed canceled outcome_unknown].freeze

class RemoteError < StandardError
  attr_reader :code

  def initialize(code, message)
    super("remote workspace: #{code}: #{message}")
    @code = code
  end
end

class Config
  attr_accessor :session_mode, :session_id, :ttl, :cleanup, :files, :execute,
                :network, :command_timeout, :max_output_bytes

  def initialize(endpoint)
    @endpoint = endpoint
    @session_mode = "create"
    @session_id = ""
    @ttl = 60
    @cleanup = "destroy"
    @files = "read-write"
    @execute = true
    @network = "deny"
    @command_timeout = 30
    @max_output_bytes = 1 << 20
  end

  def validate
    uri = begin
      URI.parse(@endpoint)
    rescue URI::InvalidURIError
      raise RemoteError.new("INVALID_ARGUMENT", "endpoint is not a valid URL")
    end
    unless %w[http https].include?(uri.scheme)
      raise RemoteError.new("INVALID_ARGUMENT", "unsupported endpoint scheme")
    end
    raise RemoteError.new("INVALID_ARGUMENT", "endpoint host is required") if uri.host.nil?
    if uri.userinfo || uri.query || uri.fragment
      raise RemoteError.new("INVALID_ARGUMENT", "endpoint must not embed credentials, query, or fragment")
    end
    if uri.scheme == "http" && !loopback?(uri.host)
      raise RemoteError.new("INVALID_ARGUMENT", "plain http is limited to loopback")
    end
    unless %w[create attach].include?(@session_mode)
      raise RemoteError.new("INVALID_ARGUMENT", "unsupported session mode")
    end
    if @session_mode == "create" && !@session_id.empty?
      raise RemoteError.new("INVALID_ARGUMENT", "create mode must not set a session id")
    end
    if @session_mode == "attach" && @session_id.empty?
      raise RemoteError.new("INVALID_ARGUMENT", "attach mode requires a session id")
    end
    unless @ttl.positive? && @ttl <= 86_400
      raise RemoteError.new("INVALID_ARGUMENT", "ttl is out of range")
    end
    unless %w[destroy detach].include?(@cleanup)
      raise RemoteError.new("INVALID_ARGUMENT", "unsupported cleanup")
    end
    if @session_mode == "create" && @cleanup != "destroy"
      raise RemoteError.new("INVALID_ARGUMENT", "created sessions must be destroyed")
    end
    unless %w[read read-write].include?(@files)
      raise RemoteError.new("INVALID_ARGUMENT", "unsupported files mode")
    end
    raise RemoteError.new("INVALID_ARGUMENT", "only network deny is supported") unless @network == "deny"
    unless @command_timeout.positive? && @command_timeout <= 3600
      raise RemoteError.new("INVALID_ARGUMENT", "command timeout is out of range")
    end
    unless @max_output_bytes.positive? && @max_output_bytes <= (16 << 20)
      raise RemoteError.new("INVALID_ARGUMENT", "max output bytes is out of range")
    end
  end

  private

  def loopback?(host)
    host == "localhost" || host == "::1" || host.start_with?("127.")
  end
end

class Client
  def initialize(base, token)
    @base = base.sub(%r{/+\z}, "")
    @token = token
  end

  def open(config, idempotency_key)
    config.validate
    if config.session_mode == "attach"
      attached = request("POST", "/sessions/#{encode(config.session_id)}/attach")
      return attached["id"]
    end
    capabilities = ["files.read"]
    capabilities << "files.write" if config.files == "read-write"
    capabilities << "commands.execute" if config.execute
    body = {
      "idempotencyKey" => idempotency_key,
      "ttlMs" => (config.ttl * 1000).to_i,
      "capabilities" => capabilities
    }
    create_session(body)["id"]
  end

  def create_session(body)
    key = body["idempotencyKey"].to_s
    raise RemoteError.new("INVALID_ARGUMENT", "idempotency key is required") if key.empty?
    request("POST", "/sessions", body: body, key: key)
  end

  def submit_command(session_id, body)
    key = body["idempotencyKey"].to_s
    raise RemoteError.new("INVALID_ARGUMENT", "idempotency key is required") if key.empty?
    request("POST", "/sessions/#{encode(session_id)}/operations", body: body, key: key)
  end

  def get_operation(id)
    request("GET", "/operations/#{encode(id)}")
  end

  def cancel(id, key)
    request("POST", "/operations/#{encode(id)}/cancel", key: key)
  end

  def close_session(id, key)
    request("POST", "/sessions/#{encode(id)}/close", key: key)
  end

  def read_file(session_id, path)
    payload = request("GET", "/sessions/#{encode(session_id)}/files", query: { "path" => path })
    [Base64.strict_decode64(payload["contentBase64"].to_s), payload]
  end

  def write_file(session_id, path, data)
    body = { "contentBase64" => Base64.strict_encode64(data) }
    request("PUT", "/sessions/#{encode(session_id)}/files", query: { "path" => path }, body: body)
  end

  def delete_file(session_id, path)
    request("DELETE", "/sessions/#{encode(session_id)}/files", query: { "path" => path })
  end

  def list_entries(session_id, path)
    payload = request("GET", "/sessions/#{encode(session_id)}/entries", query: { "path" => path })
    payload.fetch("entries", [])
  end

  def run(session_id, argv)
    raise RemoteError.new("INVALID_ARGUMENT", "argv is required") if argv.empty?
    body = {
      "idempotencyKey" => SecureRandom.hex(16),
      "argv" => argv,
      "timeoutMs" => 30_000,
      "maxOutputBytes" => 1 << 20
    }
    operation = submit_command(session_id, body)
    deadline = Time.now + 35
    until TERMINAL.include?(operation["state"])
      if Time.now > deadline
        begin
          cancel(operation["id"], SecureRandom.hex(16))
        rescue RemoteError
          nil
        end
        raise RemoteError.new("OUTCOME_UNKNOWN", "command did not finish")
      end
      sleep 0.01
      operation = get_operation(operation["id"])
    end
    if operation["state"] != "succeeded"
      code = operation.dig("error", "code") || "UNAVAILABLE"
      raise RemoteError.new(code, "operation ended #{operation["state"]}")
    end
    operation
  end

  private

  def request(method, path, query: nil, body: nil, key: nil)
    uri = URI.parse("#{@base}/workspace/v1#{path}")
    uri.query = URI.encode_www_form(query) if query
    request_class = {
      "GET" => Net::HTTP::Get,
      "POST" => Net::HTTP::Post,
      "PUT" => Net::HTTP::Put,
      "DELETE" => Net::HTTP::Delete
    }.fetch(method)
    http_request = request_class.new(uri)
    http_request["Authorization"] = "Bearer #{@token}"
    http_request["Idempotency-Key"] = key if key
    if body
      http_request["Content-Type"] = "application/json"
      http_request.body = JSON.generate(body)
    end
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = uri.scheme == "https"
    http.open_timeout = 10
    http.read_timeout = 10
    response = http.request(http_request)
    status = response.code.to_i
    raise http_error(status, response.body.to_s) if status >= 300
    response.body.nil? || response.body.empty? ? {} : JSON.parse(response.body)
  end

  def http_error(status, body)
    payload = JSON.parse(body) rescue nil
    if payload.is_a?(Hash) && payload["error"].is_a?(Hash)
      detail = payload["error"]
      return RemoteError.new(detail["code"] || "UNAVAILABLE", detail["message"].to_s)
    end
    code = {
      400 => "INVALID_ARGUMENT",
      401 => "UNAUTHENTICATED",
      403 => "PERMISSION_DENIED",
      404 => "NOT_FOUND",
      409 => "CONFLICT",
      422 => "CAPABILITY_UNSUPPORTED",
      429 => "RESOURCE_EXHAUSTED",
      503 => "UNAVAILABLE",
      504 => "DEADLINE_EXCEEDED"
    }.fetch(status, "UNAVAILABLE")
    RemoteError.new(code, "unexpected status #{status}")
  end

  def encode(value)
    URI.encode_www_form_component(value)
  end
end

def expect_error(code)
  yield
  raise "expected error #{code}"
rescue RemoteError => error
  raise "error #{error.code} != #{code}" unless error.code == code
end

def run_step(scenario_id, step, client, session)
  operation = step["op"]
  expected_error = step["errorCode"]
  case operation
  when "write"
    data = Base64.strict_decode64(step["contentBase64"])
    if expected_error
      expect_error(expected_error) { client.write_file(session, step["path"], data) }
    else
      client.write_file(session, step["path"], data)
    end
  when "read"
    if expected_error
      expect_error(expected_error) { client.read_file(session, step["path"]) }
    else
      actual, = client.read_file(session, step["path"])
      expected = Base64.strict_decode64(step["contentBase64"])
      raise "file content differs" unless actual == expected
    end
  when "list"
    paths = client.list_entries(session, step["path"].to_s).map { |entry| entry["path"] }
    raise "paths #{paths.inspect} != #{step["paths"].inspect}" unless paths == step["paths"]
  when "delete"
    client.delete_file(session, step["path"])
  when "run"
    result = client.run(session, step["argv"])
    raise "state differs" unless result["state"] == (step["state"] || "succeeded")
    if step.key?("exitCode") && result["exitCode"] != step["exitCode"]
      raise "exit code differs"
    end
    if step.key?("stdout") && result["stdout"] != step["stdout"]
      raise "stdout differs"
    end
  when "idempotent"
    body = { "idempotencyKey" => "#{scenario_id}-key", "argv" => step["argv"] }
    first = client.submit_command(session, body)
    second = client.submit_command(session, body)
    raise "idempotent operation id changed" unless first["id"] == second["id"]
  else
    raise "unknown scenario operation #{operation}"
  end
end

def run
  args = ARGV
  raise "usage: remote_workspace_scenarios.rb <baseUrl> <token> <scenarios.json>" if args.length < 3
  fixture = JSON.parse(File.read(args[2]))
  client = Client.new(args[0], args[1])
  config = Config.new(args[0])
  config.validate
  session = client.open(config, "scenario-session")
  failures = 0
  begin
    fixture.fetch("scenarios", []).each do |scenario|
      id = scenario["id"]
      begin
        scenario.fetch("steps", []).each { |step| run_step(id, step, client, session) }
        puts "PASS #{id}"
      rescue StandardError => error
        failures += 1
        puts "FAIL #{id}: #{error.message}"
      end
    end
  ensure
    begin
      client.close_session(session, "scenario-close")
    rescue RemoteError
      nil
    end
  end
  exit(failures.zero? ? 0 : 1)
end

run
