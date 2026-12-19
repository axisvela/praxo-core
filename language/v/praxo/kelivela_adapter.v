module praxo

$if kelivela ? {
	import time
	import x.json2
	import kelivela

	pub struct KelivelaSession {
	pub mut:
		client  kelivela.Client
		sandbox json2.Any
		cleanup string
	}

	pub fn kelivela_open(endpoint string, token string, template_id string,
		template_version string, key string) !&KelivelaSession {
		if key == '' {
			return error('idempotencyKey is required')
		}
		client := kelivela.new_client(endpoint, token)!
		mut body := map[string]json2.Any{}
		body['templateId'] = json2.Any(template_id)
		body['templateVersion'] = json2.Any(template_version)
		body['ttlSeconds'] = json2.Any(60)
		body['capabilities'] = json2.Any(['files.read', 'files.write', 'commands.execute'])
		mut requirements := map[string]json2.Any{}
		requirements['network'] = json2.Any('deny')
		requirements['isolation'] = json2.Any('none')
		body['requirements'] = json2.Any(requirements)
		mut sandbox := client.create_sandbox(key, json2.Any(body))!
		obj := sandbox.as_map()
		id := (obj['id'] or { json2.Any('') }).str()
		sandbox = client.wait_sandbox(id, 30000, false)!
		return &KelivelaSession{
			client: client
			sandbox: sandbox
			cleanup: 'destroy'
		}
	}

	pub fn kelivela_tools(session &KelivelaSession) []&Tool {
		obj := session.sandbox.as_map()
		id := (obj['id'] or { json2.Any('') }).str()
		mut tools := []&Tool{}
		tools << &Tool{
			name: 'fs.read'
			description: 'Read a UTF-8 file from the remote sandbox.'
			invoke: fn [session, id] (arguments map[string]json2.Any) json2.Any {
				path := (arguments['path'] or { json2.Any('') }).str()
				data, _ := session.client.read_file(id, path) or { return json2.Any('') }
				mut out := map[string]json2.Any{}
				out['path'] = json2.Any(path)
				out['content'] = json2.Any(data)
				return json2.Any(out)
			}
		}
		tools << &Tool{
			name: 'fs.write'
			description: 'Write a UTF-8 file in the remote sandbox.'
			invoke: fn [session, id] (arguments map[string]json2.Any) json2.Any {
				path := (arguments['path'] or { json2.Any('') }).str()
				content := (arguments['content'] or { json2.Any('') }).str()
				return session.client.write_file(id, path, content.bytes()) or { json2.Any('') }
			}
		}
		tools << &Tool{
			name: 'fs.list'
			description: 'List files in a remote sandbox directory.'
			invoke: fn [session, id] (arguments map[string]json2.Any) json2.Any {
				path := (arguments['path'] or { json2.Any('') }).str()
				entries := session.client.list_entries(id, path) or { []json2.Any{} }
				mut out := map[string]json2.Any{}
				out['entries'] = json2.Any(entries)
				return json2.Any(out)
			}
		}
		tools << &Tool{
			name: 'fs.delete'
			description: 'Delete a file or directory in the remote sandbox.'
			invoke: fn [session, id] (arguments map[string]json2.Any) json2.Any {
				path := (arguments['path'] or { json2.Any('') }).str()
				recursive := (arguments['recursive'] or { json2.Any(false) }) as bool
				session.client.delete_file(id, path, recursive) or { return json2.Any('') }
				mut out := map[string]json2.Any{}
				out['path'] = json2.Any(path)
				out['status'] = json2.Any('deleted')
				return json2.Any(out)
			}
		}
		tools << &Tool{
			name: 'fs.execute'
			description: 'Execute a command in the remote sandbox.'
			invoke: fn [session, id] (arguments map[string]json2.Any) json2.Any {
				mut body := map[string]json2.Any{}
				body['kind'] = json2.Any('command')
				body['argv'] = arguments['command'] or { json2.Any([]json2.Any{}) }
				operation := session.client.submit_operation(id, '${time.now().unix_milli()}', json2.Any(body)) or {
					return json2.Any('')
				}
				op_obj := operation.as_map()
				op_id := (op_obj['id'] or { json2.Any('') }).str()
				finished := session.client.wait_operation(op_id, 35000) or { return json2.Any('') }
				return finished
			}
		}
		return tools
	}

	pub fn (session &KelivelaSession) close() !json2.Any {
		if session.cleanup == 'detach' {
			return session.sandbox
		}
		obj := session.sandbox.as_map()
		id := (obj['id'] or { json2.Any('') }).str()
		session.client.close_sandbox(id, '${time.now().unix_milli()}')!
		return session.client.wait_sandbox_closed(id, 30000)!
	}
}
