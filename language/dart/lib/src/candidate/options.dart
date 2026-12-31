import '../agent.dart';
import '../execution.dart';
import '../hitl.dart';
import '../lifecycle.dart';
import '../models.dart';
import '../runtime.dart';

typedef CandidateModelHandler = Response Function(
    String kind, Request request, void Function(String)? onDelta);
typedef CandidateModelMiddleware = Response Function(String kind, Request request,
    void Function(String)? onDelta, CandidateModelHandler next);

class CandidateMiddleware {
  final void Function(String runId, String prompt)? beforeRun;
  final void Function(Object? result, Object? error)? afterRun;
  final ToolCall Function(ToolCall call)? beforeTool;

  const CandidateMiddleware({this.beforeRun, this.afterRun, this.beforeTool});
}

class CandidateOptions extends AgentOptions {
  List<String>? scope;
  bool allowWithoutPolicy;
  bool allowAllRegisteredTools;
  List<CandidateMiddleware> middleware;
  List<CandidateModelMiddleware> modelMiddleware;
  bool Function()? cancellation;
  void Function(ToolCall call, dynamic value, Object? error)? onToolResult;
  int maxParallelTools;

  CandidateOptions(
    Model model, {
    List<String>? scope,
    this.allowWithoutPolicy = false,
    this.allowAllRegisteredTools = false,
    List<CandidateMiddleware> middleware = const [],
    List<CandidateModelMiddleware> modelMiddleware = const [],
    this.cancellation,
    this.onToolResult,
    this.maxParallelTools = 1,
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
    StreamHandler? onStream,
    Duration? deadline,
    OutcomeLedger? outcomeLedger,
    LifecycleObserver? lifecycleObserver,
  })  : scope = scope == null ? null : List<String>.unmodifiable(scope),
        middleware = List<CandidateMiddleware>.unmodifiable(middleware),
        modelMiddleware =
            List<CandidateModelMiddleware>.unmodifiable(modelMiddleware),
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
          onStream: onStream,
          deadline: deadline,
          outcomeLedger: outcomeLedger,
          lifecycleObserver: lifecycleObserver,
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
