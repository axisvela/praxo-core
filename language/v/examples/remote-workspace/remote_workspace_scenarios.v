import encoding.base64
import json
import net.http
import net.urllib
import os
import rand
import time

const terminal = ['succeeded', 'failed', 'canceled', 'outcome_unknown']

struct ErrorDetail {
pub:
	code    string
	message string
}

struct ErrorEnvelope {
	failure ErrorDetail @[json: 'error']
}

struct CreateSessionRequest {
	idempotency_key string   @[json: 'idempotencyKey']
	ttl_ms          int      @[json: 'ttlMs']
	capabilities    []string
}

struct SubmitCommandRequest {
	idempotency_key string   @[json: 'idempotencyKey']
	argv            []string
	timeout_ms      int      @[json: 'timeoutMs']
	max_output      int      @[json: 'maxOutputBytes']
}

struct CreateSessionResponse {
	id           string
	state        string
	capabilities []string
}

struct OperationResponse {
	id        string
	session   string @[json: 'sessionId']
	state     string
	stdout    string
	stderr    string
	exit_code ?int         @[json: 'exitCode']
	failure   ?ErrorDetail @[json: 'error']
}

struct FileEntry {
	path   string
	name   string
	is_dir bool @[json: 'isDir']
	size   int
}

struct FileResponse {
	path           string
	name           string
	size           int
	version        string
	content_base64 string @[json: 'contentBase64']
}

struct ListResponse {
	entries []FileEntry
}

struct ReadResult {
	data  string
	entry FileResponse
}

struct WriteFileRequest {
	content_base64 string @[json: 'contentBase64']
}

struct Config {
	endpoint        string
	session_mode    string
	session_id      string
	ttl             f64
	cleanup         string
	files           string
	execute         bool
	network         string
	command_timeout f64
	max_output      int
}

struct Client {
	base  string
	token string
}

struct Step {
	op             string
	path           string
	content_base64 string @[json: 'contentBase64']
	error_code     string @[json: 'errorCode']
	paths          []string
	argv           []string
	stdout         string
	exit_code      ?int   @[json: 'exitCode']
	state          string
}

struct Scenario {
	id    string
	steps []Step
}

struct Fixture {
	scenarios []Scenario
}

fn fail(code string, message string) IError {
	return error('${code}|${message}')
}

fn code_of(err IError) string {
	return err.msg().split('|')[0]
}

fn config(endpoint string) Config {
	return Config{
		endpoint: endpoint
		session_mode: 'create'
		session_id: ''
		ttl: 60
		cleanup: 'destroy'
		files: 'read-write'
		execute: true
		network: 'deny'
		command_timeout: 30
		max_output: 1 << 20
	}
}

fn validate(value Config) ! {
	parts := value.endpoint.split('://')
	if parts.len != 2 {
		return fail('INVALID_ARGUMENT', 'endpoint is not a valid URL')
	}
	scheme := parts[0]
	rest := parts[1]
	if scheme != 'http' && scheme != 'https' {
		return fail('INVALID_ARGUMENT', 'unsupported endpoint scheme')
	}
	if rest.contains('@') || rest.contains('?') || rest.contains('#') {
		return fail('INVALID_ARGUMENT', 'endpoint must not embed credentials, query, or fragment')
	}
	authority := rest.split('/')[0]
	if authority == '' {
		return fail('INVALID_ARGUMENT', 'endpoint host is required')
	}
	host := authority.split(':')[0]
	if scheme == 'http' && host != 'localhost' && host != '::1' && !host.starts_with('127.') {
		return fail('INVALID_ARGUMENT', 'plain http is limited to loopback')
	}
	if value.session_mode != 'create' && value.session_mode != 'attach' {
		return fail('INVALID_ARGUMENT', 'unsupported session mode')
	}
	if value.session_mode == 'create' && value.session_id != '' {
		return fail('INVALID_ARGUMENT', 'create mode must not set a session id')
	}
	if value.session_mode == 'attach' && value.session_id == '' {
		return fail('INVALID_ARGUMENT', 'attach mode requires a session id')
	}
	if value.ttl <= 0 || value.ttl > 86400 {
		return fail('INVALID_ARGUMENT', 'ttl is out of range')
	}
	if value.cleanup != 'destroy' && value.cleanup != 'detach' {
		return fail('INVALID_ARGUMENT', 'unsupported cleanup')
	}
	if value.files != 'read' && value.files != 'read-write' {
		return fail('INVALID_ARGUMENT', 'unsupported files mode')
	}
	if value.network != 'deny' {
		return fail('INVALID_ARGUMENT', 'only network deny is supported')
	}
	if value.command_timeout <= 0 || value.command_timeout > 3600 {
		return fail('INVALID_ARGUMENT', 'command timeout is out of range')
	}
	if value.max_output <= 0 || value.max_output > (16 << 20) {
		return fail('INVALID_ARGUMENT', 'max output bytes is out of range')
	}
}

