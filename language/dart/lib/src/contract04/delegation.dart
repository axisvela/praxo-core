import 'dart:async';
import 'dart:collection';

import '../agent.dart';
import '../errors.dart';
import '../hitl.dart';
import '../json.dart';
import '../models.dart';

part 'delegation_agent.dart';

class Contract04Parent {
  final Contract04Parent? _parent;
  final int depth;
  final Set<String> tools;
  final Set<String> _delegable;
  final Set<String> _denied;
  final List<Decision Function(Action)> _policies;
  final bool _policyError;
  bool _cancelled = false;

  Contract04Parent._(
      this._parent,
      this.depth,
      Iterable<String> tools,
      Iterable<String> delegable,
      Iterable<String> denied,
      this._policies,
      this._policyError)
      : tools = Set.unmodifiable(tools),
        _delegable = Set.unmodifiable(delegable),
        _denied = Set.unmodifiable(denied);

  bool get cancelled => _cancelled;
}

class Contract04Admission {
  final String outcome;
  final Contract04Parent? parent;
  const Contract04Admission(this.outcome, [this.parent]);
}

class Contract04Reservation {
  final Contract04Parent _node;
  final String _unit;
  final String? _tool;
  final Action? _action;
  Contract04Reservation._(this._node, this._unit, this._tool, this._action);
}

class Contract04ReservationResult {
  final String outcome;
  final Contract04Reservation? reservation;
  const Contract04ReservationResult(this.outcome, [this.reservation]);
}

class Contract04TaskResult {
  final RunResult? result;
  final Object? error;
  final String state;
  const Contract04TaskResult(this.state, {this.result, this.error});
}

class Contract04Task {
  final Contract04Parent parent;
  final Completer<Contract04TaskResult> _done = Completer();
  final RunResult Function() _run;
  String _state = 'queued';
  Contract04Task._(this.parent, this._run);
  String get state => _state;
  Future<Contract04TaskResult> get done => _done.future;
}

class Contract04Delegation {
  final int maxDepth;
  final Map<String, int> limits;
  final int workers;
  final int queueCapacity;
  final Registry _registry = Registry();
  final Set<Contract04Parent> _nodes = {};
  final Set<String> _identities = {};
  final Set<String> _usedReservations = {};
  final Map<String, Contract04Reservation> _reservations = {};
  final Map<String, int> _consumed = {
    'childRuns': 0,
    'modelCalls': 0,
    'toolCalls': 0,
  };
  final Queue<Contract04Task> _queue = Queue();
  final Set<Contract04Task> _tasks = {};
  late final Contract04Parent root;
  int _sequence = 0;
  int _active = 0;
  int _effects = 0;
  bool _paused = false;

  Contract04Delegation({
    required dynamic maxDepth,
    required Map<String, dynamic> limits,
    required Iterable<String> tools,
    required Iterable<String> delegable,
    required Iterable<String> ceiling,
    Registry? registry,
    Iterable<Decision Function(Action)> policies = const [],
    Iterable<String> deniedTools = const [],
    bool policyError = false,
    this.workers = 1,
    this.queueCapacity = 64,
  })  : maxDepth = _integer(maxDepth),
        limits = _limits(limits) {
    if (workers < 1 ||
        workers > 1024 ||
        queueCapacity < 1 ||
        queueCapacity > 2147483647) {
      throw const PraxoError('AGENT_INVALID_OPTIONS', 'invalid worker bound');
    }
    final frozen = tools.toSet().intersection(ceiling.toSet());
    if (registry != null) {
      for (final name in frozen) {
        _registry.register(registry.get(name));
      }
    }
    root = Contract04Parent._(null, 0, frozen, delegable, deniedTools,
        List.unmodifiable(policies), policyError);
    _nodes.add(root);
    _identities.add('root');
  }

  static int _integer(dynamic value) {
    if (value is! int || value < 0 || value > 2147483647) {
      throw const PraxoError(
          'AGENT_INVALID_OPTIONS', 'explicit portable integer required');
    }
    return value;
  }

