import '../lib/praxo_core.dart';
import 'spec04_support.dart';

class _CallbackModel04 implements Model {
  final Response Function(Request) callback;
  _CallbackModel04(this.callback);
  @override
  Response generate(Request request) => callback(request);
}

Future<void> delegation04AgentTests() async {
  var tests = 0;
  Contract04Delegation manager(
    Registry registry, {
    int children = 2,
    int models = 4,
    int tools = 2,
    Iterable<Decision Function(Action)> policies = const [],
    Iterable<String> denied = const [],
    bool policyError = false,
    int workers = 1,
    int queueCapacity = 64,
  }) =>
      Contract04Delegation(
        maxDepth: 2,
        limits: {
          'childRuns': children,
          'modelCalls': models,
          'toolCalls': tools
        },
        tools: ['read', 'write'],
        delegable: ['read'],
        ceiling: ['read', 'write'],
        registry: registry,
        policies: policies,
        deniedTools: denied,
        policyError: policyError,
        workers: workers,
        queueCapacity: queueCapacity,
      );
  var effects = 0;
  final registry = Registry()
    ..register(FuncTool('read', 'read', (_) {
      effects++;
      return 'read';
    }))
    ..register(FuncTool('write', 'write', (_) {
      effects++;
      return 'write';
    }));
  final good = manager(registry);
  final task = good.launchAgent(
      parent: good.root,
      tools: ['read'],
      model: oneTool04('read'),
      session: const Session(id: 'child'),
      prompt: 'go');
  check04((await task.done).state == 'completed' && effects == 1,
      'real Agent child succeeds');
  equal04(good.consumed, {'childRuns': 1, 'modelCalls': 2, 'toolCalls': 1},
      'actual model/tool budget');
  final descendant = good.launchAgent(
      parent: task.parent,
      tools: ['read'],
      model: oneTool04('read'),
      session: const Session(id: 'descendant'),
      prompt: 'go');
  check04((await descendant.done).state == 'completed' && effects == 2,
      'real descendant shares budget');
  equal04(good.consumed, {'childRuns': 2, 'modelCalls': 4, 'toolCalls': 2},
      'root ledger shared');
  var deniedLaunch = false;
  final untouched = oneTool04('read');
  try {
    good.launchAgent(
        parent: good.root,
        tools: ['read'],
        model: untouched,
        session: const Session(id: 'overflow'),
        prompt: 'go');
  } on PraxoError catch (error) {
    deniedLaunch = error.code == 'AGENT_INVALID_OPTIONS';
  }
  check04(deniedLaunch && untouched.calls == 0 && effects == 2,
      'exhausted admission has no effects');
  tests++;

  final budgets = manager(registry, models: 2, tools: 1);
  final a = budgets.launchAgent(
      parent: budgets.root,
      tools: ['read'],
      model: oneTool04('read'),
      session: const Session(id: 'a'),
      prompt: 'go');
  check04((await a.done).state == 'completed', 'first sibling completes');
  final secondModel = oneTool04('read');
  final b = budgets.launchAgent(
      parent: budgets.root,
      tools: ['read'],
      model: secondModel,
      session: const Session(id: 'b'),
      prompt: 'go');
  final blocked = await b.done;
  check04(
      blocked.error is PraxoError &&
          (blocked.error as PraxoError).code == 'AGENT_MODEL_CALL_LIMIT' &&
          secondModel.calls == 0,
      'shared actual model limit');
  tests++;

  final toolBudget = manager(registry, models: 4, tools: 1);
  final firstTool = toolBudget.launchAgent(
      parent: toolBudget.root,
      tools: ['read'],
      model: oneTool04('read'),
      session: const Session(id: 't1'),
      prompt: 'go');
  await firstTool.done;
  final before = effects;
  final secondTool = toolBudget.launchAgent(
      parent: toolBudget.root,
      tools: ['read'],
      model: oneTool04('read'),
      session: const Session(id: 't2'),
      prompt: 'go');
  final toolBlocked = await secondTool.done;
  check04(
      toolBlocked.error is PraxoError &&
          (toolBlocked.error as PraxoError).code == 'AGENT_TOOL_CALL_LIMIT' &&
          effects == before,
      'tool limit before actual invocation');
  tests++;

  for (final errorBackend in [false, true]) {
    Decision inherited(Action action) {
      if (action.kind == 'tool.invoke') {
        if (errorBackend) throw StateError('backend failed');
        return const Decision(allowed: false, reason: 'parent denied');
      }
      return allow04(action);
    }

    final denied = manager(registry, policies: [inherited]);
    final current = effects;
    final child = denied.launchAgent(
        parent: denied.root,
        tools: ['read'],
        policy: allow04,
        model: oneTool04('read'),
        session: const Session(id: 'deny'),
        prompt: 'go');
    final result = await child.done;
    check04(
        result.error is PraxoError &&
            (result.error as PraxoError).code ==
                (errorBackend ? 'POLICY_ERROR' : 'AGENT_POLICY_DENIED') &&
            effects == current,
        'inherited policy cannot be replaced');
    tests++;
  }

  final narrowed = manager(registry);
  final narrow = narrowed.launchAgent(
      parent: narrowed.root,
      tools: ['read'],
      policy: denyTools04,
      model: oneTool04('read'),
      session: const Session(id: 'narrow'),
      prompt: 'go');
  check04((await narrow.done).state == 'failed', 'child policy narrows');
  final empty = narrowed.launchAgent(
      parent: narrowed.root,
      tools: [],
      model: StaticModel('empty'),
      session: const Session(id: 'empty'),
      prompt: 'go');
  check04((await empty.done).result?.output == 'empty',
      'empty tool scope is valid');
  final widened = narrowed.admit(parent: narrowed.root, tools: ['write']);
  check04(widened.outcome == 'scope-denied', 'widening rejected before budget');
  tests++;

  final frozen = manager(registry);
  var replacement = 0;
  registry.register(FuncTool('read', 'replaced', (_) {
    replacement++;
    return 'replaced';
  }));
  registry.register(FuncTool('new', 'new', (_) {
    replacement++;
    return 'new';
  }));
  final frozenTask = frozen.launchAgent(
      parent: frozen.root,
      tools: ['read'],
      model: oneTool04('read'),
      session: const Session(id: 'frozen'),
      prompt: 'go');
  check04((await frozenTask.done).state == 'completed' && replacement == 0,
      'tool identity frozen');
  check04(
      frozen.admit(parent: frozen.root, tools: ['new']).outcome ==
          'scope-denied',
      'registry cannot widen');
  tests++;

  final failed = manager(registry, models: 1);
  var entered = 0;
  final bad = failed.launchAgent(
      parent: failed.root,
      tools: [],
      model: _CallbackModel04((_) {
        entered++;
        throw StateError('model failed');
      }),
      session: const Session(id: 'bad'),
      prompt: 'go');
  check04((await bad.done).state == 'failed', 'child failure observed');
  final sibling = failed.launchAgent(
      parent: failed.root,
      tools: [],
      model: _CallbackModel04((_) {
        entered++;
        return Response(message: Message.assistant('no'));
      }),
      session: const Session(id: 'sibling'),
      prompt: 'go');
  check04(
      (await sibling.done).state == 'failed' &&
          entered == 1 &&
          failed.consumed['modelCalls'] == 1,
      'failed dispatch never refunds sibling budget');
  tests++;

  final edited = manager(registry, policies: [
    (action) => Decision(
        allowed: action.kind != 'tool.invoke' ||
            action.arguments?['text'] == 'hello',
        reason: 'denied')
  ]);
  final edit = edited.launchAgent(
      parent: edited.root,
      tools: ['read'],
      model: oneTool04('read'),
      session: const Session(id: 'edit'),
      prompt: 'go',
      interruptOn: ['read'],
      onInterruptDecision: (_) => const InterruptDecision(
          action: interruptEdit, arguments: {'text': 'changed'}));
  final editResult = await edit.done;
  check04(
      editResult.error is PraxoError &&
          (editResult.error as PraxoError).code == 'AGENT_POLICY_DENIED' &&
          edited.consumed['toolCalls'] == 0,
      'final child HITL edit reauthorized');
  tests++;

  final canceled = manager(registry);
  canceled.pause();
  final queuedModel = oneTool04('read');
  final queued = canceled.launchAgent(
      parent: canceled.root,
      tools: ['read'],
      model: queuedModel,
      session: const Session(id: 'queued'),
      prompt: 'go');
  canceled.cancel(queued.parent);
  canceled.resume();
  check04(
      (await queued.done).state == 'cancelled' &&
          queuedModel.calls == 0 &&
          canceled.consumed['childRuns'] == 1,
      'queued cancel has zero runner entries');
  tests++;

  final running = manager(registry);
  late Contract04Task runningTask;
  var stillRunningDuringCancel = false;
  runningTask = running.launchAgent(
      parent: running.root,
      tools: [],
      model: _CallbackModel04((_) {
        running.cancel(runningTask.parent);
        stillRunningDuringCancel = runningTask.state == 'running';
        return Response(message: Message.assistant('remote completed'));
      }),
      session: const Session(id: 'running'),
      prompt: 'go');
  final runningResult = await runningTask.done;
  check04(
      stillRunningDuringCancel &&
          runningResult.state == 'cancelled' &&
          runningResult.result == null &&
          runningResult.error == null &&
          running.consumed['modelCalls'] == 1,
      'running cancellation keeps dispatch debit and suppresses late result');
  check04(
      (await runningTask.done).state == 'cancelled', 'single terminal result');
  tests++;

  final queuedCapacity =
      manager(registry, children: 4, models: 4, tools: 0, queueCapacity: 1);
  Contract04Task? queuedSecond;
  Contract04Task? queuedThird;
  final firstCapacity = queuedCapacity.launchAgent(
      parent: queuedCapacity.root,
      tools: [],
      model: _CallbackModel04((_) {
        queuedSecond = queuedCapacity.launchAgent(
            parent: queuedCapacity.root,
            tools: [],
            model: _CallbackModel04((_) {
              throw StateError('canceled queued task entered runner');
            }),
            session: const Session(id: 'queued-second'),
            prompt: 'go');
        queuedCapacity.cancel(queuedSecond!.parent);
        queuedThird = queuedCapacity.launchAgent(
            parent: queuedCapacity.root,
            tools: [],
            model: _CallbackModel04(
                (_) => Response(message: Message.assistant('third'))),
            session: const Session(id: 'queued-third'),
            prompt: 'go');
        return Response(message: Message.assistant('first'));
      }),
      session: const Session(id: 'queued-first'),
      prompt: 'go');
  check04(
      (await firstCapacity.done).state == 'completed' &&
          (await queuedSecond!.done).state == 'cancelled' &&
          (await queuedThird!.done).state == 'completed' &&
          queuedCapacity.consumed['childRuns'] == 3 &&
          queuedCapacity.consumed['modelCalls'] == 2,
      'queued cancel releases queue capacity without refunding childRuns');
  tests++;

  final terminal = manager(registry);
  final terminalTask = terminal.launchAgent(
      parent: terminal.root,
      tools: [],
      model: StaticModel('kept'),
      session: const Session(id: 'terminal'),
      prompt: 'go');
  final terminalFirst = await terminalTask.done;
  terminal.cancel(terminalTask.parent);
  final terminalAgain = await terminalTask.done;
  check04(
      terminalFirst.state == 'completed' &&
          terminalAgain.state == 'completed' &&
          terminalAgain.result?.output == 'kept',
      'completed terminal snapshot is preserved after cancel');
  tests++;

  final concurrent = manager(registry, children: 4, models: 4, tools: 0);
  var enteredConcurrent = 0;
  var refused = 0;
  final tasks = await Future.wait(List.generate(24, (index) async {
    await Future<void>.value();
    try {
      return concurrent.launchAgent(
          parent: concurrent.root,
          tools: [],
          model: _CallbackModel04((_) {
            enteredConcurrent++;
            return Response(message: Message.assistant('ok'));
          }),
          session: Session(id: 'parallel-$index'),
          prompt: 'go');
    } on PraxoError catch (error) {
      check04(error.code == 'AGENT_INVALID_OPTIONS', 'concurrent refusal code');
      refused++;
      return null;
    }
  }));
  final accepted = tasks.whereType<Contract04Task>().toList();
  final outcomes = await Future.wait(accepted.map((task) => task.done));
  check04(
      accepted.length == 4 &&
          refused == 20 &&
          enteredConcurrent == 4 &&
          outcomes.every((result) => result.state == 'completed'),
      'atomic async admission exact capacity');
  equal04(
      concurrent.consumed,
      {'childRuns': 4, 'modelCalls': 4, 'toolCalls': 0},
      'no concurrent oversubscription');
  print(
      'SPEC04 real Agent tests=$tests concurrency=1 admitted=4 denied=20 passed');
}
