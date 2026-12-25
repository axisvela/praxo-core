import 'dart:convert';

import '../lib/src/agent.dart';
import '../lib/src/models.dart';

class PortableDiagnostic {
  final String stage;
  final String code;
  final List<String> path;
  final String message;

  const PortableDiagnostic(this.stage, this.code, this.path, this.message);

  @override
  String toString() => '$stage/$code ${path.join(".")}: $message';
}

class PortableConfigException implements Exception {
  final List<PortableDiagnostic> diagnostics;

  const PortableConfigException(this.diagnostics);

  @override
  String toString() => diagnostics.map((item) => item.code).join('; ');
}

class PortableMCPServerBinding {
  final String id;
  final String binding;
  final Set<String> capabilities;

  const PortableMCPServerBinding(
    this.id,
    this.binding, {
    this.capabilities = const {},
  });
}

abstract class PortableMCPBindings {
  PortableMCPServerBinding? mcpServer(String id, String binding);
}

class PortableAssemblyReport {
  final List<String> extensions = [];
  final List<String> skippedExtensions = [];
  final List<String> mcpServers = [];
  final List<String> skippedMcpServers = [];
}

class PortableLoadResult {
  final Agent agent;
  final PortableAssemblyReport report;

  const PortableLoadResult(this.agent, this.report);
}

abstract class PortableBindings {
  Model model(String adapter, String name);

  Tool tool(String name, String binding);

  Decision Function(Action action)? policy(String binding);

  bool supportsCapability(String id);

  bool supportsExtension(String id);

  void extension(String id, Map<String, dynamic> config);
}

class _ScanContext {
  final bool object;
  final Set<String> keys = {};
  bool expectKey;

  _ScanContext({required this.object, required this.expectKey});
}

enum _ScanStatus { ok, duplicate, trailing, tooDeep }

const _maxInputBytes = 1 << 20;
const _maxDepth = 64;

/// Experimental portable-configuration loader. Not exported by praxo_core.dart
/// and not part of the declared API snapshot.
class PortableConfig {
  static const _apiVersion = 'praxo.config/v1';
  static const _maxPortableInt = 2147483647;
  static final _semver = RegExp(r'^[0-9]+\.[0-9]+\.[0-9]+$');
  static final _envName = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');
  static final _requirement = RegExp(r'^[a-z0-9][a-z0-9.-]*$');
  static final _extensionId =
      RegExp(r'^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.[v][0-9]+$');

  static List<PortableDiagnostic> validate(
    String data, {
    bool allowNoPolicy = false,
  }) {
    Map<String, dynamic> document;
    try {
      document = _parse(data);
    } on PortableConfigException catch (error) {
      return error.diagnostics;
    }
    final diagnostics = <PortableDiagnostic>[
      ..._schema(document),
      ..._semantics(document, allowNoPolicy),
      if (document['contractVersion'] is String &&
          _semver.hasMatch(document['contractVersion'] as String) &&
          document['contractVersion'] != '0.3.0')
        const PortableDiagnostic('semantics', 'CONFIG_CONTRACT_UNSUPPORTED',
            ['contractVersion'], 'legacy loader requires contract 0.3.0'),
    ];
    diagnostics.sort((left, right) {
      final stage = _stageOrder(left.stage).compareTo(_stageOrder(right.stage));
      if (stage != 0) return stage;
      final path = left.path.join('.').compareTo(right.path.join('.'));
      return path != 0 ? path : left.code.compareTo(right.code);
    });
    return diagnostics;
  }

  static List<PortableDiagnostic> validateBytes(
    List<int> bytes, {
    bool allowNoPolicy = false,
  }) {
    try {
      return validate(utf8.decode(bytes), allowNoPolicy: allowNoPolicy);
    } on FormatException {
      return const [
        PortableDiagnostic(
          'parse',
          'CONFIG_JSON_INVALID_UTF8',
          [],
          'input is not valid UTF-8',
        ),
      ];
    }
  }

