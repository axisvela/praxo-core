/// A structured configuration diagnostic (stage, code, path, message).
class Contract04Diagnostic {
  /// Diagnostic stage (`parse`, `schema`, `semantics`, or `binding`).
  final String stage;

  /// Stable diagnostic code.
  final String code;

  /// Structural path segments to the failing field or resource.
  final List<Object> path;

  /// Sanitized human-readable message (never includes input secrets).
  final String message;

  /// Creates a Contract04Diagnostic instance.
  const Contract04Diagnostic(this.stage, this.code, this.path, this.message);

  /// Converts this diagnostic to a JSON-compatible map.
  Map<String, dynamic> toMap() => <String, dynamic>{
        'stage': stage,
        'code': code,
        'path': List<Object>.of(path),
        'message': message,
      };

  /// Creates a detached copy of this diagnostic.
  Contract04Diagnostic copy() =>
      Contract04Diagnostic(stage, code, List<Object>.of(path), message);

  @override
  String toString() => '$stage/$code ${path.join('.')}: $message';
}

/// JSON Schema checks for `praxo.config/v1` against `v1.schema.json`.
class Contract04ConfigSchema {
  Contract04ConfigSchema._();

  /// Maximum portable integer value accepted by the schema.
  static const int maxPortableInt = 2147483647;

  static final RegExp _semver = RegExp(r'^[0-9]+\.[0-9]+\.[0-9]+$');
  static final RegExp _mcpId =
      RegExp(r'^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)*\.v[0-9]+$');
  static final RegExp _extensionId =
      RegExp(r'^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.v[0-9]+$');
  static final RegExp _envName = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');
  static final RegExp _requirement = RegExp(r'^[a-z0-9][a-z0-9.-]*$');
  static final RegExp _whitespaceOrControl = RegExp(r'[\s\x00-\x1f]');

  /// Validates [document] shape and returns sorted-schema diagnostics.
  static List<Contract04Diagnostic> schemaDiagnostics(
      Map<String, dynamic> document) {
    final out = <Contract04Diagnostic>[];
    void add(List<Object> path, String message) => out.add(
        Contract04Diagnostic('schema', 'CONFIG_SCHEMA_INVALID', path, message));

    _checkKeys(
      document,
      const {
        'apiVersion',
        'contractVersion',
        'agent',
        'extensions',
        'mcpServers'
      },
      const {'apiVersion', 'contractVersion', 'agent'},
      const <Object>[],
      add,
    );
    if (document['apiVersion'] != 'praxo.config/v1') {
      add(const ['apiVersion'], 'unsupported apiVersion');
    }
    final contract = document['contractVersion'];
    if (contract is! String || !_semver.hasMatch(contract)) {
      add(const ['contractVersion'],
          'contractVersion must be a semantic version string');
    }
    if (document.containsKey('agent')) {
      _checkAgent(document['agent'], add);
    }
    if (document.containsKey('extensions')) {
      _checkExtensions(document['extensions'], add);
    }
    if (document.containsKey('mcpServers')) {
      _checkMcpServers(document['mcpServers'], add);
    }
    return out;
  }

  /// Whether [value] is a portable integer in `[min, maxPortableInt]`.
  static bool isPortableInt(dynamic value, {int min = 0}) =>
      value is int && value >= min && value <= maxPortableInt;

  static void _checkAgent(
      dynamic agent, void Function(List<Object>, String) add) {
    const path = <Object>['agent'];
    if (agent is! Map<String, dynamic>) {
      add(path, 'agent must be an object');
      return;
    }
    _checkKeys(
      agent,
      const {'model', 'governance', 'tools', 'limits', 'requirements'},
      const {'model', 'governance'},
      path,
      add,
    );
    if (agent.containsKey('model')) _checkModel(agent['model'], add);
    if (agent.containsKey('governance'))
      _checkGovernance(agent['governance'], add);
    if (agent.containsKey('tools')) _checkTools(agent['tools'], add);
    if (agent.containsKey('limits')) _checkLimits(agent['limits'], add);
    if (agent.containsKey('requirements')) {
      _checkRequirements(agent['requirements'], add);
    }
  }

