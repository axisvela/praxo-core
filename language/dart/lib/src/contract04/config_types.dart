import 'dart:async';

import '../agent.dart';
import '../errors.dart';
import '../models.dart';
import 'config_schema.dart';

/// Exception type for host MCP resolvers to signal a genuinely absent binding.
class Contract04McpAbsentException implements Exception {
  /// Optional human-readable detail.
  final String message;

  /// Creates a Contract04McpAbsentException instance.
  const Contract04McpAbsentException([this.message = 'MCP binding is absent']);

  @override
  String toString() => message;
}

/// Exception carrying a partially created resource that still needs cleanup.
class Contract04PartialResourceException implements Exception {
  /// The partially opened or installed resource to close or clean up.
  final Object? resource;

  /// Creates a Contract04PartialResourceException instance.
  const Contract04PartialResourceException(this.resource);

  @override
  String toString() =>
      'candidate resource preparation failed with partial resource';
}

/// Host-bound MCP server binding identity and offered capabilities.
class Contract04McpServerBinding {
  /// Server identifier (e.g. `catalog.v1`).
  final String id;

  /// Binding identifier (e.g. `mcp.catalog.v1`).
  final String binding;

  /// Capabilities offered by the bound server instance.
  final Set<String> capabilities;

  /// Optional host-owned value associated with the binding.
  final Object? value;

  /// Creates a Contract04McpServerBinding instance.
  Contract04McpServerBinding(
    this.id,
    this.binding, {
    Iterable<String> capabilities = const <String>[],
    this.value,
  }) : capabilities = Set<String>.unmodifiable(capabilities);
}

/// Plan for resolving and optionally opening an owned MCP transport/client.
class Contract04McpPlan {
  /// Expected binding identity.
  final Contract04McpServerBinding binding;

  /// Optional opener for a candidate-owned resource; null means borrowed or no owned lease.
  final FutureOr<Object?> Function()? open;

  /// Optional custom closer for an opened resource; defaults to `resource.close()`.
  final FutureOr<void> Function(Object resource)? close;

  /// Creates a Contract04McpPlan instance.
  const Contract04McpPlan({required this.binding, this.open, this.close});
}

/// Verified extension plan from a trusted host installer.
class Contract04ExtensionPlan {
  /// Extension identifier.
  final String id;

  /// Extension version label.
  final String version;

  /// Extension artifact digest or provenance token.
  final String digest;

  /// Creates a Contract04ExtensionPlan instance.
  const Contract04ExtensionPlan(this.id,
      [this.version = '1.0.0', this.digest = '']);
}

/// Full extension lifecycle hooks required for extension installation.
class Contract04ExtensionInstaller {
  /// Plans an extension for an id and configuration; null signals unsupported.
  final FutureOr<Contract04ExtensionPlan?> Function(
      String id, Map<String, dynamic> config)? plan;

  /// Verifies digest and provenance of a plan.
  final FutureOr<bool> Function(Contract04ExtensionPlan plan)? verify;

  /// Installs an extension and returns an owned installation resource.
  final FutureOr<Object?> Function(Contract04ExtensionPlan plan)? install;

  /// Activates an installed extension.
  final FutureOr<void> Function(Object installed)? activate;

  /// Cleans up an owned installed extension.
  final FutureOr<void> Function(Object installed)? cleanup;

  /// Creates a Contract04ExtensionInstaller instance.
  const Contract04ExtensionInstaller({
    this.plan,
    this.verify,
    this.install,
    this.activate,
    this.cleanup,
  });

  /// Whether all five lifecycle hooks are present.
  bool get isComplete =>
      plan != null &&
      verify != null &&
      install != null &&
      activate != null &&
      cleanup != null;
}

/// Trusted model binding hints derived from the model declaration.
class Contract04ModelHints {
  /// Optional HTTP(S) base URL hint.
  final String? baseUrl;

  /// Optional environment variable name holding credentials.
  final String? credentialEnv;

  /// Optional timeout in milliseconds.
  final int? timeoutMs;

  /// Creates a Contract04ModelHints instance.
  const Contract04ModelHints(
      {this.baseUrl, this.credentialEnv, this.timeoutMs});
}

/// Host binding resolvers for `0.4.0` portable configuration assembly.
class Contract04Bindings {
  /// Resolves a trusted model adapter by name and hints.
  final Model? Function(
      String adapter, String model, Contract04ModelHints hints)? model;

  /// Resolves a tool instance for a declared tool name and binding id.
  final Tool? Function(String name, String binding)? tool;

  /// Resolves a policy callback for a policy binding id.
  final Decision Function(Action action)? Function(String binding)? policy;

  /// Optional capability predicate; takes precedence over [capabilities].
  final bool Function(String id)? supportsCapability;

  /// Supported capability ids when [supportsCapability] is null.
  final Set<String> capabilities;

  /// Optional MCP plan resolver; `null` plan means present-but-invalid, and
  /// [Contract04McpAbsentException] signals a genuinely absent binding.
  final Contract04McpPlan? Function(String id, String binding)? mcpPlanner;

  /// MCP table keyed by binding id (or server id). Missing key means absent;
  /// a present key with `null` value means present-but-invalid.
  final Map<String, Object?> mcpServers;

  /// Optional predicate for extension id support before lifecycle checks.
  final bool Function(String id)? supportsExtension;

  /// Extension lifecycle installer. When null, supported extension declarations
  /// reject with `CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED` unless unsupported.
  final Contract04ExtensionInstaller? extensionInstaller;

