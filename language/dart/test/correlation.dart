import '../lib/candidate.dart';
import '../lib/praxo_core.dart';

void _check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

class _ClosureModel implements Model {
  final Response Function(Request request) body;

  _ClosureModel(this.body);

  @override
  Response generate(Request request) => body(request);
}

class _ToolModel implements Model {
  final List<ExecutionCorrelation?> seen = [];
  int _step = 0;

  @override
  Response generate(Request request) {
    seen.add(currentCorrelation());
    _step++;
    if (_step == 1) {
      return const Response(
        message: Message(
          role: roleAssistant,
          toolCalls: [ToolCall(id: 'c1', name: 'echo')],
        ),
      );
    }
    return Response(message: Message.assistant('done'));
  }
}

class _RecordingTool implements Tool {
  final List<ExecutionCorrelation?> seen = [];

  @override
  String get name => 'echo';

  @override
  String get description => 'echo';

  @override
  dynamic invoke(Map<String, dynamic> arguments) {
    seen.add(currentCorrelation());
    return arguments;
  }
}

bool _matches(ExecutionCorrelation? item, ExecutionCorrelation expected) {
  return item != null &&
      item.runId == expected.runId &&
      item.rootRunId == expected.rootRunId &&
      item.parentRunId == expected.parentRunId &&
      item.sessionId == expected.sessionId;
}

