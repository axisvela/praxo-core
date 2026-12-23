import 'dart:convert';
import 'dart:io';

import '../lib/praxo_core.dart';
import '../tool/portable_config.dart';

void portableConfigTests() {
  void check(bool condition, String message) {
    if (!condition) throw StateError(message);
  }

  final root = _proposalRoot();
  for (final manifestName in ['manifest.json', 'mcp-manifest.json']) {
    final manifest = jsonDecode(
      File('${root.path}/fixtures/$manifestName').readAsStringSync(),
    ) as Map<String, dynamic>;
    for (final node in manifest['cases'] as List<dynamic>) {
      final item = node as Map<String, dynamic>;
      final file = item['file'] as String;
      final diagnostics = PortableConfig.validateBytes(
        File('${root.path}/$file').readAsBytesSync(),
        allowNoPolicy: item['hostAllowNoPolicy'] as bool? ?? false,
      );
      final keys = diagnostics.map((item) => '${item.stage}/${item.code}').toSet();
      check((diagnostics.isEmpty) == item['valid'],
          'portable config manifest $file: $keys');
      for (final expected
          in (item['expect'] as List<dynamic>? ?? const <dynamic>[])) {
        final entry = expected as Map<String, dynamic>;
        final key = '${entry['stage']}/${entry['code']}';
        check(keys.contains(key), 'portable config manifest $file missing $key');
      }
    }
  }

  final tool = _RecordingTool('catalog.lookup');
  final bindings = _TestBindings()
    ..modelInstance = _ScriptModel([
      Response(
        message: Message.assistant('', [
          const ToolCall(id: 'c1', name: 'catalog.lookup', arguments: {}),
        ]),
      ),
      Response(message: Message.assistant('done')),
    ])
    ..policyHook = _allow;
  bindings.tools['catalog.lookup'] = tool;
  bindings.capabilities.add('final-tool-reauthorization');
  final loaded = PortableConfig.load(
    File('${root.path}/example.catalog-read.json').readAsStringSync(),
    bindings,
  );
  final result = loaded.agent.run(const Session(id: 's'), 'go');
  check(result.output == 'done' && tool.calls == 1, 'portable config tool loop');

  final deniedTool = _RecordingTool('catalog.lookup');
  final denied = _TestBindings()
    ..modelInstance = _ScriptModel([
      Response(
        message: Message.assistant('', [
          const ToolCall(id: 'c1', name: 'catalog.lookup', arguments: {}),
        ]),
      ),
      Response(message: Message.assistant('done')),
    ])
    ..policyHook = _denyTools;
  denied.tools['catalog.lookup'] = deniedTool;
  denied.capabilities.add('final-tool-reauthorization');
  final deniedLoaded = PortableConfig.load(
    File('${root.path}/example.catalog-read.json').readAsStringSync(),
    denied,
  );
  var deniedCode = '';
  try {
    deniedLoaded.agent.run(const Session(id: 's'), 'go');
  } on PraxoError catch (error) {
    deniedCode = error.code;
  }
  check(deniedCode == 'AGENT_POLICY_DENIED' && deniedTool.calls == 0,
      'portable config policy denial');

  final extensionData =
      File('${root.path}/valid/with-extensions.json').readAsStringSync();
  final missing = _TestBindings()
    ..modelInstance = _ScriptModel([Response(message: Message.assistant('done'))])
    ..policyHook = _allow;
  var extensionRejected = false;
  try {
    PortableConfig.load(extensionData, missing);
  } on PortableConfigException catch (error) {
    extensionRejected = error.diagnostics
        .any((item) => item.code == 'CONFIG_EXTENSION_UNSUPPORTED');
  }
  check(extensionRejected, 'portable config required extension');

  final optional = _TestBindings()
    ..modelInstance = _ScriptModel([Response(message: Message.assistant('done'))])
    ..policyHook = _allow;
  optional.extensions['middleware.pii-redaction.v1'] = (_) {};
  final optionalLoaded = PortableConfig.load(extensionData, optional);
  check(
    optionalLoaded.report.extensions.length == 1 &&
        optionalLoaded.report.extensions.first == 'middleware.pii-redaction.v1' &&
        optionalLoaded.report.skippedExtensions.length == 1 &&
        optionalLoaded.report.skippedExtensions.first == 'memory.vector.v1',
    'portable config optional extension',
  );

  final resolved = _TestBindings()
    ..modelInstance = _ScriptModel([Response(message: Message.assistant('done'))])
    ..policyHook = _allow;
  resolved.extensions['middleware.pii-redaction.v1'] = (_) {};
  resolved.extensions['memory.vector.v1'] = (_) {};
  final resolvedLoaded = PortableConfig.load(extensionData, resolved);
  check(
    resolvedLoaded.report.skippedExtensions.isEmpty &&
        resolvedLoaded.report.extensions.contains('memory.vector.v1'),
    'portable config required extension resolved',
  );

  final tooLarge =
      PortableConfig.validate(List.filled((1 << 20) + 1, ' ').join());
  check(tooLarge.any((item) => item.code == 'CONFIG_JSON_TOO_LARGE'),
      'portable config input limit');
  final deep = '{"agent":${List.filled(65, '[').join()}${List.filled(65, ']').join()}}';
  final tooDeep = PortableConfig.validate(deep);
  check(tooDeep.any((item) => item.code == 'CONFIG_JSON_TOO_DEEP'),
      'portable config depth limit');

  final ceiling = _TestBindings()
    ..modelInstance = _ScriptModel([Response(message: Message.assistant('done'))])
    ..policyHook = _allow;
  final noLimits = '{"apiVersion":"praxo.config/v1","contractVersion":"0.3.0",'
      '"agent":{"model":{"adapter":"reference","model":"fixture"},'
      '"governance":{"policy":{"mode":"none"},"toolScope":{"mode":"none"}}}}';
  var ceilingRejected = false;
  try {
    PortableConfig.load(noLimits, ceiling,
        allowNoPolicy: true, maxStepsCeiling: 4);
  } on PortableConfigException catch (error) {
    ceilingRejected = error.diagnostics
        .any((item) => item.code == 'CONFIG_LIMIT_EXCEEDS_CEILING');
  }
  check(ceilingRejected, 'portable config default maxSteps ceiling');

  final mcpData =
      File('${root.path}/valid/with-mcp-servers.json').readAsStringSync();
  final mcpMissing = _TestBindings()
    ..modelInstance = _ScriptModel([Response(message: Message.assistant('done'))])
    ..policyHook = _allow;
  mcpMissing.tools['catalog.lookup'] = _RecordingTool('catalog.lookup');
  mcpMissing.capabilities.add('final-tool-reauthorization');
  var mcpRejected = false;
  try {
    PortableConfig.load(mcpData, mcpMissing);
  } on PortableConfigException catch (error) {
    mcpRejected = error.diagnostics.any((item) =>
        item.stage == 'binding' && item.code == 'CONFIG_BINDING_UNRESOLVED');
  }
  check(mcpRejected, 'portable config required MCP binding');
  mcpMissing.mcpServers['calendar.remote.v1'] = const PortableMCPServerBinding(
    'calendar.calendar-read.v1',
    'calendar.remote.v1',
    capabilities: {'tools.list', 'tools.call'},
  );
  final mcpLoaded = PortableConfig.load(mcpData, mcpMissing);
  check(
    mcpLoaded.report.mcpServers.length == 1 &&
        mcpLoaded.report.mcpServers.first == 'calendar.calendar-read.v1' &&
        mcpLoaded.report.skippedMcpServers.isEmpty,
    'portable config MCP binding resolved',
  );
  final optionalMcpDocument =
      jsonDecode(mcpData) as Map<String, dynamic>;
  final optionalServers = optionalMcpDocument['mcpServers'] as List<dynamic>;
  (optionalServers[0] as Map<String, dynamic>)['required'] = false;
  final optionalMcp = _TestBindings()
    ..modelInstance = _ScriptModel([Response(message: Message.assistant('done'))])
    ..policyHook = _allow;
  optionalMcp.tools['catalog.lookup'] = _RecordingTool('catalog.lookup');
  optionalMcp.capabilities.add('final-tool-reauthorization');
  final optionalMcpLoaded =
      PortableConfig.load(jsonEncode(optionalMcpDocument), optionalMcp);
  check(
    optionalMcpLoaded.report.mcpServers.isEmpty &&
        optionalMcpLoaded.report.skippedMcpServers.length == 1 &&
        optionalMcpLoaded.report.skippedMcpServers.first ==
            'calendar.calendar-read.v1',
    'portable config optional MCP skipped',
  );
}