  static Map<String, int> _limits(Map<String, dynamic> values) {
    const units = {'childRuns', 'modelCalls', 'toolCalls'};
    if (values.length != 3 || !values.keys.toSet().containsAll(units)) {
      throw const PraxoError(
          'AGENT_INVALID_OPTIONS', 'three explicit budgets required');
    }
    return Map.unmodifiable(
        values.map((key, value) => MapEntry(key, _integer(value))));
  }

  Map<String, int> get consumed => Map.unmodifiable(_consumed);
  int get effects => _effects;

  bool _available(String unit) =>
      _consumed[unit]! +
          _reservations.values.where((item) => item._unit == unit).length <
      limits[unit]!;

  Contract04Admission admit({
    required Object? parent,
    required Iterable<String> tools,
    String? identity,
    Iterable<String> deniedTools = const [],
    Decision Function(Action)? policy,
    Map<String, dynamic> request = const {},
  }) {
    const forbidden = {
      'depth',
      'maxDepth',
      'limits',
      'ledger',
      'allowNoPolicy',
      'policy'
    };
    if (request.keys.any(forbidden.contains)) {
      return const Contract04Admission('reset-denied');
    }
    if (parent is! Contract04Parent || !_nodes.contains(parent)) {
      return const Contract04Admission('parent-denied');
    }
    if (parent.cancelled) return const Contract04Admission('cancelled');
    final id = identity ?? 'child-${++_sequence}';
    if (_identities.contains(id))
      return const Contract04Admission('identity-denied');
    if (parent.depth + 1 > maxDepth)
      return const Contract04Admission('depth-denied');
    final names = tools.toSet();
    if (!parent.tools.intersection(parent._delegable).containsAll(names)) {
      return const Contract04Admission('scope-denied');
    }
    if (!_available('childRuns'))
      return const Contract04Admission('budget-denied');
    _consumed['childRuns'] = _consumed['childRuns']! + 1;
    final node = Contract04Parent._(
      parent,
      parent.depth + 1,
      names,
      names.intersection(parent._delegable),
      {...parent._denied, ...deniedTools},
      List.unmodifiable([...parent._policies, if (policy != null) policy]),
      parent._policyError,
    );
    _nodes.add(node);
    _identities.add(id);
    return Contract04Admission('admitted', node);
  }

  String _authorize(Object? parent, String unit, String? tool,
      [Action? action]) {
    if (parent is! Contract04Parent || !_nodes.contains(parent))
      return 'parent-denied';
    if (parent.cancelled) return 'cancelled';
    if (unit != 'modelCalls' && unit != 'toolCalls') return 'unit-denied';
    if (unit == 'toolCalls' && !parent.tools.contains(tool))
      return 'scope-denied';
    if (parent._policyError) return 'policy-error';
    if (unit == 'toolCalls' && parent._denied.contains(tool))
      return 'policy-denied';
    for (final policy in parent._policies) {
      try {
        final original = action;
        final decision = policy(Action(
          kind: original?.kind ??
              (unit == 'modelCalls' ? 'model.generate' : 'tool.invoke'),
          toolName: tool ?? '',
          sessionId: original?.sessionId ?? '',
          arguments: original == null
              ? const {}
              : _copyArguments(original.arguments ?? {}),
        ));
        if (!decision.allowed) return 'policy-denied';
      } on Object {
        return 'policy-error';
      }
    }
    return 'allowed';
  }

  Contract04ReservationResult reserve({
    required Object? parent,
    required String unit,
    required String identity,
    String? tool,
    Action? action,
  }) {
    final authorized = _authorize(parent, unit, tool, action);
    if (authorized != 'allowed') return Contract04ReservationResult(authorized);
    if (_usedReservations.contains(identity)) {
      return const Contract04ReservationResult('reservation-denied');
    }
    if (!_available(unit))
      return const Contract04ReservationResult('budget-denied');
    final snapshot = action == null
        ? null
        : Action(
            kind: action.kind,
            toolName: action.toolName,
            sessionId: action.sessionId,
            arguments: _copyArguments(action.arguments ?? {}),
          );
    final reservation = Contract04Reservation._(
        parent as Contract04Parent, unit, tool, snapshot);
    _usedReservations.add(identity);
    _reservations[identity] = reservation;
    return Contract04ReservationResult('reserved', reservation);
  }

