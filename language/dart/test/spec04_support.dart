import 'dart:convert';
import 'dart:io';

import '../lib/praxo_core.dart';

void check04(bool condition, String message) {
  if (!condition) throw StateError(message);
}

dynamic copy04(dynamic value) => jsonDecode(jsonEncode(value));

void equal04(dynamic actual, dynamic expected, String message) {
  check04(Json.equals(actual, expected),
      '$message: actual=$actual expected=$expected');
}

Directory specRoot04() {
  final configured = Platform.environment['PRAXO_SPEC_ROOT'];
  if (configured != null) {
    final root = Directory(configured);
    check04(root.existsSync(), 'configured fixture root missing');
    return root;
  }
  var directory = Directory.current;
  while (true) {
    final root = Directory('${directory.path}/spec');
    if (File('${root.path}/contract-0.4.0/governance.json').existsSync())
      return root;
    final parent = directory.parent;
    if (parent.path == directory.path)
      throw StateError('active spec fixtures missing');
    directory = parent;
  }
}

Map<String, dynamic> fixture04(String file) =>
    jsonDecode(File('${specRoot04().path}/$file').readAsStringSync())
        as Map<String, dynamic>;

class ScriptModel04 implements Model {
  final List<Map<String, dynamic>> script;
  final List<List<Message>> history = [];
  int calls = 0;
  ScriptModel04(List<dynamic> script)
      : script = script
            .map((item) => Map<String, dynamic>.from(copy04(item) as Map))
            .toList();
  @override
  Response generate(Request request) {
    history.add(List.of(request.messages));
    final item = script[calls++];
    return Response(
        message: Message.assistant(
            item['content'] as String? ?? '',
            (item['toolCalls'] as List? ?? []).map((raw) {
              final call = raw as Map;
              return ToolCall(
                  id: call['id'] as String,
                  name: call['name'] as String,
                  arguments: Map<String, dynamic>.from(
                      copy04(call['arguments']) as Map));
            }).toList()));
  }
}

ScriptModel04 oneTool04(String name) => ScriptModel04([
      {
        'toolCalls': [
          {
            'id': 'c1',
            'name': name,
            'arguments': {'text': 'hello'}
          }
        ]
      },
      {'content': 'done'},
    ]);

Decision allow04(Action action) => const Decision(allowed: true);
Decision denyTools04(Action action) =>
    Decision(allowed: action.kind != 'tool.invoke', reason: 'denied');

Contract04ExtensionInstaller installer04({
  void Function(String)? observe,
  bool failActivate = false,
  bool failCleanup = false,
}) =>
    Contract04ExtensionInstaller(
      plan: (id, config) {
        observe?.call('plan:$id');
        return Contract04ExtensionPlan(id);
      },
      verify: (plan) {
        observe?.call('verify:${plan.id}');
        return true;
      },
      install: (plan) {
        observe?.call('install:${plan.id}');
        return plan.id;
      },
      activate: (resource) {
        observe?.call('activate:$resource');
        if (failActivate) throw StateError('activation failed');
      },
      cleanup: (resource) {
        observe?.call('cleanup:$resource');
        if (failCleanup) throw StateError('cleanup failed');
      },
    );

Contract04Bindings bindings04({
  Model? model,
  Decision Function(Action)? policy,
  Tool? Function(String, String)? tool,
  Map<String, Object?>? mcpServers,
  Iterable<String> capabilities = const ['final-tool-reauthorization'],
  Contract04ExtensionInstaller? installer,
}) =>
    Contract04Bindings(
      model: (_, __, ___) => model ?? StaticModel('done'),
      tool: tool ?? (name, binding) => FuncTool(name, name, (args) => args),
      policy: (_) => policy ?? allow04,
      capabilities: capabilities,
      mcpServers: mcpServers ??
          {
            'calendar.remote.v1': Contract04McpServerBinding(
                'calendar.calendar-read.v1', 'calendar.remote.v1',
                capabilities: ['tools.list', 'tools.call']),
          },
      extensionInstaller: installer ?? installer04(),
    );

Map<String, dynamic> minimal04({List<String> tools = const []}) => {
      'apiVersion': 'praxo.config/v1',
      'contractVersion': '0.4.0',
      'agent': {
        'model': <String, dynamic>{'adapter': 'fixture', 'model': 'fixture'},
        'governance': {
          'policy': {'mode': 'required', 'binding': 'policy.read.v1'},
          'toolScope': {'mode': 'all-registered'},
        },
        'tools': tools
            .map((name) => {'name': name, 'binding': 'tool.$name.v1'})
            .toList(),
      },
    };