  static void _checkModel(
      dynamic model, void Function(List<Object>, String) add) {
    const path = <Object>['agent', 'model'];
    if (model is! Map<String, dynamic>) {
      add(path, 'model must be an object');
      return;
    }
    _checkKeys(
      model,
      const {'adapter', 'model', 'baseUrl', 'credentials', 'timeoutMs'},
      const {'adapter', 'model'},
      path,
      add,
    );
    for (final field in const ['adapter', 'model']) {
      if (!_nonEmptyString(model[field])) {
        add(<Object>[...path, field], '$field must be a non-empty string');
      }
    }
    if (model.containsKey('baseUrl')) {
      final base = model['baseUrl'];
      var valid = false;
      if (base is String &&
          (base.startsWith('http://') || base.startsWith('https://')) &&
          !_whitespaceOrControl.hasMatch(base)) {
        final uri = Uri.tryParse(base);
        valid = uri != null && uri.host.isNotEmpty;
      }
      if (!valid) {
        add(<Object>[...path, 'baseUrl'], 'baseUrl must be an HTTP(S) URI');
      }
    }
    if (model.containsKey('credentials')) {
      _checkCredentials(
          model['credentials'], <Object>[...path, 'credentials'], add);
    }
    if (model.containsKey('timeoutMs') &&
        !isPortableInt(model['timeoutMs'], min: 1)) {
      add(<Object>[...path, 'timeoutMs'],
          'timeoutMs is outside the portable range');
    }
  }

  static void _checkCredentials(dynamic credentials, List<Object> path,
      void Function(List<Object>, String) add) {
    if (credentials is! Map<String, dynamic>) {
      add(path, 'credentials must be an object');
      return;
    }
    _checkKeys(
        credentials, const {'apiKeyEnv'}, const {'apiKeyEnv'}, path, add);
    final env = credentials['apiKeyEnv'];
    if (env is! String || !_envName.hasMatch(env)) {
      add(<Object>[...path, 'apiKeyEnv'],
          'apiKeyEnv must be an environment variable name');
    }
  }

  static void _checkGovernance(
      dynamic governance, void Function(List<Object>, String) add) {
    const path = <Object>['agent', 'governance'];
    if (governance is! Map<String, dynamic>) {
      add(path, 'governance must be an object');
      return;
    }
    _checkKeys(governance, const {'policy', 'toolScope'}, const {'toolScope'},
        path, add);
    if (governance.containsKey('policy')) {
      _checkPolicy(governance['policy'], <Object>[...path, 'policy'], add);
    }
    if (governance.containsKey('toolScope')) {
      _checkToolScope(
          governance['toolScope'], <Object>[...path, 'toolScope'], add);
    }
  }

  static void _checkPolicy(dynamic policy, List<Object> path,
      void Function(List<Object>, String) add) {
    if (policy is! Map<String, dynamic>) {
      add(path, 'policy must be an object');
      return;
    }
    _checkKeys(policy, const {'mode', 'binding'}, const {'mode'}, path, add);
    final mode = policy['mode'];
    if (mode is! String || (mode != 'required' && mode != 'none')) {
      add(<Object>[...path, 'mode'], 'unsupported policy mode');
    }
    if (policy.containsKey('binding') && !_nonEmptyString(policy['binding'])) {
      add(<Object>[...path, 'binding'], 'binding must be a non-empty string');
    }
    if (mode == 'required') {
      if (!policy.containsKey('binding')) {
        add(<Object>[...path, 'binding'], 'required policy needs a binding');
      }
    } else if (mode == 'none' && policy.containsKey('binding')) {
      add(<Object>[...path, 'binding'],
          'binding is not permitted for this policy mode');
    }
  }

  static void _checkToolScope(dynamic scope, List<Object> path,
      void Function(List<Object>, String) add) {
    if (scope is! Map<String, dynamic>) {
      add(path, 'toolScope must be an object');
      return;
    }
    _checkKeys(scope, const {'mode', 'names'}, const {'mode'}, path, add);
    final mode = scope['mode'];
    final knownMode = mode is String &&
        (mode == 'none' || mode == 'named' || mode == 'all-registered');
    if (!knownMode) {
      add(<Object>[...path, 'mode'], 'unsupported tool scope mode');
    }
    if (scope.containsKey('names')) {
      final names = scope['names'];
      final valid = names is List &&
          names.isNotEmpty &&
          _uniqueStrings(names) &&
          names.every(_nonEmptyString);
      if (!valid) {
        add(<Object>[...path, 'names'],
            'names must be a non-empty unique string array');
      }
    }
    if (mode == 'named') {
      if (!scope.containsKey('names')) {
        add(<Object>[...path, 'names'], 'named scope requires names');
      }
    } else if (scope.containsKey('names')) {
      add(<Object>[...path, 'names'],
          'names are not permitted for this scope mode');
    }
  }

  static void _checkTools(
      dynamic tools, void Function(List<Object>, String) add) {
    const path = <Object>['agent', 'tools'];
    if (tools is! List) {
      add(path, 'tools must be an array');
      return;
    }
    for (var index = 0; index < tools.length; index++) {
      final entryPath = <Object>[...path, index];
      final tool = tools[index];
      if (tool is! Map<String, dynamic>) {
        add(entryPath, 'tool entry must be an object');
        continue;
      }
      _checkKeys(tool, const {'name', 'binding'}, const {'name', 'binding'},
          entryPath, add);
      for (final field in const ['name', 'binding']) {
        if (!_nonEmptyString(tool[field])) {
          add(<Object>[...entryPath, field],
              '$field must be a non-empty string');
        }
      }
    }
  }

