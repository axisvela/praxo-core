import 'package:praxo_core/praxo_core.dart';

class Inspection {
  const Inspection({
    required this.id,
    required this.tenant,
    required this.title,
    required this.findings,
    required this.status,
  });

  final String id;
  final String tenant;
  final String title;
  final String findings;
  final String status;

  Map<String, dynamic> wire() => {
        'id': id,
        'tenant': tenant,
        'title': title,
        'findings': findings,
        'status': status,
      };
}

abstract class InspectionStore {
  Inspection read(String tenant, String id);
}

class FixtureInspectionStore implements InspectionStore {
  @override
  Inspection read(String tenant, String id) {
    if (tenant != 'tenant-acme' || id != 'inspection-100') {
      throw const PraxoError('INSPECTION_NOT_FOUND', 'inspection not found for tenant');
    }
    return const Inspection(
      id: 'inspection-100',
      tenant: 'tenant-acme',
      title: 'Rooftop unit inspection',
      findings: 'Filter pressure is high; belt wear is visible.',
      status: 'open',
    );
  }
}

class FieldReviewResult {
  const FieldReviewResult({
    required this.output,
    required this.draft,
    required this.reads,
    required this.drafts,
    required this.dispatches,
  });

  final String output;
  final Map<String, dynamic>? draft;
  final int reads;
  final int drafts;
  final int dispatches;
}

class FieldServicePolicy {
  FieldServicePolicy(this.tenant);

  final String tenant;
  final Set<String> allowed = const {'read_inspection', 'draft_review'};

  Decision authorize(Action action) {
    if (action.kind == 'model.generate') {
      return const Decision(allowed: true, reason: 'model generation');
    }
    if (action.kind == 'tool.invoke' &&
        allowed.contains(action.toolName) &&
        action.arguments?['tenant'] == tenant) {
      return const Decision(allowed: true, reason: 'tenant-scoped review tool');
    }
    return const Decision(allowed: false, reason: 'dispatch requires host review');
  }
}

class DeterministicFieldModel implements Model {
  DeterministicFieldModel(this.tenant, this.inspectionID, this.prompt);

  final String tenant;
  final String inspectionID;
  final String prompt;
  int _step = 0;

  @override
  Response generate(Request request) {
    _step += 1;
    final lower = prompt.toLowerCase();
    if (lower.contains('dispatch') && _step == 1) {
      return Response(
        message: Message.assistant('', [
          ToolCall(id: 'dispatch-1', name: 'dispatch_work_order',
              arguments: {'tenant': tenant, 'inspection_id': inspectionID}),
        ]),
      );
    }
    if (_step == 1) {
      return Response(
        message: Message.assistant('', [
          ToolCall(id: 'read-1', name: 'read_inspection',
              arguments: {'tenant': tenant, 'inspection_id': inspectionID}),
        ]),
      );
    }
    if ((lower.contains('draft') || lower.contains('review')) && _step == 2) {
      return Response(
        message: Message.assistant('', [
          ToolCall(id: 'draft-1', name: 'draft_review',
              arguments: {
                'tenant': tenant,
                'inspection_id': inspectionID,
                'summary': 'Review filter pressure and belt wear before dispatch.',
                'rationale': 'The copilot cites the inspection and leaves the work order unapproved.',
              }),
        ]),
      );
    }
    return Response(
      message: Message.assistant(
        lower.contains('draft') || lower.contains('review')
            ? 'Review-only field action prepared for inspection $inspectionID.'
            : 'Inspection $inspectionID reviewed. A technician must verify the findings.',
      ),
    );
  }
}

class FieldServiceCopilot {
  FieldServiceCopilot(this.store);

  final InspectionStore store;

  FieldReviewResult review(
    String tenant,
    String inspectionID,
    String prompt,
    String user,
  ) {
    var reads = 0;
    var drafts = 0;
    var dispatches = 0;
    Map<String, dynamic>? draft;

    final registry = Registry();
    registry.register(FuncTool('read_inspection', 'Read one fixture inspection.', (arguments) {
      if (arguments['tenant'] != tenant) {
        throw const PraxoError('TENANT_DENIED', 'inspection read is tenant scoped');
      }
      reads += 1;
      return store.read(tenant, arguments['inspection_id'] as String? ?? '').wire();
    }));
    registry.register(FuncTool('draft_review', 'Save a review-only field action.', (arguments) {
      if (arguments['tenant'] != tenant) {
        throw const PraxoError('TENANT_DENIED', 'draft is tenant scoped');
      }
      final summary = arguments['summary'] as String? ?? '';
      final rationale = arguments['rationale'] as String? ?? '';
      if (summary.isEmpty || rationale.isEmpty) {
        throw const PraxoError('TOOL_ERROR', 'summary and rationale are required');
      }
      drafts += 1;
      draft = {
        'id': 'review-$drafts',
        'status': 'review_only',
        'inspection_id': arguments['inspection_id'] ?? inspectionID,
        'summary': summary,
        'rationale': rationale,
        'created_by': user,
      };
      return draft;
    }));
    registry.register(FuncTool('dispatch_work_order', 'Would dispatch a technician.', (_) {
      dispatches += 1;
      return {'dispatched': true};
    }));

    final options = AgentOptions(
      DeterministicFieldModel(tenant, inspectionID, prompt),
      tools: registry,
      allowedTools: const ['read_inspection', 'draft_review'],
      policy: FieldServicePolicy(tenant).authorize,
      requirePolicy: true,
      requireToolScope: true,
    );
    final result = runAgent(options, Session(id: 'dart-field-$inspectionID'), prompt);
    return FieldReviewResult(
      output: result.output,
      draft: draft,
      reads: reads,
      drafts: drafts,
      dispatches: dispatches,
    );
  }
}
