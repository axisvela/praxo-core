import '../agent.dart';
import '../hitl.dart';
import '../models.dart';
import '../runtime.dart';

class CandidateOptions extends AgentOptions {
  List<String>? scope;
  bool allowWithoutPolicy;
  bool allowAllRegisteredTools;

  CandidateOptions(
    Model model, {
    List<String>? scope,
    this.allowWithoutPolicy = false,
    this.allowAllRegisteredTools = false,
    Registry? tools,
    EventSink? events,
    Decision Function(Action action)? policy,
    String systemPrompt = '',
    ContextBudget? context,
    int maxSteps = 8,
    int maxTokens = 0,
    String? toolChoice,
    List<String> interruptOn = const [],
    InterruptHandler? onInterruptDecision,
    InterruptApproval? onInterrupt,
    bool requirePolicy = false,
    bool requireToolScope = false,
    void Function(String)? onDelta,
  })  : scope = scope == null ? null : List<String>.unmodifiable(scope),
        super(
          model,
          tools: tools,
          events: events,
          policy: policy,
          systemPrompt: systemPrompt,
          context: context,
          maxSteps: maxSteps,
          maxTokens: maxTokens,
          toolChoice: toolChoice,
          allowedTools: scope ?? const [],
          interruptOn: interruptOn,
          onInterruptDecision: onInterruptDecision,
          onInterrupt: onInterrupt,
          requirePolicy: requirePolicy,
          requireToolScope: requireToolScope,
          onDelta: onDelta,
        );

  CandidateOptions allRegisteredTools() {
    final registry = tools;
    final names = registry == null
        ? const <String>[]
        : registry.specs().map((spec) => spec.name).toList();
    scope = List<String>.unmodifiable(names);
    allowedTools = scope!;
    return this;
  }
}