  static PortableLoadResult load(
    String data,
    PortableBindings bindings, {
    bool allowNoPolicy = false,
    int? maxStepsCeiling,
  }) {
    final diagnostics = validate(data, allowNoPolicy: allowNoPolicy);
    if (diagnostics.isNotEmpty) throw PortableConfigException(diagnostics);
    final document = _parse(data);
    final agentSpec = document['agent'] as Map<String, dynamic>;
    final report = PortableAssemblyReport();

    for (var index = 0;
        index < (document['mcpServers'] as List<dynamic>? ?? const []).length;
        index++) {
      final server =
          (document['mcpServers'] as List<dynamic>)[index] as Map<String, dynamic>;
      final id = server['id'] as String;
      final binding = server['binding'] as String;
      final required = server['required'] as bool? ?? true;
      final instance = bindings is PortableMCPBindings
          ? (bindings as PortableMCPBindings).mcpServer(id, binding)
          : null;
      if (instance == null ||
          instance.id != id ||
          instance.binding != binding) {
        if (required) {
          throw _bindingFailure(
              'CONFIG_BINDING_UNRESOLVED',
              ['mcpServers', '$index'],
              'MCP server binding is not supplied by the host');
        }
        report.skippedMcpServers.add(id);
        continue;
      }
      final missing = (server['capabilities'] as List<dynamic>? ?? const [])
          .cast<String>()
          .any((capability) => !instance.capabilities.contains(capability));
      if (missing) {
        if (required) {
          throw _bindingFailure(
              'CONFIG_BINDING_UNRESOLVED',
              ['mcpServers', '$index', 'capabilities'],
              'MCP server capability is not supplied by the host');
        }
        report.skippedMcpServers.add(id);
        continue;
      }
      report.mcpServers.add(id);
    }

    for (final requirement
        in (agentSpec['requirements'] as List<dynamic>? ?? const [])) {
      if (!bindings.supportsCapability(requirement as String)) {
        throw _failure('CONFIG_CAPABILITY_UNSUPPORTED', ['agent', 'requirements'],
            'mandatory capability is not supported by the selected implementation');
      }
    }
    final pendingExtensions = <Map<String, dynamic>>[];
    for (final node in (document['extensions'] as List<dynamic>? ?? const [])) {
      final extension = node as Map<String, dynamic>;
      final id = extension['id'] as String;
      final required = extension['required'] as bool? ?? true;
      if (!bindings.supportsExtension(id)) {
        if (required) {
          throw _failure('CONFIG_EXTENSION_UNSUPPORTED', ['extensions'],
              'required extension is not supported by the selected implementation');
        }
        report.skippedExtensions.add(id);
        continue;
      }
      pendingExtensions.add({
        'id': id,
        'config': (extension['config'] as Map<String, dynamic>?) ?? {},
      });
    }

    final modelSpec = agentSpec['model'] as Map<String, dynamic>;
    final model = bindings.model(
      modelSpec['adapter'] as String,
      modelSpec['model'] as String,
    );
    final registry = Registry();
    for (final node in (agentSpec['tools'] as List<dynamic>? ?? const [])) {
      final toolSpec = node as Map<String, dynamic>;
      final name = toolSpec['name'] as String;
      final tool = bindings.tool(name, toolSpec['binding'] as String);
      if (tool.name != name) {
        throw _failure('CONFIG_BINDING_UNRESOLVED', ['agent', 'tools'],
            'declared tool binding is not supplied by the host');
      }
      registry.register(tool);
    }

    final governance = agentSpec['governance'] as Map<String, dynamic>;
    final policySpec = governance['policy'] as Map<String, dynamic>?;
    Decision Function(Action action)? policy;
    if (policySpec != null && policySpec['mode'] == 'required') {
      policy = bindings.policy(policySpec['binding'] as String);
      if (policy == null) {
        throw _failure('CONFIG_BINDING_UNRESOLVED',
            ['agent', 'governance', 'policy'], 'policy binding is not supplied by the host');
      }
    }

    final scope = governance['toolScope'] as Map<String, dynamic>;
    final mode = scope['mode'] as String;
    final declared = registry.specs().map((spec) => spec.name).toList();
    final options = AgentOptions(model)
      ..tools = registry
      ..policy = policy
      ..disableTools = mode == 'none'
      ..allowedTools = mode == 'none'
          ? const []
          : mode == 'named'
              ? (scope['names'] as List<dynamic>).cast<String>().toList()
              : declared;
    final limits = agentSpec['limits'] as Map<String, dynamic>?;
    final maxSteps = (limits?['maxSteps'] as int?) ?? 8;
    if (maxStepsCeiling != null && maxSteps > maxStepsCeiling) {
      throw _failure('CONFIG_LIMIT_EXCEEDS_CEILING',
          ['agent', 'limits', 'maxSteps'], 'maxSteps exceeds the host ceiling');
    }
    options.maxSteps = maxSteps;
    final Agent agent;
    try {
      agent = Agent(options);
    } catch (_) {
      throw _failure('CONFIG_ASSEMBLY_FAILED', ['agent'],
          'governed assembly rejected the resolved configuration');
    }
    for (final pending in pendingExtensions) {
      try {
        bindings.extension(pending['id'] as String,
            pending['config'] as Map<String, dynamic>);
      } catch (_) {
        throw _failure('CONFIG_EXTENSION_UNRESOLVED', ['extensions'],
            'extension binding is not supplied by the host');
      }
      report.extensions.add(pending['id'] as String);
    }
    return PortableLoadResult(agent, report);
  }

