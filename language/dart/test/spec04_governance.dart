import '../lib/praxo_core.dart';
import 'spec04_support.dart';

class _Sink04 implements EventSink {
  final List<String> events = [];
  @override
  void emit(Event event) => events.add(event.type);
}

void governance04Tests() {
  final fixture = fixture04('contract-0.4.0/governance.json');
  var common = 0;
  var skipped = 0;
  for (final raw in fixture['vectors'] as List) {
    final vector = raw as Map<String, dynamic>;
    if (vector['scope'] == 'seam') {
      skipped++;
      continue;
    }
    final names = (vector['tools'] as List).cast<String>();
    final invoked = <Map<String, dynamic>>[];
    final invokedNames = <String>[];
    final registry = Registry();
    for (final name in names) {
      registry.register(FuncTool(name, name, (args) {
        invoked.add(copy04(args) as Map<String, dynamic>);
        invokedNames.add(name);
        return 'recorded';
      }));
    }
    final sink = _Sink04();
    final model = ScriptModel04(vector['script'] as List);
    String? lastAuthorized;
    Decision policy(Action action) {
      if (action.kind != 'tool.invoke') return allow04(action);
      lastAuthorized = action.toolName;
      if (action.toolName == vector['policyErrorOnTool'])
        throw StateError('backend failed');
      final definition = vector['policy'] as Map? ?? {};
      if ((definition['denyTools'] as List? ?? []).contains(action.toolName)) {
        return const Decision(allowed: false, reason: 'denied');
      }
      dynamic value = action.arguments;
      final path = definition['allowNestedPath'] ?? definition['allowArgument'];
      if (path != null) {
        for (final key in (path as String).split('.')) {
          value = value is Map ? value[key] : null;
        }
        return Decision(
            allowed: (definition['allowValues'] as List).contains(value),
            reason: 'denied');
      }
      return allow04(action);
    }

    final options = AgentOptions(model,
        tools: registry,
        policy: policy,
        allowedTools: names,
        events: sink,
        maxSteps: vector['maxSteps'] as int);
    options.prepareTool = (call) {
      final args = copy04(call.arguments) as Map<String, dynamic>;
      void patch(Map<String, dynamic> target, Map edits) {
        for (final entry in edits.entries) {
          final key = entry.key as String;
          if (entry.value is Map && target[key] is Map<String, dynamic>) {
            patch(target[key] as Map<String, dynamic>, entry.value as Map);
          } else {
            target[key] = copy04(entry.value);
          }
        }
      }

      final edits = vector['beforeToolDeepPatch'] ?? vector['beforeToolPatch'];
      if (edits != null) patch(args, edits as Map);
      return ToolCall(
          id: call.id,
          name: vector['beforeToolRename'] as String? ?? call.name,
          arguments: args);
    };
    if (vector['interruptTool'] != null) {
      options.interruptOn = [vector['interruptTool'] as String];
      options.onInterruptDecision = (interrupt) {
        final patch = vector['approvalCallbackPatch'] as Map?;
        if (patch != null)
          interrupt.call.arguments.addAll(Map<String, dynamic>.from(patch));
        return switch (vector['interrupt']) {
          'edit' => InterruptDecision(
              action: interruptEdit,
              arguments: Map<String, dynamic>.from(
                  vector['interruptArguments'] as Map)),
          'reject' => const InterruptDecision(
              action: interruptReject, reason: 'fixture rejected'),
          _ => const InterruptDecision(action: interruptApprove),
        };
      };
    }
    Object? failure;
    RunResult? result;
    try {
      result = Agent(options).run(const Session(id: 'gov04'), 'go');
    } catch (error) {
      failure = error;
    }
    final expectation = vector['expect'] as Map;
    final outcomes = expectation['acceptedOutcomes'] as List? ?? [expectation];
    bool matches(Map expected) {
      if ((expected['error'] == true) != (failure != null)) return false;
      if (expected['errorCode'] != null &&
          (failure is! PraxoError ||
              (failure as PraxoError).code != expected['errorCode']))
        return false;
      if (expected['errorContains'] != null &&
          !failure.toString().contains(expected['errorContains'] as String))
        return false;
      if (expected['output'] != null && result?.output != expected['output'])
        return false;
      if (expected['toolInvocations'] != invoked.length) return false;
      if (expected['events'] != null &&
          !Json.equals(sink.events, expected['events'])) return false;
      if (expected['invokedArguments'] != null &&
          !Json.equals(invoked, expected['invokedArguments'])) return false;
      if (expected['invokedToolNames'] != null &&
          !Json.equals(invokedNames, expected['invokedToolNames']))
        return false;
      if (expected['lastAuthorizedToolName'] != null &&
          lastAuthorized != expected['lastAuthorizedToolName']) return false;
      return true;
    }

    check04(outcomes.any((expected) => matches(expected as Map)),
        '${vector['id']}: failure=$failure effects=$invoked result=${result?.output}');
    if (failure == null && invoked.isNotEmpty) {
      final history = model.history.last;
      final calls = history
          .where((m) => m.toolCalls.isNotEmpty)
          .expand((m) => m.toolCalls)
          .toList();
      final results = history.where((m) => m.role == roleTool).toList();
      equal04(calls.map((call) => call.arguments).toList(), invoked,
          'final arguments/history');
      equal04(calls.map((call) => call.name).toList(), invokedNames,
          'final names/history');
      equal04(calls.map((call) => call.id).toList(),
          results.map((m) => m.toolId).toList(), 'final ids/history');
    }
    common++;
  }
  check04(common == 11 && skipped == 1, 'complete active governance inventory');
  print(
      'SPEC04 governance common=$common passed; skipped=$skipped Go-only on-tool-call seam');
}