fn new_client(base string, token string) Client {
	return Client{
		base: base.trim_right('/')
		token: token
	}
}

fn (client Client) request(method http.Method, path string, query string, body string, key string) !http.Response {
	mut url := client.base + '/workspace/v1' + path
	if query != '' {
		url += '?' + query
	}
	mut headers := http.new_header(key: .content_type, value: 'application/json')
	headers.add(.authorization, 'Bearer ${client.token}')
	if key != '' {
		headers.add_custom('Idempotency-Key', key) or {
			return fail('UNAVAILABLE', err.msg())
		}
	}
	response := http.fetch(
		url: url
		method: method
		data: body
		header: headers
	) or {
		return fail('UNAVAILABLE', 'request failed: ${err.msg()}')
	}
	if response.status_code >= 300 {
		envelope := json.decode(ErrorEnvelope, response.body) or {
			return fail(http_status_code(response.status_code), 'unexpected status ${response.status_code}')
		}
		code := if envelope.failure.code != '' { envelope.failure.code } else { http_status_code(response.status_code) }
		return fail(code, envelope.failure.message)
	}
	return response
}

fn http_status_code(status int) string {
	return match status {
		400 { 'INVALID_ARGUMENT' }
		401 { 'UNAUTHENTICATED' }
		403 { 'PERMISSION_DENIED' }
		404 { 'NOT_FOUND' }
		409 { 'CONFLICT' }
		422 { 'CAPABILITY_UNSUPPORTED' }
		429 { 'RESOURCE_EXHAUSTED' }
		503 { 'UNAVAILABLE' }
		504 { 'DEADLINE_EXCEEDED' }
		else { 'UNAVAILABLE' }
	}
}

fn (client Client) open(value Config, idempotency_key string) !string {
	validate(value)!
	if value.session_mode == 'attach' {
		response := client.request(.post, '/sessions/${urllib.query_escape(value.session_id)}/attach', '', '', '')!
		created := json.decode(CreateSessionResponse, response.body) or {
			return fail('UNAVAILABLE', 'invalid session response')
		}
		return created.id
	}
	mut capabilities := ['files.read']
	if value.files == 'read-write' {
		capabilities << 'files.write'
	}
	if value.execute {
		capabilities << 'commands.execute'
	}
	body := json.encode(CreateSessionRequest{
		idempotency_key: idempotency_key
		ttl_ms: int(value.ttl * 1000)
		capabilities: capabilities
	})
	response := client.request(.post, '/sessions', '', body, idempotency_key)!
	created := json.decode(CreateSessionResponse, response.body) or {
		return fail('UNAVAILABLE', 'invalid session response')
	}
	return created.id
}

fn (client Client) submit_command(session_id string, request SubmitCommandRequest) !OperationResponse {
	body := json.encode(request)
	response := client.request(.post, '/sessions/${urllib.query_escape(session_id)}/operations', '', body, request.idempotency_key)!
	return json.decode(OperationResponse, response.body) or {
		fail('UNAVAILABLE', 'invalid operation response')
	}
}

fn (client Client) get_operation(id string) !OperationResponse {
	response := client.request(.get, '/operations/${urllib.query_escape(id)}', '', '', '')!
	return json.decode(OperationResponse, response.body) or {
		fail('UNAVAILABLE', 'invalid operation response')
	}
}

fn (client Client) cancel(id string, key string) ! {
	client.request(.post, '/operations/${urllib.query_escape(id)}/cancel', '', '', key)!
}

fn (client Client) close_session(id string, key string) ! {
	client.request(.post, '/sessions/${urllib.query_escape(id)}/close', '', '', key)!
}

fn (client Client) read_file(session_id string, path string) !ReadResult {
	response := client.request(.get, '/sessions/${urllib.query_escape(session_id)}/files', 'path=${urllib.query_escape(path)}', '', '')!
	entry := json.decode(FileResponse, response.body) or {
		return fail('UNAVAILABLE', 'invalid file response')
	}
	return ReadResult{
		data: base64.decode(entry.content_base64).bytestr()
		entry: entry
	}
}

fn (client Client) write_file(session_id string, path string, data []u8) !FileResponse {
	body := json.encode(WriteFileRequest{ content_base64: base64.encode(data) })
	response := client.request(.put, '/sessions/${urllib.query_escape(session_id)}/files', 'path=${urllib.query_escape(path)}', body, '')!
	return json.decode(FileResponse, response.body) or {
		fail('UNAVAILABLE', 'invalid file response')
	}
}

fn (client Client) delete_file(session_id string, path string) ! {
	client.request(.delete, '/sessions/${urllib.query_escape(session_id)}/files', 'path=${urllib.query_escape(path)}', '', '')!
}