void correlationTests() {
  _check(currentCorrelation() == null, 'correlation absent outside run');
  final model = _ToolModel();
  final tool = _RecordingTool();
  final registry = Registry()..register(tool);
  final policySeen = <ExecutionCorrelation?>[];
  final agent = Agent(AgentOptions(
    model,
    tools: registry,
    allowedTools: const ['echo'],
    policy: (action) {
      policySeen.add(currentCorrelation());
      return const Decision(allowed: true);
    },
  ));
  final result = agent.run(const Session(id: 'parent-session'), 'go');
  _check(currentCorrelation() == null, 'correlation restored after legacy run');
  final correlation = model.seen.first;
  _check(correlation != null, 'legacy model correlation present');
  final legacyCorrelation = correlation!;
  _check(legacyCorrelation.runId == result.runId,
      'legacy model correlation run id');
  _check(
      legacyCorrelation.parentRunId == '' &&
          legacyCorrelation.rootRunId == result.runId &&
          legacyCorrelation.sessionId == 'parent-session',
      'legacy model correlation fields');
  _check(model.seen.every((item) => _matches(item, legacyCorrelation)),
      'legacy model sees correlation');
  _check(policySeen.isNotEmpty &&
      policySeen.every((item) => _matches(item, legacyCorrelation)),
      'legacy policy sees correlation');
  _check(
      tool.seen.length == 1 &&
          tool.seen.every((item) => _matches(item, legacyCorrelation)),
      'legacy tool sees correlation');

  final childSeen = <ExecutionCorrelation?>[];
  final parentSeen = <ExecutionCorrelation?>[];
  final parentAfterChild = <ExecutionCorrelation?>[];
  RunResult? childResult;
  final child = Agent(AgentOptions(
    _ClosureModel((request) {
      childSeen.add(currentCorrelation());
      return Response(message: Message.assistant('child'));
    }),
  ));
  final parent = Agent(AgentOptions(
    _ClosureModel((request) {
      parentSeen.add(currentCorrelation());
      childResult = child.run(const Session(id: 'child-session'), 'child');
      parentAfterChild.add(currentCorrelation());
      return Response(message: Message.assistant('parent'));
    }),
  ));
  final parentResult = parent.run(const Session(id: 'parent-session'), 'parent');
  _check(currentCorrelation() == null, 'nested correlation restored');
  final parentRoot = parentSeen.single;
  final childRoot = childSeen.single;
  _check(parentRoot != null, 'nested parent correlation present');
  _check(childRoot != null && childResult != null,
      'nested child correlation present');
  final parentCorrelation = parentRoot!;
  final childCorrelation = childRoot!;
  _check(parentCorrelation.runId == parentResult.runId,
      'nested parent correlation');
  _check(
      childCorrelation.runId == childResult!.runId &&
          childCorrelation.runId != parentCorrelation.runId &&
          childCorrelation.rootRunId == parentResult.runId &&
          childCorrelation.parentRunId == parentResult.runId &&
          childCorrelation.sessionId == 'child-session',
      'nested child correlation linkage');
  _check(
      parentAfterChild.length == 1 &&
          _matches(parentAfterChild.single, parentCorrelation),
      'nested parent correlation restored');

  final candidateTool = _RecordingTool();
  final candidateRegistry = Registry()..register(candidateTool);
  final candidateModel = _ToolModel();
  final candidatePolicySeen = <ExecutionCorrelation?>[];
  final candidateMiddlewareSeen = <ExecutionCorrelation?>[];
  final candidateOptions = CandidateOptions(
    candidateModel,
    tools: candidateRegistry,
    scope: const ['echo'],
    policy: (action) {
      candidatePolicySeen.add(currentCorrelation());
      return const Decision(allowed: true);
    },
    middleware: [
      CandidateMiddleware(
        beforeRun: (runId, prompt) {
          candidateMiddlewareSeen.add(currentCorrelation());
        },
        beforeTool: (call) {
          candidateMiddlewareSeen.add(currentCorrelation());
          return call;
        },
        afterRun: (result, error) {
          candidateMiddlewareSeen.add(currentCorrelation());
        },
      ),
    ],
  );
  final candidateResult =
      CandidateRunner(candidateOptions).run(const Session(id: 's1'), 'go');
  _check(currentCorrelation() == null, 'candidate correlation restored');
  final candidateRoot = candidateModel.seen.first;
  _check(candidateRoot != null, 'candidate model correlation present');
  final candidateCorrelation = candidateRoot!;
  _check(
      candidateCorrelation.runId == candidateResult.runId &&
          candidateCorrelation.rootRunId == candidateResult.runId &&
          candidateCorrelation.parentRunId == '' &&
          candidateCorrelation.sessionId == 's1',
      'candidate model correlation fields');
  _check(
      candidateModel.seen
          .every((item) => _matches(item, candidateCorrelation)),
      'candidate model sees correlation');
  _check(
      candidatePolicySeen.isNotEmpty &&
          candidatePolicySeen
              .every((item) => _matches(item, candidateCorrelation)),
      'candidate policy sees correlation');
  _check(
      candidateMiddlewareSeen.isNotEmpty &&
          candidateMiddlewareSeen
              .every((item) => _matches(item, candidateCorrelation)),
      'candidate middleware sees correlation');
  _check(
      candidateTool.seen.length == 1 &&
          candidateTool.seen
              .every((item) => _matches(item, candidateCorrelation)),
      'candidate tool sees correlation');

  var failed = false;
  try {
    Agent(AgentOptions(_ClosureModel((request) {
      throw StateError('boom');
    }))).run(const Session(id: 'failure'), 'go');
  } catch (_) {
    failed = true;
  }
  _check(failed && currentCorrelation() == null,
      'legacy correlation restored after error');
  failed = false;
  try {
    final failingOptions = CandidateOptions(
      _ClosureModel((request) => throw StateError('boom')),
      scope: const [],
      policy: (action) => const Decision(allowed: true),
    );
    CandidateRunner(failingOptions).run(const Session(id: 'failure'), 'go');
  } catch (_) {
    failed = true;
  }
  _check(failed && currentCorrelation() == null,
      'candidate correlation restored after error');

  final nestedChildSeen = <ExecutionCorrelation?>[];
  RunResult? nestedChildResult;
  final nestedChildOptions = CandidateOptions(
    _ClosureModel((request) {
      nestedChildSeen.add(currentCorrelation());
      return Response(message: Message.assistant('child'));
    }),
    scope: const [],
    policy: (action) => const Decision(allowed: true),
  );
  final nestedParentBefore = <ExecutionCorrelation?>[];
  final nestedParentAfter = <ExecutionCorrelation?>[];
  final nestedParentOptions = CandidateOptions(
    _ClosureModel((request) {
      nestedParentBefore.add(currentCorrelation());
      nestedChildResult = CandidateRunner(nestedChildOptions)
          .run(const Session(id: 'candidate-child-session'), 'child');
      nestedParentAfter.add(currentCorrelation());
      return Response(message: Message.assistant('parent'));
    }),
    scope: const [],
    policy: (action) => const Decision(allowed: true),
  );
  final nestedParentResult = CandidateRunner(nestedParentOptions)
      .run(const Session(id: 'candidate-parent-session'), 'parent');
  _check(currentCorrelation() == null, 'candidate nested correlation restored');
  final nestedParentCorrelation = nestedParentBefore.single;
  _check(nestedParentCorrelation != null,
      'candidate nested parent correlation present');
  _check(_matches(nestedParentAfter.single, nestedParentCorrelation!),
      'candidate nested parent correlation restored');
  final nestedChildCorrelation = nestedChildSeen.single;
  _check(nestedChildCorrelation != null,
      'candidate nested child correlation present');
  _check(
      nestedChildCorrelation!.runId == nestedChildResult!.runId &&
          nestedChildCorrelation.runId != nestedParentResult.runId &&
          nestedChildCorrelation.rootRunId == nestedParentResult.runId &&
          nestedChildCorrelation.parentRunId == nestedParentResult.runId &&
          nestedChildCorrelation.sessionId == 'candidate-child-session',
      'candidate nested child correlation linkage');

  final other = Agent(AgentOptions(_ClosureModel(
      (request) => Response(message: Message.assistant('done')))));
  final otherResult = other.run(const Session(id: 'other'), 'go');
  _check(otherResult.runId != result.runId && currentCorrelation() == null,
      'independent runs have distinct correlation ids');
}
