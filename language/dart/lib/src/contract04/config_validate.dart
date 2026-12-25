import 'dart:convert';
import 'dart:io';

import 'config_assembly.dart';
import 'config_schema.dart';
import 'config_types.dart';
import 'json_strict.dart';

/// Public `0.4.0` portable-configuration validation and native assembly entry.
///
/// Bound to exact contract `0.4.0`; never downgrades to the legacy `0.3.0` loader.
/// The legacy experimental loader remains in `tool/portable_config.dart`.
class Contract04Config {
  Contract04Config._();

  /// Exact execution contract version accepted by this assembler.
  static const String supportedContract = '0.4.0';

  /// Historical execution contract version bound to the legacy loader.
  static const String legacyContract = '0.3.0';

  static const Map<String, int> _stageOrder = <String, int>{
    'parse': 0,
    'schema': 1,
    'semantics': 2,
    'binding': 3,
    'run': 4,
  };

  /// Validates a JSON string or UTF-8 byte list and returns sorted diagnostics.
  static List<Contract04Diagnostic> validate(
    dynamic data, {
    bool hostAllowNoPolicy = false,
  }) =>
      parse(data, hostAllowNoPolicy: hostAllowNoPolicy).diagnostics;

  /// Validates UTF-8 bytes and returns diagnostics (including invalid UTF-8).
  static List<Contract04Diagnostic> validateBytes(
    List<int> bytes, {
    bool hostAllowNoPolicy = false,
  }) =>
      validate(bytes, hostAllowNoPolicy: hostAllowNoPolicy);

  /// Reads and validates a UTF-8 JSON file.
  static List<Contract04Diagnostic> validateFile(
    String path, {
    bool hostAllowNoPolicy = false,
  }) {
    try {
      final file = File(path);
      final length = file.lengthSync();
      if (length > Contract04Json.maxInputBytes) {
        return <Contract04Diagnostic>[
          const Contract04Diagnostic('parse', 'CONFIG_JSON_TOO_LARGE',
              <Object>[], 'configuration exceeds the input limit'),
        ];
      }
      final bytes = file.readAsBytesSync();
      return validateBytes(bytes, hostAllowNoPolicy: hostAllowNoPolicy);
    } on FileSystemException {
      return <Contract04Diagnostic>[
        const Contract04Diagnostic('parse', 'CONFIG_JSON_INVALID', <Object>[],
            'configuration file could not be read'),
      ];
    }
  }

  /// Strictly parses and validates a string or byte list without side effects.
  static Contract04ParseResult parse(
    dynamic data, {
    bool hostAllowNoPolicy = false,
  }) {
    final List<int> bytes;
    if (data is String) {
      bytes = utf8.encode(data);
    } else if (data is List) {
      try {
        bytes = List<int>.unmodifiable(data.cast<int>());
      } on Object {
        return _invalidInputResult();
      }
    } else {
      return _invalidInputResult();
    }

    final Map<String, dynamic> document;
    try {
      document = Contract04Json.parseDocumentBytes(bytes);
    } on Contract04JsonException catch (error) {
      return Contract04ParseResult(diagnostics: <Contract04Diagnostic>[
        Contract04Diagnostic(
            'parse', error.code, const <Object>[], error.message),
      ]);
    }
    return Contract04ParseResult(
      document: document,
      diagnostics:
          validateDocument(document, hostAllowNoPolicy: hostAllowNoPolicy),
    );
  }

  /// Validates an already-parsed JSON object with schema and semantic checks.
  static List<Contract04Diagnostic> validateDocument(
    Map<String, dynamic> document, {
    bool hostAllowNoPolicy = false,
  }) {
    final out = <Contract04Diagnostic>[
      ...Contract04ConfigSchema.schemaDiagnostics(document),
      ...semanticDiagnostics(document, hostAllowNoPolicy: hostAllowNoPolicy),
    ]..sort(compareDiagnostics);
    return List<Contract04Diagnostic>.unmodifiable(out);
  }