  static Map<String, dynamic> _parse(String data) {
    if (utf8.encode(data).length > _maxInputBytes) {
      throw _parseError('CONFIG_JSON_TOO_LARGE', 'configuration exceeds the input limit');
    }
    switch (_scan(data)) {
      case _ScanStatus.duplicate:
        throw _parseError('CONFIG_JSON_DUPLICATE_KEY', 'duplicate JSON object key');
      case _ScanStatus.trailing:
        throw _parseError('CONFIG_JSON_TRAILING', 'trailing data after the JSON object');
      case _ScanStatus.tooDeep:
        throw _parseError('CONFIG_JSON_TOO_DEEP', 'configuration exceeds the nesting limit');
      case _ScanStatus.ok:
        break;
    }
    dynamic decoded;
    try {
      decoded = jsonDecode(data);
    } on FormatException {
      throw _parseError('CONFIG_JSON_INVALID', 'configuration is not valid JSON');
    }
    if (decoded is! Map<String, dynamic>) {
      throw _parseError('CONFIG_JSON_NOT_OBJECT', 'configuration must be a JSON object');
    }
    return decoded;
  }

  static _ScanStatus _scan(String text) {
    final stack = <_ScanContext>[];
    var index = 0;
    var finished = false;
    while (index < text.length) {
      final character = text[index];
      if (finished) {
        if (character.trim().isNotEmpty) return _ScanStatus.trailing;
        index++;
        continue;
      }
      if (character == '"') {
        final start = index;
        var end = index + 1;
        while (end < text.length) {
          if (text[end] == '\\') {
            end += 2;
            continue;
          }
          if (text[end] == '"') break;
          end++;
        }
        if (end >= text.length) return _ScanStatus.ok;
        final raw = text.substring(start, end + 1);
        dynamic decoded;
        try {
          decoded = jsonDecode(raw);
        } on FormatException {
          return _ScanStatus.ok;
        }
        index = end + 1;
        if (stack.isNotEmpty) {
          final top = stack.last;
          if (top.object && top.expectKey) {
            var next = index;
            while (next < text.length && text[next].trim().isEmpty) {
              next++;
            }
            if (next < text.length && text[next] == ':') {
              if (!top.keys.add(decoded as String)) return _ScanStatus.duplicate;
              top.expectKey = false;
            }
          }
        }
        continue;
      }
      switch (character) {
        case '{':
          stack.add(_ScanContext(object: true, expectKey: true));
        case '[':
          stack.add(_ScanContext(object: false, expectKey: false));
        case '}':
        case ']':
          if (stack.isNotEmpty) stack.removeLast();
          if (stack.isEmpty) finished = true;
        case ',':
          if (stack.isNotEmpty && stack.last.object) {
            stack.last.expectKey = true;
          }
      }
      if (stack.length > _maxDepth) return _ScanStatus.tooDeep;
      index++;
    }
    return _ScanStatus.ok;
  }

