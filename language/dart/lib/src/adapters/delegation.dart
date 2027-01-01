/// The SubagentRequest API.
class SubagentRequest {
  /// The parentSessionId value.
  final String parentSessionId;
  /// The agentId value.
  final String agentId;
  /// The prompt value.
  final String prompt;
  /// The mode value.
  final String mode;

  /// Creates a SubagentRequest instance.
  const SubagentRequest({
    required this.parentSessionId,
    required this.agentId,
    required this.prompt,
    this.mode = 'isolated',
  });
}

/// The SubagentResult API.
class SubagentResult {
  /// The taskId value.
  final String taskId;
  /// The agentId value.
  final String agentId;
  /// The output value.
  final String output;

  /// Creates a SubagentResult instance.
  const SubagentResult({
    required this.taskId,
    required this.agentId,
    required this.output,
  });
}

/// The SubagentTask API.
class SubagentTask {
  /// The id value.
  final String id;
  /// The parentSessionId value.
  final String parentSessionId;
  /// The agentId value.
  final String agentId;
  /// The mode value.
  final String mode;
  /// The status value.
  final String status;
  /// The output value.
  final String output;
  /// The error value.
  final String error;
  /// The createdAt value.
  final String createdAt;
  /// The updatedAt value.
  final String updatedAt;

  /// Creates a SubagentTask instance.
  const SubagentTask({
    required this.id,
    required this.parentSessionId,
    required this.agentId,
    required this.mode,
    required this.status,
    required this.output,
    required this.error,
    required this.createdAt,
    required this.updatedAt,
  });
}

/// Signature for SubagentRunner.
typedef SubagentRunner = Future<SubagentResult> Function(
    SubagentRequest request);
