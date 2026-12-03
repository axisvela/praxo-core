import 'dart:convert';

import '../../lib/praxo_core.dart';

void main() {
  final files = <String, String>{};
  var closed = false;
  KelivelaHttpResponse transport(
      String method, Uri url, Map<String, String> headers, String? body) {
    final text = url.toString();
    if (method == 'POST' && text.endsWith('/sandboxes')) {
      return const KelivelaHttpResponse(
          status: 201, body: '{"id":"sbx-demo","state":"creating"}');
    }
    if (method == 'GET' && text.endsWith('/sandboxes/sbx-demo')) {
      return KelivelaHttpResponse(
          status: 200,
          body: closed
              ? '{"id":"sbx-demo","state":"closed"}'
              : '{"id":"sbx-demo","state":"ready"}');
    }
    if (method == 'PUT' && text.endsWith('/files?path=notes.txt')) {
      final payload = jsonDecode(body!) as Map<String, dynamic>;
      files['notes.txt'] = payload['contentBase64'] as String;
      return const KelivelaHttpResponse(
          status: 200,
          body:
              '{"path":"notes.txt","name":"notes.txt","size":19,"version":"1"}');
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
              '{"entries":[{"path":"notes.txt","name":"notes.txt","size":19,"isDir":false}]}');
    }
    if (method == 'DELETE' && text.endsWith('/files?path=notes.txt')) {
      files.remove('notes.txt');
      return const KelivelaHttpResponse(status: 204);
    }
    if (method == 'POST' && text.endsWith('/operations')) {
      return const KelivelaHttpResponse(
          status: 201, body: '{"id":"op-demo","state":"queued"}');
    }
    if (method == 'GET' && text.endsWith('/operations/op-demo')) {
      return const KelivelaHttpResponse(
          status: 200,
          body:
              '{"id":"op-demo","state":"succeeded","exitCode":0,"stdout":"ok\\n","stderr":""}');
    }
    if (method == 'POST' && text.endsWith('/close')) {
      closed = true;
      return const KelivelaHttpResponse(
          status: 200, body: '{"id":"sbx-demo","state":"closed"}');
    }
    return const KelivelaHttpResponse(
        status: 404, body: '{"error":{"code":"NOT_FOUND"}}');
  }

  final session = kelivelaOpen(
      KelivelaConfig(
        endpoint: 'http://127.0.0.1:18080',
        token: 'demo-token',
        templateId: 'dart',
        templateVersion: '3',
        transport: transport,
      ),
      'open-demo');
  session.write('notes.txt', 'hello from KELIVELA');
  if (session.read('notes.txt') != 'hello from KELIVELA') {
    throw StateError('file round trip');
  }
  if (session.list('').length != 1) throw StateError('list');
  final operation = session.execute(
      ['sh', '-c', 'printf ok'], cwd: '', timeoutMs: 3000);
  if (operation['stdout'] != 'ok\n') throw StateError('execute');
  final tools = session.tools();
  if (tools.length != 5) throw StateError('tools');
  session.close();
  if (!closed) throw StateError('close');
  print('kelivela example: ok');
}
