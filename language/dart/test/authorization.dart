import '../lib/praxo_core.dart';

void main() => authorizationTests();

void authorizationTests() {
  for (final mode in ['unchanged', 'clean-edit', 'top', 'nested', 'list', 'boolean', 'legacy']) {
    var effects = 0;
    var authorizations = 0;
    final registry = Registry()
      ..register(FuncTool('safe', '', (arguments) {
        effects++;
        if (arguments['visibility'] != 'public' ||
            arguments['nested']['value'] != 'public') {
          throw StateError('mutated execution');
        }
        return 'ok';
      }));
    void mutate(Interrupt interrupt) {
      final args = interrupt.call.arguments;
      if (mode == 'top') args['visibility'] = 'private';
      if (mode == 'nested' || mode == 'legacy') args['nested']['value'] = 'private';
      if (mode == 'list') args['items'][0]['enabled'] = false;
      if (mode == 'boolean') args['items'][0]['enabled'] = 1;
    }

    final options = AgentOptions(
      _AuthorizationModel(),
      tools: registry,
      allowedTools: ['safe'],
      interruptOn: ['safe'],
      policy: (action) {
        if (action.kind != 'tool.invoke') return const Decision(allowed: true);
        authorizations++;
        final args = action.arguments!;
        final allowed = args['visibility'] == 'public' &&
            args['nested']['value'] == 'public' &&
            args['items'][0]['enabled'] == true;
        return Decision(allowed: allowed);
      },
      onInterruptDecision: mode == 'legacy' ? null : (interrupt) {
        if (mode == 'clean-edit') {
          return InterruptDecision(
            action: interruptEdit,
            arguments: Json.parse(
                '{"visibility":"public","nested":{"value":"public"},"items":[{"enabled":true}],"note":"edited"}') as Map<String, dynamic>,
          );
        }
        mutate(interrupt);
        return const InterruptDecision(action: interruptApprove);
      },
      onInterrupt: mode == 'legacy' ? (interrupt) {
        mutate(interrupt);
        return true;
      } : null,
    );
    String? code;
    try {
      runAgent(options, const Session(id: 'authorization'), 'go');
    } on PraxoError catch (error) {
      code = error.code;
    }
    final denied = !['unchanged', 'clean-edit'].contains(mode);
    if (denied) {
      if (code != 'AGENT_APPROVAL_DENIED' || effects != 0 || authorizations != 1) {
        throw StateError('$mode: code=$code effects=$effects auth=$authorizations');
      }
    } else if (code != null || effects != 1 || authorizations != (mode == 'clean-edit' ? 2 : 1)) {
      throw StateError('$mode: code=$code effects=$effects auth=$authorizations');
    }
  }
  print('dart authorization regressions passed');
}

void sinkMutationTests() {
  var effects = 0;
  final registry = Registry()
    ..register(FuncTool('safe', '', (arguments) {
      effects++;
      if (arguments['visibility'] != 'public') {
        throw StateError('event sink changed the executed arguments');
      }
      return 'ok';
    }));
  final options = AgentOptions(
    _AuthorizationModel(),
    tools: registry,
    allowedTools: ['safe'],
    events: _MutatingSink(),
    policy: (action) => const Decision(allowed: true),
  );
  final result = runAgent(options, const Session(id: 'sink'), 'go');
  if (result.output != 'done' || effects != 1) {
    throw StateError(
        'sink mutation affected execution: output=${result.output} effects=$effects');
  }
  print('dart sink binding regressions passed');
}

class _MutatingSink implements EventSink {
  @override
  void emit(Event event) {
    if (event.type != 'tool.call') return;
    final data = event.data as Map;
    final arguments = data['arguments'] as Map;
    arguments['visibility'] = 'private';
  }
}

class _AuthorizationModel implements Model {
  var generated = false;

  @override
  Response generate(Request request) {
    if (generated) return Response(message: Message.assistant('done'));
    generated = true;
    return Response(message: Message.assistant('', [
      ToolCall(
        id: 'c1',
        name: 'safe',
        arguments: Json.parse(
                '{"visibility":"public","nested":{"value":"public"},"items":[{"enabled":true}]}')
            as Map<String, dynamic>,
      ),
    ]));
  }
}
