import 'dart:io';

import 'package:praxo_core/candidate.dart';
import 'package:praxo_core/praxo_core.dart';

class _ConsumerModel implements Model {
  _ConsumerModel(this.target);

  final String target;

  @override
  Response generate(Request request) {
    final last = request.messages.last;
    if (last.role == roleTool) {
      return Response(message: Message.assistant('recorded'));
    }
    return Response(
      message: Message.assistant('', [
        ToolCall(id: 'record-1', name: 'record', arguments: {'target': target}),
      ]),
    );
  }
}

Decision _policy(Action action) {
  if (action.kind == 'model.generate') {
    return const Decision(allowed: true);
  }
  if (action.kind == 'tool.invoke') {
    return Decision(
      allowed:
          action.toolName == 'record' && action.arguments?['target'] == 'public',
      reason: 'only the public target is permitted',
    );
  }
  return const Decision(allowed: false, reason: 'unsupported action');
}

(String, int, String?) _scenario(String target) {
  var effects = 0;
  final registry = Registry()
    ..register(FuncTool('record', 'Record a target.', (arguments) {
      effects += 1;
      return 'recorded';
    }));
  final options = CandidateOptions(
    _ConsumerModel(target),
    scope: const ['record'],
    tools: registry,
  );
  options.policy = _policy;
  try {
    final result = CandidateRunner(options)
        .run(Session(id: 'candidate-consumer-$target'), 'Record the target.');
    return (result.output, effects, null);
  } on CandidateError catch (error) {
    return ('', effects, error.code);
  }
}

void main() {
  final (allowedOutput, allowedEffects, allowedError) = _scenario('public');
  if (allowedError != null || allowedOutput != 'recorded' || allowedEffects != 1) {
    stderr.writeln(
        'allow verification failed: output=$allowedOutput effects=$allowedEffects error=$allowedError');
    exit(1);
  }
  print('allow: recorded; effects=1');

  final (_, deniedEffects, deniedCode) = _scenario('private');
  if (deniedCode != 'AGENT_POLICY_DENIED' || deniedEffects != 0) {
    stderr.writeln(
        'deny verification failed: effects=$deniedEffects error=$deniedCode');
    exit(1);
  }
  print('deny: policy rejected; effects=0');
}
