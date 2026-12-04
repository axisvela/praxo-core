module main

import x.json2
import kelivela
import praxo

fn transport(method string, url string, headers map[string]string, body string) !(int, string) {
	path := url.all_before('?').replace('http://127.0.0.1:18080/sandbox/v1', '')
	target := if url.contains('path=') { url.all_after('path=').all_before('&') } else { '' }
	if method == 'POST' && path == '/sandboxes' {
		return 202, '{"id":"sbx-demo","state":"creating"}'
	}
	if method == 'GET' && path == '/sandboxes/sbx-demo' {
		return 200, '{"id":"sbx-demo","state":"ready"}'
	}
	if method == 'PUT' && path.ends_with('/files') {
		return 200, '{"path":"${target}","name":"${target}","size":19}'
	}
	if method == 'GET' && path.ends_with('/files') {
		return 404, '{"error":{"code":"NOT_FOUND"}}'
	}
	if method == 'POST' && path.ends_with('/operations') {
		return 202, '{"id":"op-demo","state":"queued"}'
	}
	if method == 'GET' && path.starts_with('/operations/') {
		return 200, '{"id":"op-demo","state":"succeeded","exitCode":0,"stdout":"ok\\n"}'
	}
	return 404, '{"error":{"code":"NOT_FOUND"}}'
}

fn main() {
	client := kelivela.new_client('http://127.0.0.1:18080', 'demo-token', transport)!
	mut sandbox := map[string]json2.Any{}
	sandbox['id'] = json2.Any('sbx-demo')
	session := &praxo.KelivelaSession{
		client: client
		sandbox: json2.Any(sandbox)
		cleanup: 'destroy'
	}
	tools := praxo.kelivela_tools(session)
	assert tools.len == 5
	write := tools[1]
	assert write.name == 'fs.write'
	mut write_args := map[string]json2.Any{}
	write_args['path'] = json2.Any('notes.txt')
	write_args['content'] = json2.Any('hello from KELIVELA')
	write.invoke(write_args)
	execute := tools[4]
	mut execute_args := map[string]json2.Any{}
	execute_args['command'] = json2.Any(['sh', '-c', 'printf ok'])
	result := execute.invoke(execute_args)
	assert (result.as_map()['stdout'] or { json2.Any('') }).str() == 'ok\n'
	println('kelivela example: ok')
}