  String dispatch(Object? reservation) {
    final matches = _reservations.entries
        .where((entry) => identical(entry.value, reservation));
    if (matches.isEmpty) return 'reservation-denied';
    final saved = _reservations.remove(matches.first.key)!;
    final authorized =
        _authorize(saved._node, saved._unit, saved._tool, saved._action);
    if (authorized != 'allowed') return authorized;
    _consumed[saved._unit] = _consumed[saved._unit]! + 1;
    if (saved._unit == 'toolCalls') _effects++;
    return 'dispatched';
  }

  String release(Object? reservation) {
    final matches = _reservations.entries
        .where((entry) => identical(entry.value, reservation));
    if (matches.isEmpty) return 'reservation-denied';
    _reservations.remove(matches.first.key);
    return 'released';
  }

  String call(Object? parent, String unit, {String? tool, Action? action}) {
    final result = reserve(
        parent: parent,
        unit: unit,
        identity: 'call-${++_sequence}',
        tool: tool,
        action: action);
    return result.outcome == 'reserved'
        ? dispatch(result.reservation)
        : result.outcome;
  }

  String cancel(Object? parent) {
    if (parent is! Contract04Parent || !_nodes.contains(parent))
      return 'parent-denied';
    bool descendant(Contract04Parent node) {
      Contract04Parent? current = node;
      while (current != null) {
        if (identical(current, parent)) return true;
        current = current._parent;
      }
      return false;
    }

    for (final node in _nodes.where(descendant)) {
      node._cancelled = true;
    }
    _reservations.removeWhere((_, value) => value._node.cancelled);
    for (final task in _tasks) {
      if (task.parent.cancelled && task._state == 'queued') {
        task._state = 'cancelled';
        task._done.complete(const Contract04TaskResult('cancelled'));
      }
    }
    _queue.removeWhere((task) => task._state != 'queued');
    return 'cancelled';
  }

  void pause() => _paused = true;
  void resume() {
    _paused = false;
    _pump();
  }

  Contract04Task launchAgent({
    required Object? parent,
    required Iterable<String> tools,
    required Model model,
    required Session session,
    required String prompt,
    Decision Function(Action)? policy,
    Map<String, dynamic> request = const {},
    InterruptHandler? onInterruptDecision,
    List<String> interruptOn = const [],
  }) {
    if (_queue.length + _active >= queueCapacity + workers) {
      _reject('queue-denied', 'childRuns');
    }
    final admission =
        admit(parent: parent, tools: tools, policy: policy, request: request);
    if (admission.parent == null) _reject(admission.outcome, 'childRuns');
    final node = admission.parent!;
    final task = Contract04Task._(
        node,
        () => this.runAgent(
              node,
              model,
              session,
              prompt,
              onInterruptDecision: onInterruptDecision,
              interruptOn: interruptOn,
            ));
    _tasks.add(task);
    _queue.add(task);
    _pump();
    return task;
  }

  void _pump() {
    while (!_paused && _active < workers && _queue.isNotEmpty) {
      final task = _queue.removeFirst();
      if (task._state != 'queued') continue;
      _active++;
      Future<void>(() {
        if (task._state != 'queued') return;
        task._state = 'running';
        try {
          final result = task._run();
          if (task.parent.cancelled) {
            task._state = 'cancelled';
            task._done.complete(const Contract04TaskResult('cancelled'));
          } else {
            task._state = 'completed';
            task._done
                .complete(Contract04TaskResult('completed', result: result));
          }
        } catch (error) {
          if (task.parent.cancelled) {
            task._state = 'cancelled';
            task._done.complete(const Contract04TaskResult('cancelled'));
          } else {
            task._state = 'failed';
            task._done.complete(Contract04TaskResult('failed', error: error));
          }
        }
      }).whenComplete(() {
        _active--;
        _pump();
      });
    }
  }
}