fn (client Client) list_entries(session_id string, path string) ![]FileEntry {
	response := client.request(.get, '/sessions/${urllib.query_escape(session_id)}/entries', 'path=${urllib.query_escape(path)}', '', '')!
	list := json.decode(ListResponse, response.body) or {
		return fail('UNAVAILABLE', 'invalid entries response')
	}
	return list.entries
}

fn (client Client) run(session_id string, argv []string) !OperationResponse {
	if argv.len == 0 {
		return fail('INVALID_ARGUMENT', 'argv is required')
	}
	mut operation := client.submit_command(session_id, SubmitCommandRequest{
		idempotency_key: operation_key('run')
		argv: argv
		timeout_ms: 30000
		max_output: 1 << 20
	})!
	deadline := time.now().unix() + 35
	for operation.state !in terminal {
		if time.now().unix() > deadline {
			client.cancel(operation.id, operation_key('cancel')) or {}
			return fail('OUTCOME_UNKNOWN', 'command did not finish')
		}
		time.sleep(10 * time.millisecond)
		operation = client.get_operation(operation.id)!
	}
	if operation.state != 'succeeded' {
		mut code := 'UNAVAILABLE'
		if failure := operation.failure {
			code = failure.code
		}
		return fail(code, 'operation ended ${operation.state}')
	}
	return operation
}

fn operation_key(prefix string) string {
	return '${prefix}-${time.now().unix()}-${rand.u32()}'
}

fn run_step(id string, step Step, client Client, session string) ! {
	match step.op {
		'write' {
			data := base64.decode(step.content_base64)
			if step.error_code != '' {
				client.write_file(session, step.path, data) or {
					if code_of(err) != step.error_code {
						return err
					}
					return
				}
				return fail('UNAVAILABLE', 'expected error ${step.error_code}')
			}
			client.write_file(session, step.path, data)!
		}
		'read' {
			if step.error_code != '' {
				client.read_file(session, step.path) or {
					if code_of(err) != step.error_code {
						return err
					}
					return
				}
				return fail('UNAVAILABLE', 'expected error ${step.error_code}')
			}
			result := client.read_file(session, step.path)!
			expected := base64.decode(step.content_base64).bytestr()
			if result.data != expected {
				return fail('UNAVAILABLE', 'file content differs')
			}
		}
		'list' {
			entries := client.list_entries(session, step.path)!
			paths := entries.map(it.path)
			if paths != step.paths {
				return fail('UNAVAILABLE', 'paths differ')
			}
		}
		'delete' {
			client.delete_file(session, step.path)!
		}
		'run' {
			result := client.run(session, step.argv)!
			state := if step.state != '' { step.state } else { 'succeeded' }
			if result.state != state {
				return fail('UNAVAILABLE', 'state differs')
			}
			if exit_code := step.exit_code {
				result_exit := result.exit_code or { -1 }
				if result_exit != exit_code {
					return fail('UNAVAILABLE', 'exit code differs')
				}
			}
			if step.stdout != '' && result.stdout != step.stdout {
				return fail('UNAVAILABLE', 'stdout differs')
			}
		}
		'idempotent' {
			request := SubmitCommandRequest{
				idempotency_key: '${id}-key'
				argv: step.argv
				timeout_ms: 30000
				max_output: 1 << 20
			}
			first := client.submit_command(session, request)!
			second := client.submit_command(session, request)!
			if first.id != second.id {
				return fail('UNAVAILABLE', 'idempotent operation id changed')
			}
		}
		else {
			return fail('UNAVAILABLE', 'unknown scenario operation ${step.op}')
		}
	}
}

fn run_scenario(scenario Scenario, client Client, session string) ! {
	for step in scenario.steps {
		run_step(scenario.id, step, client, session)!
	}
}

fn main() {
	args := os.args[1..]
	if args.len < 3 {
		eprintln('usage: remote_workspace_scenarios <baseUrl> <token> <scenarios.json>')
		exit(2)
	}
	body := os.read_file(args[2]) or {
		eprintln('cannot read scenarios: ${err.msg()}')
		exit(2)
	}
	fixture := json.decode(Fixture, body) or {
		eprintln('invalid scenarios: ${err.msg()}')
		exit(2)
	}
	client := new_client(args[0], args[1])
	value := config(args[0])
	validate(value) or {
		eprintln(err.msg())
		exit(2)
	}
	session := client.open(value, 'scenario-session') or {
		eprintln(err.msg())
		exit(2)
	}
	mut failures := 0
	for scenario in fixture.scenarios {
		run_scenario(scenario, client, session) or {
			failures++
			eprintln('FAIL ${scenario.id}: ${err.msg()}')
			continue
		}
		println('PASS ${scenario.id}')
	}
	client.close_session(session, 'scenario-close') or {}
	exit(if failures == 0 { 0 } else { 1 })
}
