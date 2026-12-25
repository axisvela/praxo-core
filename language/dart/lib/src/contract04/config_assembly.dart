import 'dart:async';
import 'dart:convert';

import '../agent.dart';
import '../errors.dart';
import '../models.dart';
import 'config_lifecycle.dart';
import 'config_schema.dart';
import 'config_types.dart';
import 'config_validate.dart';
import 'json_strict.dart';
import 'sha256.dart';

part 'config_extensions.dart';
part 'config_mcp.dart';

class _McpOpenEntry {
  final String serverId;
  final List<Object> path;
  final FutureOr<Object?> Function()? open;
  final FutureOr<void> Function(Object resource)? close;

  const _McpOpenEntry(this.serverId, this.path, this.open, this.close);
}

class _ExtensionItem {
  final Contract04ExtensionPlan plan;

  const _ExtensionItem(this.plan);
}

class _Plan {
  final Model model;
  final _SnapshotRegistry registry;
  final Decision Function(Action action)? policy;
  final List<String> scopeNames;
  final bool disableTools;
  final int maxSteps;
  final List<_McpOpenEntry> mcpEntries;
  final Contract04ExtensionInstaller? installer;
  final List<_ExtensionItem> extensions;

  const _Plan({
    required this.model,
    required this.registry,
    required this.policy,
    required this.scopeNames,
    required this.disableTools,
    required this.maxSteps,
    required this.mcpEntries,
    required this.installer,
    required this.extensions,
  });
}

class _SnapshotRegistry extends Registry {
  final Map<String, Tool> _tools;
  final List<ToolSpec> _specs;

  _SnapshotRegistry(this._tools, this._specs);

  @override
  void register(Tool tool) {
    throw UnsupportedError('contract04 tool registry is frozen at assembly');
  }

  @override
  Tool get(String name) {
    final tool = _tools[name];
    if (tool == null) {
      throw PraxoError('TOOL_NOT_FOUND', 'tool not found: $name');
    }
    return tool;
  }

  @override
  List<ToolSpec> specs() => List<ToolSpec>.unmodifiable(_specs);
}

/// Native `0.4.0` preflight, ownership, and Agent assembly pipeline.
class Contract04Assembler {
  Contract04Assembler._();

