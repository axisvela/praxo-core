import '../lib/praxo_core.dart';
import 'spec04_support.dart';

void delegation04Traces() {
  final fixture = fixture04('contract-0.4.0/delegation.json');
  var traces = 0;
  var steps = 0;
  for (final raw in fixture['cases'] as List) {
    final item = raw as Map;
    final root = <String, dynamic>{
      ...fixture['root'] as Map<String, dynamic>,
      ...?item['root'] as Map<String, dynamic>?,
    };
    final manager = Contract04Delegation(
      maxDepth: root['maxDepth'],
      limits: Map<String, dynamic>.from(root['limits'] as Map),
      tools: (root['tools'] as List).cast<String>(),
      delegable: (root['delegable'] as List).cast<String>(),
      ceiling: (root['ceiling'] as List).cast<String>(),
      deniedTools: (root['deniedTools'] as List? ?? []).cast<String>(),
      policyError: root['policyError'] as bool? ?? false,
    );
    final nodes = <String, Contract04Parent>{'root': manager.root};
    final reservations = <String, Contract04Reservation>{};
    for (final rawStep in item['steps'] as List) {
      final step = Map<String, dynamic>.from(rawStep as Map);
      final id = step['id'] as String?;
      final reservationId = step['reservation'] as String?;
      String outcome;
      switch (step['op']) {
        case 'launch':
          final result = manager.admit(
            parent: nodes[step['parent']],
            tools: (step['tools'] as List).cast<String>(),
            identity: id,
            deniedTools: (step['deniedTools'] as List? ?? []).cast<String>(),
            request: step,
          );
          outcome = result.outcome;
          if (result.parent != null) nodes[id!] = result.parent!;
        case 'reserve':
          final result = manager.reserve(
              parent: nodes[id],
              unit: step['unit'] as String,
              identity: reservationId!,
              tool: step['tool'] as String?);
          outcome = result.outcome;
          if (result.reservation != null)
            reservations[reservationId] = result.reservation!;
        case 'dispatch':
          outcome = manager.dispatch(reservations[reservationId]);
        case 'release':
          outcome = manager.release(reservations[reservationId]);
        case 'cancel':
          outcome = manager.cancel(nodes[id]);
        case 'call':
          outcome = manager.call(nodes[id], step['unit'] as String,
              tool: step['tool'] as String?);
        default:
          throw StateError('unknown native trace operation');
      }
      equal04(outcome, step['expect'], '${item['id']} step $steps');
      steps++;
    }
    equal04({'effects': manager.effects, 'consumed': manager.consumed},
        item['expect'], '${item['id']} totals');
    traces++;
  }
  check04(traces == 17, '17 native delegation traces');
  print('SPEC04 delegation traces=$traces steps=$steps passed');
}

void delegation04InputTests() {
  var checks = 0;
  final invalid = <Map<String, dynamic>>[
    {},
    {'childRuns': 1, 'modelCalls': 1},
    {'childRuns': true, 'modelCalls': 1, 'toolCalls': 1},
    {'childRuns': 1.0, 'modelCalls': 1, 'toolCalls': 1},
    {'childRuns': -1, 'modelCalls': 1, 'toolCalls': 1},
    {'childRuns': 2147483648, 'modelCalls': 1, 'toolCalls': 1},
    {'childRuns': 1, 'modelCalls': 1, 'toolCalls': 1, 'other': 1},
  ];
  for (final limits in invalid) {
    var rejected = false;
    try {
      Contract04Delegation(
          maxDepth: 1, limits: limits, tools: [], delegable: [], ceiling: []);
    } on PraxoError catch (error) {
      rejected = error.code == 'AGENT_INVALID_OPTIONS';
    }
    check04(rejected, 'invalid explicit root limits $limits');
    checks++;
  }
  for (final depth in [null, true, 0.5, -1, 2147483648]) {
    var rejected = false;
    try {
      Contract04Delegation(
          maxDepth: depth,
          limits: {'childRuns': 0, 'modelCalls': 0, 'toolCalls': 0},
          tools: [],
          delegable: [],
          ceiling: []);
    } on PraxoError catch (error) {
      rejected = error.code == 'AGENT_INVALID_OPTIONS';
    }
    check04(rejected, 'invalid depth');
    checks++;
  }
  final manager = Contract04Delegation(
      maxDepth: 1,
      limits: {'childRuns': 1, 'modelCalls': 1, 'toolCalls': 1},
      tools: ['read'],
      delegable: ['read'],
      ceiling: ['read']);
  final first = manager.reserve(
      parent: manager.root, unit: 'modelCalls', identity: 'once');
  check04(
      manager.release(first.reservation) == 'released', 'release reservation');
  checks++;
  check04(
      manager
              .reserve(
                  parent: manager.root, unit: 'modelCalls', identity: 'once')
              .outcome ==
          'reservation-denied',
      'released identity cannot be reused');
  checks++;
  check04(manager.dispatch(first.reservation) == 'reservation-denied',
      'released handle cannot dispatch');
  checks++;
  final foreign = Contract04Delegation(maxDepth: 1,
      limits: {'childRuns': 1, 'modelCalls': 1, 'toolCalls': 1},
      tools: [], delegable: [], ceiling: []);
  check04(manager.admit(parent: foreign.root, tools: []).outcome ==
      'parent-denied', 'foreign parent handle denied');
  checks++;
  final arguments = <String, dynamic>{'value': 'original'};
  final snapshots = Contract04Delegation(maxDepth: 1,
      limits: {'childRuns': 1, 'modelCalls': 1, 'toolCalls': 1},
      tools: ['read'], delegable: ['read'], ceiling: ['read'],
      policies: [(action) => Decision(allowed: action.arguments?['value'] == 'original')]);
  final reserved = snapshots.reserve(parent: snapshots.root, unit: 'toolCalls',
      identity: 'snapshot', tool: 'read',
      action: Action(kind: 'tool.invoke', sessionId: 'snapshot', toolName: 'read', arguments: arguments));
  arguments['value'] = 'changed';
  check04(reserved.outcome == 'reserved' && snapshots.dispatch(reserved.reservation) ==
      'dispatched', 'reservation owns private argument snapshot');
  checks++;
  print('SPEC04 delegation root/reservation edges=$checks passed');
}