Decision _allow(Action action) => const Decision(allowed: true, reason: 'ok');

Decision _denyTools(Action action) => action.kind == 'tool.invoke'
    ? const Decision(allowed: false, reason: 'denied')
    : const Decision(allowed: true, reason: 'ok');

Directory _proposalRoot() {
  var directory = Directory.current;
  while (true) {
    final candidate =
        Directory('${directory.path}/spec/proposals/portable-config');
    if (candidate.existsSync()) return candidate;
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError('portable config fixtures not found');
    }
    directory = parent;
  }
}

class _ScriptModel implements Model {
  final List<Response> _responses;

  _ScriptModel(List<Response> responses) : _responses = List.of(responses);

  @override
  Response generate(Request request) => _responses.removeAt(0);
}

class _RecordingTool implements Tool {
  @override
  final String name;
  int calls = 0;

  _RecordingTool(this.name);

  @override
  String get description => name;

  @override
  dynamic invoke(Map<String, dynamic> arguments) {
    calls++;
    return arguments;
  }
}

class _TestBindings implements PortableBindings, PortableMCPBindings {
  Model? modelInstance;
  final Map<String, Tool> tools = {};
  Decision Function(Action action)? policyHook;
  final Set<String> capabilities = {};
  final Map<String, void Function(Map<String, dynamic>)> extensions = {};
  final Map<String, PortableMCPServerBinding> mcpServers = {};

  @override
  Model model(String adapter, String name) => modelInstance!;

  @override
  Tool tool(String name, String binding) => tools[name]!;

  @override
  Decision Function(Action action)? policy(String binding) => policyHook;

  @override
  bool supportsCapability(String id) => capabilities.contains(id);

  @override
  bool supportsExtension(String id) => extensions.containsKey(id);

  @override
  void extension(String id, Map<String, dynamic> config) =>
      extensions[id]!(config);

  @override
  PortableMCPServerBinding? mcpServer(String id, String binding) =>
      mcpServers[binding];
}