  /// Creates a Contract04Bindings instance.
  Contract04Bindings({
    this.model,
    this.tool,
    this.policy,
    this.supportsCapability,
    Iterable<String> capabilities = const <String>[],
    this.mcpPlanner,
    Map<String, Object?>? mcpServers,
    this.supportsExtension,
    this.extensionInstaller,
  })  : capabilities = Set<String>.unmodifiable(capabilities),
        mcpServers =
            Map<String, Object?>.from(mcpServers ?? const <String, Object?>{});
}

/// Exception carrying structured `0.4.0` configuration diagnostics.
class Contract04ConfigException implements Exception {
  /// Ordered diagnostics; primary failure diagnostics come first.
  final List<Contract04Diagnostic> diagnostics;

  /// Assembly report (with revision and ownership state), if preparation reached it.
  final Contract04AssemblyReport? report;

  /// Cleanup diagnostics collected while rolling back owned resources.
  final List<Contract04Diagnostic> cleanupDiagnostics;

  /// Creates a Contract04ConfigException instance.
  Contract04ConfigException(
    List<Contract04Diagnostic> diagnostics, {
    this.report,
    List<Contract04Diagnostic>? cleanupDiagnostics,
  })  : diagnostics = List<Contract04Diagnostic>.unmodifiable(
          diagnostics.map((item) => item.copy()),
        ),
        cleanupDiagnostics = List<Contract04Diagnostic>.unmodifiable(
          (cleanupDiagnostics ?? const <Contract04Diagnostic>[])
              .map((item) => item.copy()),
        );

  /// First primary diagnostic code, or empty string.
  String get primaryCode => diagnostics.isEmpty ? '' : diagnostics.first.code;

  @override
  String toString() =>
      'Contract04ConfigException: ${diagnostics.map((item) => item.toString()).join('; ')}';
}

/// Non-throwing parse and validation result for a portable configuration.
class Contract04ParseResult {
  /// Parsed JSON object when strict JSON parsing succeeded.
  final Map<String, dynamic>? document;

  /// Parse, schema, and semantic diagnostics (empty when valid).
  final List<Contract04Diagnostic> diagnostics;

  /// Creates a Contract04ParseResult instance.
  Contract04ParseResult({
    this.document,
    required List<Contract04Diagnostic> diagnostics,
  }) : diagnostics = List<Contract04Diagnostic>.unmodifiable(diagnostics);

  /// Whether no diagnostics were produced.
  bool get isValid => diagnostics.isEmpty;
}

/// Result of opening a candidate-owned transport or MCP client.
class Contract04AssemblyReport {
  /// Internal owned-resource lifecycle bound to this report.
  final Future<List<Contract04Diagnostic>> Function() _releaseOwned;

  /// Installed extension ids in activation order.
  final List<String> extensions = <String>[];

  /// Skipped optional extension ids.
  final List<String> skippedExtensions = <String>[];

  /// Resolved MCP server ids in declaration order.
  final List<String> mcpServers = <String>[];

  /// Skipped genuinely absent optional MCP server ids.
  final List<String> skippedMcpServers = <String>[];

  /// Effective configuration revision (SHA-256 hex of input bytes).
  String revision;

  /// Creates a Contract04AssemblyReport instance.
  Contract04AssemblyReport({
    required Future<List<Contract04Diagnostic>> Function() releaseOwned,
    this.revision = '',
  }) : _releaseOwned = releaseOwned;

  /// Releases owned resources in reverse order; idempotent and bounded.
  Future<List<Contract04Diagnostic>> release() => _releaseOwned();

  /// Alias for [release].
  Future<List<Contract04Diagnostic>> close() => release();
}

/// A running assembly handle pinning its Agent, frozen scope, and revision.
class Contract04AssemblyHandle {
  /// Public runnable Agent bound to frozen tools, scope, policy, and model.
  final Agent agent;

  /// Assembly report including `skippedMcpServers`.
  final Contract04AssemblyReport report;

  /// Effective configuration revision pinned for the lifetime of this handle.
  final String revision;

  /// Canonical definition SHA-256 digest.
  final String definitionDigest;

  /// Candidate-owned MCP clients or transports opened during assembly, by server id.
  final Map<String, Object> mcpResources;

  bool _closed = false;
  Future<List<Contract04Diagnostic>>? _closeFuture;
  int _activeRuns = 0;
  final Completer<void> _drained = Completer<void>();

  /// Creates a Contract04AssemblyHandle instance.
  Contract04AssemblyHandle({
    required this.agent,
    required this.report,
    required this.revision,
    required this.definitionDigest,
    Map<String, Object>? mcpResources,
  }) : mcpResources = Map<String, Object>.unmodifiable(
          mcpResources ?? const <String, Object>{},
        );

  /// Whether [close]/[dispose] has been requested.
  bool get isClosed => _closed;

  /// Runs the assembled public Agent on [session] and [prompt].
  RunResult run(Session session, String prompt) {
    if (_closed) {
      throw const PraxoError(
          'AGENT_INVALID_OPTIONS', 'contract04 assembly handle is closed');
    }
    _activeRuns++;
    try {
      return agent.run(session, prompt);
    } finally {
      _activeRuns--;
      if (_closed && _activeRuns == 0 && !_drained.isCompleted)
        _drained.complete();
    }
  }

  /// Closes owned resources in reverse order and releases the handle (idempotent).
  Future<List<Contract04Diagnostic>> close() {
    _closed = true;
    if (_activeRuns == 0 && !_drained.isCompleted) _drained.complete();
    return _closeFuture ??= _drained.future.then((_) => report.release());
  }

  /// Alias for [close] for resource-management patterns.
  Future<List<Contract04Diagnostic>> dispose() => close();

  /// Alias for [close] matching report release semantics.
  Future<List<Contract04Diagnostic>> release() => close();
}
