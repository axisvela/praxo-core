import '../lib/praxo_core.dart';

void _check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

void kelivelaAdapterTests() {
  final requests = <Map<String, dynamic>>[];
  final files = <String, String>{};
  var closed = false;
  KelivelaHttpResponse transport(
      String method, Uri url, Map<String, String> headers, String? body) {
    requests.add({
      'method': method,
      'url': url.toString(),
      'headers': headers,
      'body': body,
    });
    final text = url.toString();
    if (method == 'POST' && text.endsWith('/sandboxes')) {
      return const KelivelaHttpResponse(
          status: 201, body: '{"id":"sbx-1","state":"creating"}');
    }
    if (method == 'GET' && text.endsWith('/sandboxes/sbx-1')) {
      return KelivelaHttpResponse(
          status: 200,
          body: closed
              ? '{"id":"sbx-1","state":"closed"}'
              : '{"id":"sbx-1","state":"ready"}');
    }
    if (method == 'PUT' && text.endsWith('/files?path=notes.txt')) {
      final payload = Json.parse(body!) as Map<String, dynamic>;
      files['notes.txt'] = payload['contentBase64'] as String;
      return const KelivelaHttpResponse(
          status: 200,
          body:
              '{"path":"notes.txt","name":"notes.txt","size":5,"version":"1"}');
    }
    if (method == 'GET' && text.endsWith('/files?path=notes.txt')) {
      return KelivelaHttpResponse(
          status: 200,
          body:
              '{"path":"notes.txt","contentBase64":"${files['notes.txt'] ?? ''}"}');
    }
    if (method == 'GET' && text.endsWith('/entries?path=')) {
      return const KelivelaHttpResponse(
          status: 200,
          body:
              '{"entries":[{"path":"notes.txt","name":"notes.txt","size":5,"isDir":false}]}');
    }
    if (method == 'DELETE' && text.endsWith('/files?path=notes.txt')) {
      files.remove('notes.txt');
      return const KelivelaHttpResponse(status: 204);
    }
    if (method == 'POST' && text.endsWith('/operations')) {
      return const KelivelaHttpResponse(
          status: 201, body: '{"id":"op-1","state":"queued"}');
    }
    if (method == 'GET' && text.endsWith('/operations/op-1')) {
      return const KelivelaHttpResponse(
          status: 200,
          body:
              '{"id":"op-1","state":"succeeded","exitCode":0,"stdout":"ok","stderr":""}');
    }
    if (method == 'POST' && text.endsWith('/close')) {
      closed = true;
      return const KelivelaHttpResponse(
          status: 200, body: '{"id":"sbx-1","state":"closing"}');
    }
    throw StateError('kelivela unexpected $method $text');
  }

  final config = KelivelaConfig(
    endpoint: 'https://kelivela.test',
    token: 'token',
    templateId: 'reference',
    templateVersion: '1',
    transport: transport,
  );
  final session = kelivelaOpen(config, 'create-1');
  _check(session.id == 'sbx-1', 'kelivela id');
  final tools = kelivelaTools(session);
  _check(tools.length == 5, 'kelivela tools');
  Tool tool(String name) => tools.firstWhere((item) => item.name == name);

  final written = tool('fs.write').invoke({
    'path': 'notes.txt',
    'content': 'hello',
  }) as Map<String, dynamic>;
  _check(written['version'] == '1', 'kelivela write');
  final read =
      tool('fs.read').invoke({'path': 'notes.txt'}) as Map<String, dynamic>;
  _check(read['content'] == 'hello', 'kelivela read');
  final listed = tool('fs.list').invoke({}) as Map<String, dynamic>;
  _check((listed['entries'] as List).length == 1, 'kelivela list');
  final executed = tool('fs.execute').invoke({
    'command': ['echo', 'ok'],
  }) as Map<String, dynamic>;
  _check(executed['stdout'] == 'ok', 'kelivela execute');
  tool('fs.delete').invoke({'path': 'notes.txt'});
  _check(!files.containsKey('notes.txt'), 'kelivela delete');
  final closedSandbox = kelivelaClose(session);
  _check(closedSandbox['state'] == 'closed', 'kelivela close');

  final create = requests.firstWhere((request) =>
      request['method'] == 'POST' &&
      (request['url'] as String).endsWith('/sandboxes'));
  final headers = create['headers'] as Map<String, String>;
  _check(headers['Idempotency-Key'] == 'create-1', 'kelivela create key');
  _check(headers['Authorization'] == 'Bearer token', 'kelivela authorization');
  final payload = Json.parse(create['body'] as String) as Map<String, dynamic>;
  _check(payload['templateId'] == 'reference', 'kelivela template');
  _check(payload['templateVersion'] == '1', 'kelivela template version');
  _check(
      (payload['capabilities'] as List).length == 3, 'kelivela capabilities');
  final requirements = payload['requirements'] as Map<String, dynamic>;
  _check(requirements['network'] == 'deny', 'kelivela network');

  final submit = requests.firstWhere((request) =>
      request['method'] == 'POST' &&
      (request['url'] as String).endsWith('/operations'));
  _check(
      ((submit['headers'] as Map<String, String>)['Idempotency-Key'] ?? '')
          .isNotEmpty,
      'kelivela operation key');
  final close = requests.firstWhere((request) =>
      request['method'] == 'POST' &&
      (request['url'] as String).endsWith('/close'));
  _check(
      ((close['headers'] as Map<String, String>)['Idempotency-Key'] ?? '')
          .isNotEmpty,
      'kelivela close key');

  final attached = kelivelaAttach(
    KelivelaConfig(
      endpoint: 'https://kelivela.test',
      token: 'token',
      templateId: 'reference',
      templateVersion: '1',
      transport: (method, url, headers, body) => const KelivelaHttpResponse(
          status: 200, body: '{"id":"sbx-3","state":"ready"}'),
    ),
    'sbx-3',
  );
  _check(attached.id == 'sbx-3', 'kelivela attach');

  final denied = KelivelaConfig(
    endpoint: 'https://kelivela.test',
    token: 'token',
    templateId: 'reference',
    templateVersion: '1',
    transport: (method, url, headers, body) => const KelivelaHttpResponse(
        status: 403,
        body: '{"error":{"code":"PERMISSION_DENIED","message":"denied"}}'),
  );
  try {
    kelivelaOpen(denied, 'key');
    throw StateError('kelivela denied accepted');
  } on PraxoError catch (error) {
    _check(error.code == 'KELIVELA_PERMISSION_DENIED', 'kelivela error code');
  }

  final invalid = KelivelaConfig(
    endpoint: 'http://example.com',
    token: 'token',
    templateId: 'reference',
    templateVersion: '1',
    transport: (method, url, headers, body) =>
        throw StateError('kelivela invalid transport called'),
  );
  try {
    kelivelaOpen(invalid, 'key');
    throw StateError('kelivela invalid accepted');
  } on PraxoError catch (error) {
    _check(error.code == 'KELIVELA_INVALID_CONFIG', 'kelivela invalid config');
  }

  var detachRequests = 0;
  final detach = KelivelaConfig(
    endpoint: 'https://kelivela.test',
    token: 'token',
    templateId: 'reference',
    templateVersion: '1',
    cleanup: 'detach',
    transport: (method, url, headers, body) {
      detachRequests += 1;
      if (method == 'POST' && url.toString().endsWith('/sandboxes')) {
        return const KelivelaHttpResponse(
            status: 201, body: '{"id":"sbx-4","state":"ready"}');
      }
      return const KelivelaHttpResponse(
          status: 200, body: '{"id":"sbx-4","state":"ready"}');
    },
  );
  final detachSession = kelivelaOpen(detach, 'create-2');
  final before = detachRequests;
  kelivelaClose(detachSession);
  _check(detachRequests == before, 'kelivela detach does not close');

  print('test_kelivela_adapter passed');
}