  static List<PortableDiagnostic> _schema(Map<String, dynamic> document) {
    final out = <PortableDiagnostic>[];
    void add(List<String> path, String message) => out.add(PortableDiagnostic(
        'schema', 'CONFIG_SCHEMA_INVALID', path, message));
    void unknown(Map<String, dynamic> value, Set<String> allowed, List<String> path) {
      for (final key in value.keys) {
        if (!allowed.contains(key)) add([...path, key], 'unknown field');
      }
    }

    unknown(document, {'apiVersion', 'contractVersion', 'agent', 'extensions', 'mcpServers'}, []);
    if (_hasNull(document)) add([], 'null is not a supported value');
    if (document['apiVersion'] != _apiVersion) add(['apiVersion'], 'unsupported apiVersion');
    final contract = document['contractVersion'];
    if (contract is! String || !_semver.hasMatch(contract)) {
      add(['contractVersion'], 'contractVersion must be a semantic version');
    }
    final agent = document['agent'];
    if (agent is! Map<String, dynamic>) {
      add(['agent'], 'agent is required');
      return out;
    }
    unknown(agent, {'model', 'governance', 'tools', 'limits', 'requirements'}, ['agent']);

    final model = agent['model'] is Map<String, dynamic>
        ? agent['model'] as Map<String, dynamic>
        : <String, dynamic>{};
    if (agent['model'] is! Map<String, dynamic>) {
      add(['agent', 'model'], 'model is required');
    }
    unknown(model, {'adapter', 'model', 'baseUrl', 'credentials', 'timeoutMs'},
        ['agent', 'model']);
    if (model['adapter'] is! String || (model['adapter'] as String).isEmpty) {
      add(['agent', 'model', 'adapter'], 'adapter is required');
    }
    if (model['model'] is! String || (model['model'] as String).isEmpty) {
      add(['agent', 'model', 'model'], 'model is required');
    }
    if (model.containsKey('baseUrl')) {
      final base = model['baseUrl'];
      if (base is! String ||
          !(base.startsWith('http://') || base.startsWith('https://'))) {
        add(['agent', 'model', 'baseUrl'], 'baseUrl must be an HTTP(S) URL');
      }
    }
    if (model.containsKey('credentials')) {
      final credentials = model['credentials'];
      if (credentials is! Map<String, dynamic>) {
        add(['agent', 'model', 'credentials'], 'credentials must be an object');
      } else {
        unknown(credentials, {'apiKeyEnv'}, ['agent', 'model', 'credentials']);
        final env = credentials['apiKeyEnv'];
        if (env is! String || !_envName.hasMatch(env)) {
          add(['agent', 'model', 'credentials', 'apiKeyEnv'],
              'apiKeyEnv must be an environment variable name');
        }
      }
    }
    if (model.containsKey('timeoutMs')) {
      final timeout = model['timeoutMs'];
      if (timeout is! int || timeout < 1 || timeout > _maxPortableInt) {
        add(['agent', 'model', 'timeoutMs'], 'timeoutMs is outside the portable range');
      }
    }

    final governance = agent['governance'] is Map<String, dynamic>
        ? agent['governance'] as Map<String, dynamic>
        : <String, dynamic>{};
    if (agent['governance'] is! Map<String, dynamic>) {
      add(['agent', 'governance'], 'governance is required');
    }
    unknown(governance, {'policy', 'toolScope'}, ['agent', 'governance']);
    if (governance.containsKey('policy')) {
      final policy = governance['policy'];
      if (policy is! Map<String, dynamic>) {
        add(['agent', 'governance', 'policy'], 'policy must be an object');
      } else {
        unknown(policy, {'mode', 'binding'}, ['agent', 'governance', 'policy']);
        final mode = policy['mode'];
        if (mode == 'required') {
          if (policy['binding'] is! String || (policy['binding'] as String).isEmpty) {
            add(['agent', 'governance', 'policy', 'binding'], 'required policy needs a binding');
          }
        } else if (mode == 'none') {
          if (policy['binding'] is String && (policy['binding'] as String).isNotEmpty) {
            add(['agent', 'governance', 'policy', 'binding'],
                'no-policy mode must not set a binding');
          }
        } else {
          add(['agent', 'governance', 'policy', 'mode'], 'unsupported policy mode');
        }
      }
    }
    final scope = governance['toolScope'] is Map<String, dynamic>
        ? governance['toolScope'] as Map<String, dynamic>
        : <String, dynamic>{};
    if (governance['toolScope'] is! Map<String, dynamic>) {
      add(['agent', 'governance', 'toolScope'], 'toolScope is required');
    }
    unknown(scope, {'mode', 'names'}, ['agent', 'governance', 'toolScope']);
    final scopeMode = scope['mode'];
    final names = scope['names'];
    if (scopeMode == 'none' || scopeMode == 'all-registered') {
      if (names is List && names.isNotEmpty) {
        add(['agent', 'governance', 'toolScope', 'names'],
            'names are not valid for this scope mode');
      }
    } else if (scopeMode == 'named') {
      final valid = names is List &&
          names.isNotEmpty &&
          names.every((name) => name is String && name.isNotEmpty);
      if (!valid) {
        add(['agent', 'governance', 'toolScope', 'names'], 'named scope needs non-empty names');
      } else if (names.toSet().length != names.length) {
        add(['agent', 'governance', 'toolScope', 'names'], 'named scope names must be unique');
      }
    } else {
      add(['agent', 'governance', 'toolScope', 'mode'], 'unsupported tool scope mode');
    }

    if (agent.containsKey('tools')) {
      final tools = agent['tools'];
      if (tools is! List) {
        add(['agent', 'tools'], 'tools must be an array');
      } else {
        for (var index = 0; index < tools.length; index++) {
          final path = ['agent', 'tools', '$index'];
          final tool = tools[index];
          if (tool is! Map<String, dynamic>) {
            add(path, 'tool entry must be an object');
            continue;
          }
          unknown(tool, {'name', 'binding'}, path);
          if (tool['name'] is! String || (tool['name'] as String).isEmpty) {
            add([...path, 'name'], 'tool name is required');
          }
          if (tool['binding'] is! String || (tool['binding'] as String).isEmpty) {
            add([...path, 'binding'], 'tool binding is required');
          }
        }
      }
    }
    if (agent.containsKey('limits')) {
      final limits = agent['limits'];
      if (limits is! Map<String, dynamic>) {
        add(['agent', 'limits'], 'limits must be an object');
      } else {
        unknown(limits, {'maxSteps'}, ['agent', 'limits']);
        if (limits.containsKey('maxSteps')) {
          final maxSteps = limits['maxSteps'];
          if (maxSteps is! int || maxSteps < 1 || maxSteps > _maxPortableInt) {
            add(['agent', 'limits', 'maxSteps'], 'maxSteps is outside the portable range');
          }
        }
      }
    }
    if (agent.containsKey('requirements')) {
      final requirements = agent['requirements'];
      if (requirements is! List) {
        add(['agent', 'requirements'], 'requirements must be an array');
      } else {
        final seen = <String>{};
        for (var index = 0; index < requirements.length; index++) {
          final path = ['agent', 'requirements', '$index'];
          final requirement = requirements[index];
          if (requirement is! String || !_requirement.hasMatch(requirement)) {
            add(path, 'invalid capability identifier');
            continue;
          }
          if (!seen.add(requirement)) {
            add(path, 'duplicate capability identifier');
          }
        }
      }
    }
    if (document.containsKey('extensions')) {
      final extensions = document['extensions'];
      if (extensions is! List) {
        add(['extensions'], 'extensions must be an array');
      } else {
        for (var index = 0; index < extensions.length; index++) {
          final path = ['extensions', '$index'];
          final extension = extensions[index];
          if (extension is! Map<String, dynamic>) {
            add(path, 'extension entry must be an object');
            continue;
          }
          unknown(extension, {'id', 'required', 'config'}, path);
          final id = extension['id'];
          if (id is! String || !_extensionId.hasMatch(id)) {
            add([...path, 'id'], 'extension id must be a versioned stable identifier');
          }
          if (extension.containsKey('required') &&
              extension['required'] is! bool) {
            add([...path, 'required'], 'required must be a boolean');
          }
          if (extension.containsKey('config') &&
              extension['config'] is! Map<String, dynamic>) {
            add([...path, 'config'], 'extension config must be a JSON object');
          }
        }
      }
    }
    if (document.containsKey('mcpServers')) {
      final servers = document['mcpServers'];
      if (servers is! List) {
        add(['mcpServers'], 'mcpServers must be an array');
      } else {
        const allowedCapabilities = {'tools.list', 'tools.call', 'tools.read'};
        for (var index = 0; index < servers.length; index++) {
          final path = ['mcpServers', '$index'];
          final server = servers[index];
          if (server is! Map<String, dynamic>) {
            add(path, 'MCP server entry must be an object');
            continue;
          }
          unknown(server,
              {'id', 'transport', 'required', 'capabilities', 'binding'}, path);
          final id = server['id'];
          if (id is! String || !_extensionId.hasMatch(id)) {
            add([...path, 'id'],
                'MCP server id must be a versioned stable identifier');
          }
          if (server['transport'] != 'host-bound') {
            add([...path, 'transport'],
                'only host-bound MCP transport is supported');
          }
          if (server.containsKey('required') && server['required'] is! bool) {
            add([...path, 'required'], 'required must be a boolean');
          }
          if (server['binding'] is! String ||
              (server['binding'] as String).isEmpty) {
            add([...path, 'binding'], 'MCP server binding is required');
          }
          if (server.containsKey('capabilities')) {
            final capabilities = server['capabilities'];
            if (capabilities is! List) {
              add([...path, 'capabilities'], 'capabilities must be an array');
            } else {
              final seen = <String>{};
              for (var capIndex = 0;
                  capIndex < capabilities.length;
                  capIndex++) {
                final capability = capabilities[capIndex];
                final capPath = [...path, 'capabilities', '$capIndex'];
                if (capability is! String ||
                    !allowedCapabilities.contains(capability)) {
                  add(capPath, 'unsupported MCP capability');
                } else if (!seen.add(capability)) {
                  add(capPath, 'duplicate MCP capability');
                }
              }
            }
          }
        }
      }
    }
    return out;
  }