  static void _checkLimits(
      dynamic limits, void Function(List<Object>, String) add) {
    const path = <Object>['agent', 'limits'];
    if (limits is! Map<String, dynamic>) {
      add(path, 'limits must be an object');
      return;
    }
    _checkKeys(limits, const {'maxSteps'}, const <String>{}, path, add);
    if (limits.containsKey('maxSteps') &&
        !isPortableInt(limits['maxSteps'], min: 1)) {
      add(<Object>[...path, 'maxSteps'],
          'maxSteps is outside the portable range');
    }
  }

  static void _checkRequirements(
      dynamic requirements, void Function(List<Object>, String) add) {
    const path = <Object>['agent', 'requirements'];
    if (requirements is! List) {
      add(path, 'requirements must be an array');
      return;
    }
    if (!_uniqueStrings(requirements)) {
      add(path, 'requirements must be unique');
    }
    for (var index = 0; index < requirements.length; index++) {
      final requirement = requirements[index];
      if (requirement is! String || !_requirement.hasMatch(requirement)) {
        add(<Object>[...path, index], 'invalid capability identifier');
      }
    }
  }

  static void _checkExtensions(
      dynamic extensions, void Function(List<Object>, String) add) {
    const path = <Object>['extensions'];
    if (extensions is! List) {
      add(path, 'extensions must be an array');
      return;
    }
    for (var index = 0; index < extensions.length; index++) {
      final entryPath = <Object>[...path, index];
      final extension = extensions[index];
      if (extension is! Map<String, dynamic>) {
        add(entryPath, 'extension entry must be an object');
        continue;
      }
      _checkKeys(extension, const {'id', 'required', 'config'}, const {'id'},
          entryPath, add);
      final id = extension['id'];
      if (id is! String || !_extensionId.hasMatch(id)) {
        add(<Object>[...entryPath, 'id'],
            'extension id must be a versioned stable identifier');
      }
      if (extension.containsKey('required') && extension['required'] is! bool) {
        add(<Object>[...entryPath, 'required'], 'required must be a boolean');
      }
      if (extension.containsKey('config') &&
          extension['config'] is! Map<String, dynamic>) {
        add(<Object>[...entryPath, 'config'],
            'extension config must be a JSON object');
      }
    }
  }

  static void _checkMcpServers(
      dynamic servers, void Function(List<Object>, String) add) {
    const path = <Object>['mcpServers'];
    if (servers is! List) {
      add(path, 'mcpServers must be an array');
      return;
    }
    const allowedCapabilities = {'tools.list', 'tools.call', 'tools.read'};
    for (var index = 0; index < servers.length; index++) {
      final entryPath = <Object>[...path, index];
      final server = servers[index];
      if (server is! Map<String, dynamic>) {
        add(entryPath, 'MCP server entry must be an object');
        continue;
      }
      _checkKeys(
        server,
        const {'id', 'transport', 'required', 'capabilities', 'binding'},
        const {'id', 'transport', 'binding'},
        entryPath,
        add,
      );
      final id = server['id'];
      if (id is! String || !_mcpId.hasMatch(id)) {
        add(<Object>[...entryPath, 'id'], 'invalid MCP server id');
      }
      if (server['transport'] != 'host-bound') {
        add(<Object>[...entryPath, 'transport'],
            'transport must be host-bound');
      }
      if (server.containsKey('required') && server['required'] is! bool) {
        add(<Object>[...entryPath, 'required'], 'required must be a boolean');
      }
      if (!_nonEmptyString(server['binding'])) {
        add(<Object>[...entryPath, 'binding'],
            'binding must be a non-empty string');
      }
      if (server.containsKey('capabilities')) {
        final caps = server['capabilities'];
        final valid = caps is List &&
            _uniqueStrings(caps) &&
            caps.every(
                (cap) => cap is String && allowedCapabilities.contains(cap));
        if (!valid) {
          add(<Object>[...entryPath, 'capabilities'],
              'unsupported or duplicate MCP capability');
        }
      }
    }
  }

  static void _checkKeys(
    Map<String, dynamic> object,
    Set<String> allowed,
    Set<String> required,
    List<Object> path,
    void Function(List<Object>, String) add,
  ) {
    for (final key in required) {
      if (!object.containsKey(key)) {
        add(<Object>[...path, key], 'required field is missing');
      }
    }
    for (final key in object.keys) {
      if (!allowed.contains(key)) {
        add(<Object>[...path, key], 'unknown field');
      }
    }
  }

  static bool _nonEmptyString(dynamic value) =>
      value is String && value.isNotEmpty;

  static bool _uniqueStrings(List<dynamic> items) {
    final seen = <String>{};
    for (final item in items) {
      if (item is! String || !seen.add(item)) return false;
    }
    return true;
  }
}