  /// Cross-field semantic diagnostics not expressible in `v1.schema.json`.
  static List<Contract04Diagnostic> semanticDiagnostics(
    Map<String, dynamic> document, {
    bool hostAllowNoPolicy = false,
  }) {
    final out = <Contract04Diagnostic>[];
    void add(String code, List<Object> path, String message) =>
        out.add(Contract04Diagnostic('semantics', code, path, message));

    final version = document['contractVersion'];
    if (version is String &&
        RegExp(r'^[0-9]+\.[0-9]+\.[0-9]+$').hasMatch(version) &&
        version != supportedContract) {
      add('CONFIG_CONTRACT_UNSUPPORTED', const ['contractVersion'],
          'execution contract must match the installed release');
    }
    final agent = _mapping(document['agent']);
    final governance = _mapping(agent['governance']);
    final policyValue = governance['policy'];
    if (policyValue == null) {
      add(
          'CONFIG_POLICY_REQUIRED',
          const <Object>['agent', 'governance', 'policy'],
          'policy must be explicitly configured or explicitly opted out');
    }
    final policy = _mapping(policyValue);
    if (policy['mode'] == 'none' && !hostAllowNoPolicy) {
      add(
          'CONFIG_POLICY_NOT_PERMITTED',
          const <Object>['agent', 'governance', 'policy', 'mode'],
          'no-policy mode requires a trusted host opt-in');
    }
    final policyBinding = policy['binding'];
    if (policyBinding is String && !_bindingSafe(policyBinding)) {
      add(
          'CONFIG_BINDING_INVALID',
          const <Object>['agent', 'governance', 'policy', 'binding'],
          'binding must be a stable identifier, not a URL or path');
    }

    final declaredTools = <String>{};
    final duplicateTools = <String>{};
    final tools = agent['tools'];
    if (tools is List) {
      for (var index = 0; index < tools.length; index++) {
        final tool = _mapping(tools[index]);
        final name = tool['name'];
        if (name is String && !declaredTools.add(name)) {
          duplicateTools.add(name);
        }
        final binding = tool['binding'];
        if (binding is String && !_bindingSafe(binding)) {
          add(
              'CONFIG_BINDING_INVALID',
              <Object>['agent', 'tools', index, 'binding'],
              'binding must be a stable identifier, not a URL or path');
        }
      }
    }
    final sortedToolDuplicates = duplicateTools.toList()..sort();
    for (final _ in sortedToolDuplicates) {
      add('CONFIG_DUPLICATE_TOOL', const <Object>['agent', 'tools'],
          'duplicate tool name');
    }

    final scope = _mapping(governance['toolScope']);
    if (scope['mode'] == 'named') {
      final names = scope['names'];
      if (names is List) {
        for (var index = 0; index < names.length; index++) {
          final name = names[index];
          if (name is String && !declaredTools.contains(name)) {
            add(
                'CONFIG_SCOPE_UNKNOWN_TOOL',
                <Object>['agent', 'governance', 'toolScope', 'names', index],
                'named scope references undeclared tool');
          }
        }
      }
    }

    var duplicateExtension = false;
    final declaredExtensions = <String>{};
    final extensions = document['extensions'];
    if (extensions is List) {
      for (final item in extensions) {
        final id = _mapping(item)['id'];
        if (id is String && !declaredExtensions.add(id))
          duplicateExtension = true;
      }
    }
    if (duplicateExtension) {
      add('CONFIG_DUPLICATE_EXTENSION', const <Object>['extensions'],
          'duplicate extension id');
    }

    var duplicateServer = false;
    final declaredServers = <String>{};
    final servers = document['mcpServers'];
    if (servers is List) {
      for (var index = 0; index < servers.length; index++) {
        final server = _mapping(servers[index]);
        final id = server['id'];
        if (id is String && !declaredServers.add(id)) duplicateServer = true;
        final binding = server['binding'];
        if (binding is String && binding.isNotEmpty && !_bindingSafe(binding)) {
          add(
              'CONFIG_BINDING_INVALID',
              <Object>['mcpServers', index, 'binding'],
              'binding must be a stable identifier, not a URL or path');
        }
      }
    }
    if (duplicateServer) {
      add('CONFIG_DUPLICATE_MCP_SERVER', const <Object>['mcpServers'],
          'duplicate MCP server id');
    }
    return out;
  }

  /// Compares diagnostics by stage order, then path, then code.
  static int compareDiagnostics(
      Contract04Diagnostic left, Contract04Diagnostic right) {
    final stage =
        (_stageOrder[left.stage] ?? 9).compareTo(_stageOrder[right.stage] ?? 9);
    if (stage != 0) return stage;
    final length = left.path.length < right.path.length
        ? left.path.length
        : right.path.length;
    for (var index = 0; index < length; index++) {
      final a = left.path[index];
      final b = right.path[index];
      if (a == b) continue;
      if (a is int && b is int) return a.compareTo(b);
      return a.toString().compareTo(b.toString());
    }
    final pathLength = left.path.length.compareTo(right.path.length);
    if (pathLength != 0) return pathLength;
    return left.code.compareTo(right.code);
  }

  /// Assembles a `0.4.0` public Agent handle after strict validation and preflight.
  ///
  /// Preflight checks all bindings, capabilities, MCP identities, and extension
  /// plans before resolving a model factory, opening any owned transport, or
  /// installing/activating any extension. On failure throws [Contract04ConfigException].
  static Future<Contract04AssemblyHandle> assemble(
    dynamic data,
    Contract04Bindings bindings, {
    bool hostAllowNoPolicy = false,
    bool allowNoPolicy = false,
    String? installedContract,
    int? maxStepsCeiling,
    Duration openTimeout = const Duration(seconds: 5),
    Duration cleanupTimeout = const Duration(seconds: 1),
    bool Function()? cancel,
  }) =>
      Contract04Assembler.assemble(
        data,
        bindings,
        hostAllowNoPolicy: hostAllowNoPolicy,
        allowNoPolicy: allowNoPolicy,
        installedContract: installedContract,
        maxStepsCeiling: maxStepsCeiling,
        openTimeout: openTimeout,
        cleanupTimeout: cleanupTimeout,
        cancel: cancel,
      );

  /// Alias for [assemble] returning a runnable handle.
  static Future<Contract04AssemblyHandle> load(
    dynamic data,
    Contract04Bindings bindings, {
    bool hostAllowNoPolicy = false,
    bool allowNoPolicy = false,
    int? maxStepsCeiling,
  }) =>
      assemble(
        data,
        bindings,
        hostAllowNoPolicy: hostAllowNoPolicy,
        allowNoPolicy: allowNoPolicy,
        maxStepsCeiling: maxStepsCeiling,
      );

  static Contract04ParseResult _invalidInputResult() => Contract04ParseResult(
        diagnostics: const <Contract04Diagnostic>[
          Contract04Diagnostic('parse', 'CONFIG_JSON_INVALID', <Object>[],
              'configuration input must be string or UTF-8 bytes'),
        ],
      );

  static Map<String, dynamic> _mapping(dynamic value) => value
          is Map<String, dynamic>
      ? value
      : (value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{});

  static bool _bindingSafe(String value) =>
      value.isNotEmpty &&
      !value.startsWith('.') &&
      !value.contains('://') &&
      !value.contains('/') &&
      !value.contains('\\') &&
      !value.contains(' ') &&
      !value.contains('\t') &&
      !value.contains('\n');
}