  static List<PortableDiagnostic> _semantics(
    Map<String, dynamic> document,
    bool allowNoPolicy,
  ) {
    final out = <PortableDiagnostic>[];
    void add(String code, List<String> path, String message) => out
        .add(PortableDiagnostic('semantics', code, path, message));
    final agent = document['agent'] is Map<String, dynamic>
        ? document['agent'] as Map<String, dynamic>
        : <String, dynamic>{};
    final governance = agent['governance'] is Map<String, dynamic>
        ? agent['governance'] as Map<String, dynamic>
        : <String, dynamic>{};
    final policy = governance['policy'];
    if (policy is! Map<String, dynamic>) {
      add('CONFIG_POLICY_REQUIRED', ['agent', 'governance', 'policy'],
          'policy must be explicitly configured or explicitly opted out');
    } else {
      if (policy['mode'] == 'none' && !allowNoPolicy) {
        add('CONFIG_POLICY_NOT_PERMITTED', ['agent', 'governance', 'policy', 'mode'],
            'no-policy mode requires a trusted host opt-in');
      }
      final binding = policy['binding'];
      if (binding is String && binding.isNotEmpty && !_bindingSafe(binding)) {
        add('CONFIG_BINDING_INVALID', ['agent', 'governance', 'policy', 'binding'],
            'binding must be a stable identifier, not a URL or path');
      }
    }
    final declared = <String>{};
    final duplicates = <String>{};
    final tools = agent['tools'];
    if (tools is List) {
      for (var index = 0; index < tools.length; index++) {
        final tool = tools[index];
        if (tool is! Map<String, dynamic>) continue;
        final name = tool['name'];
        if (name is String) {
          if (!declared.add(name)) duplicates.add(name);
        }
        final binding = tool['binding'];
        if (binding is String && binding.isNotEmpty && !_bindingSafe(binding)) {
          add('CONFIG_BINDING_INVALID', ['agent', 'tools', '$index', 'binding'],
              'binding must be a stable identifier, not a URL or path');
        }
      }
    }
    for (final name in duplicates.toList()..sort()) {
      add('CONFIG_DUPLICATE_TOOL', ['agent', 'tools'], 'duplicate tool name');
    }
    final scope = governance['toolScope'];
    if (scope is Map<String, dynamic> && scope['mode'] == 'named') {
      final names = scope['names'];
      if (names is List) {
        for (var index = 0; index < names.length; index++) {
          final name = names[index];
          if (name is String && !declared.contains(name)) {
            add('CONFIG_SCOPE_UNKNOWN_TOOL',
                ['agent', 'governance', 'toolScope', 'names', '$index'],
                'named scope references an undeclared tool');
          }
        }
      }
    }
    final declaredExtensions = <String>{};
    var duplicateExtension = false;
    final extensions = document['extensions'];
    if (extensions is List) {
      for (final node in extensions) {
        if (node is! Map<String, dynamic>) continue;
        final id = node['id'];
        if (id is String && !declaredExtensions.add(id)) duplicateExtension = true;
      }
    }
    if (duplicateExtension) {
      add('CONFIG_DUPLICATE_EXTENSION', ['extensions'], 'duplicate extension id');
    }
    final declaredServers = <String>{};
    var duplicateServer = false;
    final servers = document['mcpServers'];
    if (servers is List) {
      for (var index = 0; index < servers.length; index++) {
        final server = servers[index];
        if (server is! Map<String, dynamic>) continue;
        final id = server['id'];
        if (id is String && !declaredServers.add(id)) duplicateServer = true;
        final binding = server['binding'];
        if (binding is String &&
            binding.isNotEmpty &&
            !_bindingSafe(binding)) {
          add('CONFIG_BINDING_INVALID',
              ['mcpServers', '$index', 'binding'],
              'binding must be a stable identifier, not a URL or path');
        }
      }
    }
    if (duplicateServer) {
      add('CONFIG_DUPLICATE_MCP_SERVER', ['mcpServers'],
          'duplicate MCP server id');
    }
    return out;
  }

  static bool _hasNull(Object? value) {
    if (value == null) return true;
    if (value is Map) {
      return value.values.any(_hasNull);
    }
    if (value is List) {
      return value.any(_hasNull);
    }
    return false;
  }

  static bool _bindingSafe(String value) =>
      value.isNotEmpty &&
      !value.startsWith('.') &&
      !value.contains('://') &&
      !value.contains('/') &&
      !value.contains('\\') &&
      !value.contains(' ') &&
      !value.contains('\t') &&
      !value.contains('\n');

  static int _stageOrder(String stage) => switch (stage) {
        'parse' => 0,
        'schema' => 1,
        'semantics' => 2,
        'binding' => 3,
        _ => 4,
      };

  static PortableConfigException _parseError(String code, String message) =>
      PortableConfigException([
        PortableDiagnostic('parse', code, const [], message),
      ]);

  static PortableConfigException _failure(
    String code,
    List<String> path,
    String message,
  ) =>
      PortableConfigException([
        PortableDiagnostic('semantics', code, path, message),
      ]);

  static PortableConfigException _bindingFailure(
    String code,
    List<String> path,
    String message,
  ) =>
      PortableConfigException([
        PortableDiagnostic('binding', code, path, message),
      ]);
}