  /// Assembles a governed public [Agent] after strict preflight and ownership setup.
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
  }) async {
    if (openTimeout <= Duration.zero || cleanupTimeout <= Duration.zero) {
      throw Contract04ConfigException(<Contract04Diagnostic>[
        _diag('binding', 'CONFIG_BINDING_UNRESOLVED', const <Object>[],
            'candidate preparation bounds are unavailable'),
      ]);
    }
    final bytes = _inputBytes(data);
    if (bytes.length > Contract04Json.maxInputBytes) {
      throw Contract04ConfigException(const [
        Contract04Diagnostic(
            'parse', 'CONFIG_JSON_TOO_LARGE', [], 'input limit exceeded'),
      ]);
    }
    final revision = contract04Sha256Hex(bytes);
    final lifetime = Contract04ResourceLifetime(cleanupTimeout: cleanupTimeout);
    final report = Contract04AssemblyReport(
      releaseOwned: lifetime.release,
      revision: revision,
    );

    try {
      final Map<String, dynamic> document;
      try {
        document = Contract04Json.parseDocumentBytes(bytes);
      } on Contract04JsonException catch (error) {
        throw Contract04ConfigException(<Contract04Diagnostic>[
          _diag('parse', error.code, const <Object>[], error.message),
        ]);
      }
      final diagnostics = Contract04Config.validateDocument(
        document,
        hostAllowNoPolicy: hostAllowNoPolicy || allowNoPolicy,
      );
      if (diagnostics.isNotEmpty) {
        throw Contract04ConfigException(diagnostics);
      }
      final expectedContract =
          installedContract ?? Contract04Config.supportedContract;
      if (expectedContract != Contract04Config.supportedContract ||
          document['contractVersion'] != expectedContract) {
        throw Contract04ConfigException(<Contract04Diagnostic>[
          _diag(
              'semantics',
              'CONFIG_CONTRACT_UNSUPPORTED',
              const <Object>['contractVersion'],
              'execution contract is not supported by this implementation'),
        ]);
      }

      if (_cancelled(cancel)) {
        throw _refusal('CONFIG_BINDING_UNRESOLVED', const <Object>[]);
      }
      final plan = await _preflight(document, bindings, report, maxStepsCeiling,
          hostAllowNoPolicy || allowNoPolicy);
      final mcpResources = <String, Object>{};

      for (final entry in plan.mcpEntries) {
        if (entry.open == null) continue;
        if (_cancelled(cancel)) {
          throw _refusal('CONFIG_BINDING_UNRESOLVED', entry.path);
        }
        final resource = await lifetime.openOwned(
          path: entry.path,
          openTimeout: openTimeout,
          open: entry.open!,
          close: entry.close,
        );
        mcpResources[entry.serverId] = resource;
      }

      final installer = plan.installer;
      for (final item in plan.extensions) {
        if (_cancelled(cancel)) {
          throw _refusal(
              'CONFIG_BINDING_UNRESOLVED', const <Object>['extensions']);
        }
        final extPlan = item.plan;
        await lifetime.openOwned(
          path: const <Object>['extensions'],
          openTimeout: openTimeout,
          failureCode: 'CONFIG_EXTENSION_UNRESOLVED',
          open: () async {
            final installed =
                await Future.sync(() => installer!.install!(extPlan));
            if (installed == null) {
              throw StateError('extension install returned no owned resource');
            }
            try {
              await Future.sync(() => installer!.activate!(installed));
            } on Object {
              throw Contract04PartialResourceException(installed);
            }
            return installed;
          },
          close: (resource) => installer!.cleanup!(resource),
        );
        report.extensions.add(extPlan.id);
      }

      if (_cancelled(cancel)) {
        throw _refusal('CONFIG_BINDING_UNRESOLVED', const <Object>[]);
      }

      final options = AgentOptions(
        plan.model,
        tools: plan.registry,
        policy: plan.policy,
        maxSteps: plan.maxSteps,
        allowedTools: plan.scopeNames,
        disableTools: plan.disableTools,
      );
      final Agent agent;
      try {
        agent = Agent(options);
      } on Object {
        throw Contract04ConfigException(<Contract04Diagnostic>[
          _diag('binding', 'CONFIG_ASSEMBLY_FAILED', const <Object>['agent'],
              'governed assembly rejected the resolved configuration'),
        ]);
      }
      final digest = contract04Sha256Hex(utf8.encode(jsonEncode(document)));
      return Contract04AssemblyHandle(
        agent: agent,
        report: report,
        revision: revision,
        definitionDigest: digest,
        mcpResources: mcpResources,
      );
    } on Contract04ConfigException catch (error) {
      final cleanup = await lifetime.release();
      throw Contract04ConfigException(
        <Contract04Diagnostic>[...error.diagnostics, ...cleanup],
        report: report,
        cleanupDiagnostics: cleanup,
      );
    } on Object {
      final cleanup = await lifetime.release();
      throw Contract04ConfigException(
        <Contract04Diagnostic>[
          _diag('binding', 'CONFIG_ASSEMBLY_FAILED', const <Object>['agent'],
              'candidate preparation failed'),
          ...cleanup,
        ],
        report: report,
        cleanupDiagnostics: cleanup,
      );
    }
  }

  static Future<_Plan> _preflight(
    Map<String, dynamic> document,
    Contract04Bindings bindings,
    Contract04AssemblyReport report,
    int? maxStepsCeiling,
    bool hostAllowNoPolicy,
  ) async {
    final agentSpec = _mapping(document['agent']);
    final limits = _mapping(agentSpec['limits']);
    final maxSteps = (limits['maxSteps'] as int?) ?? 8;
    if (maxStepsCeiling != null) {
      if (maxStepsCeiling < 1 || maxStepsCeiling > 2147483647) {
        throw _refusal('CONFIG_HOST_LIMIT_INVALID',
            const <Object>['agent', 'limits', 'maxSteps'],
            stage: 'semantics');
      }
      if (maxSteps > maxStepsCeiling) {
        throw _refusal('CONFIG_LIMIT_EXCEEDS_CEILING',
            const <Object>['agent', 'limits', 'maxSteps'],
            stage: 'semantics');
      }
    }

    final mcpEntries = _preflightMcp(document, bindings, report);
    final requirements =
        (agentSpec['requirements'] as List? ?? const <dynamic>[])
            .whereType<String>();
    for (final requirement in requirements) {
      final supported = bindings.supportsCapability != null
          ? _tryBool(() => bindings.supportsCapability!(requirement))
          : bindings.capabilities.contains(requirement);
      if (!supported) {
        throw _refusal('CONFIG_CAPABILITY_UNSUPPORTED',
            const <Object>['agent', 'requirements'],
            stage: 'semantics');
      }
    }

    final extensions = await _preflightExtensions(document, bindings, report);

    final toolsByName = <String, Tool>{};
    final declaredNames = <String>[];
    for (final item in (agentSpec['tools'] as List? ?? const <dynamic>[])) {
      final entry = _mapping(item);
      final name = entry['name'] as String;
      final binding = entry['binding'] as String;
      final tool = _tryTool(() => bindings.tool?.call(name, binding));
      if (tool == null || tool.name != name) {
        throw _refusal(
            'CONFIG_BINDING_UNRESOLVED', const <Object>['agent', 'tools']);
      }
      toolsByName[name] = tool;
      declaredNames.add(name);
    }
    final specs = <ToolSpec>[];
    for (final tool in toolsByName.values) {
      final raw = tool is SpecProvider ? (tool as SpecProvider).spec : null;
      specs.add(ToolSpec(
        name: tool.name,
        description: tool.description,
        parameters: raw?.parameters == null
            ? null
            : Map<String, dynamic>.from(
                contract04DeepCopy(raw!.parameters) as Map<String, dynamic>),
        risk: raw?.risk,
      ));
    }
    specs.sort((left, right) => left.name.compareTo(right.name));

    final governance = _mapping(agentSpec['governance']);
    final policySpec = _mapping(governance['policy']);
    final mode = policySpec['mode'] as String;
    Decision Function(Action action)? policy;
    if (mode == 'required') {
      Decision Function(Action action)? resolved;
      try {
        resolved = bindings.policy?.call(policySpec['binding'] as String);
      } on Object {
        resolved = null;
      }
      if (resolved == null) {
        throw _refusal('CONFIG_BINDING_UNRESOLVED',
            const <Object>['agent', 'governance', 'policy']);
      }
      policy = _failClosedPolicy(resolved);
    } else if (!hostAllowNoPolicy) {
      throw _refusal('CONFIG_POLICY_NOT_PERMITTED',
          const <Object>['agent', 'governance', 'policy', 'mode'],
          stage: 'semantics');
    }

    final modelSpec = _mapping(agentSpec['model']);
    final credentials = _mapping(modelSpec['credentials']);
    final hints = Contract04ModelHints(
      baseUrl: modelSpec['baseUrl'] as String?,
      credentialEnv: credentials['apiKeyEnv'] as String?,
      timeoutMs: modelSpec['timeoutMs'] as int?,
    );
    Model? model;
    try {
      model = bindings.model?.call(
          modelSpec['adapter'] as String, modelSpec['model'] as String, hints);
    } on Object {
      model = null;
    }
    if (model == null) {
      throw _refusal(
          'CONFIG_BINDING_UNRESOLVED', const <Object>['agent', 'model']);
    }

    final scopeSpec = _mapping(governance['toolScope']);
    final scopeMode = scopeSpec['mode'] as String;
    final scopeNames = scopeMode == 'named'
        ? List<String>.unmodifiable((scopeSpec['names'] as List).cast<String>())
        : scopeMode == 'all-registered'
            ? List<String>.unmodifiable(declaredNames)
            : const <String>[];
    final disableTools = scopeMode == 'none' || scopeNames.isEmpty;

    return _Plan(
      model: model,
      registry: _SnapshotRegistry(toolsByName, specs),
      policy: policy,
      scopeNames: scopeNames,
      disableTools: disableTools,
      maxSteps: maxSteps,
      mcpEntries: mcpEntries,
      installer: bindings.extensionInstaller,
      extensions: extensions,
    );
  }

  static Decision Function(Action action) _failClosedPolicy(
          Decision Function(Action action) inner) =>
      (Action action) {
        try {
          final decision = inner(action);
          return decision;
        } on PraxoError {
          rethrow;
        } on Object {
          throw const PraxoError('POLICY_ERROR', 'policy backend unavailable');
        }
      };

  static bool _cancelled(bool Function()? cancel) {
    if (cancel == null) return false;
    try {
      return cancel() == true;
    } on Object {
      return true;
    }
  }

  static bool _tryBool(bool Function() body) {
    try {
      return body();
    } on Object {
      return false;
    }
  }

  static Tool? _tryTool(Tool? Function() body) {
    try {
      return body();
    } on Object {
      return null;
    }
  }

  static List<int> _inputBytes(dynamic data) {
    if (data is String) return utf8.encode(data);
    if (data is List) {
      try {
        return List<int>.unmodifiable(data.cast<int>());
      } on Object {}
    }
    throw Contract04ConfigException(<Contract04Diagnostic>[
      _diag('parse', 'CONFIG_JSON_INVALID', const <Object>[],
          'configuration input must be string or UTF-8 bytes'),
    ]);
  }

  static Contract04ConfigException _refusal(String code, List<Object> path,
          {String stage = 'binding'}) =>
      Contract04ConfigException(<Contract04Diagnostic>[
        _diag(stage, code, path,
            'candidate preparation rejected the definition or host binding'),
      ]);

  static Contract04Diagnostic _diag(
          String stage, String code, List<Object> path, String message) =>
      Contract04Diagnostic(stage, code, List<Object>.of(path), message);

  static Map<String, dynamic> _mapping(dynamic value) => value
          is Map<String, dynamic>
      ? value
      : (value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{});
}
