import '../lib/candidate.dart';
import '../lib/praxo_core.dart';

void candidateMetadataTests() {
  for (final native in [
    Exception('metadata credential'),
    StateError('metadata credential')
  ]) {
    var modelCalls = 0;
    final registry = _MetadataRegistry(native);
    final source = CandidateOptions(_MetadataModel(() => modelCalls++))
      ..allowAllRegisteredTools = true
      ..tools = registry;
    final runner = CandidateRunner(source);
    CandidateError failure(String code) {
      try {
        runner.run(const Session(id: 'metadata'), 'go');
      } on CandidateError catch (error) {
        if (error.code != code || error.operation != 'run.validate') {
          throw StateError('unexpected classification: $error');
        }
        return error;
      }
      throw StateError('expected $code');
    }

    failure('AGENT_POLICY_REQUIRED');
    source.policy = (_) => const Decision(allowed: true);
    source.requireToolScope = true;
    failure('AGENT_TOOL_SCOPE_REQUIRED');
    source.requireToolScope = false;
    source.scope = <String>[];
    failure('AGENT_INVALID_OPTIONS');
    source.scope = null;
    registry.error = StateError('must not resnapshot');
    for (var run = 0; run < 2; run++) {
      if (!identical(failure('AGENT_INVALID_OPTIONS').cause, native)) {
        throw StateError('assembly cause not retained');
      }
    }
    if (modelCalls != 0 ||
        registry.toolCalls != 0 ||
        registry.metadataCalls != 1) {
      throw StateError('metadata failure executed work or resnapshotted');
    }
  }
  final nonError = Object();
  final source = CandidateOptions(StaticModel('done'))
    ..allowAllRegisteredTools = true
    ..tools = _MetadataRegistry(nonError);
  try {
    CandidateRunner(source);
  } catch (error) {
    if (identical(error, nonError)) return;
    rethrow;
  }
  throw StateError('non-error throw must escape assembly');
}

class _MetadataRegistry extends Registry {
  Object error;
  int metadataCalls = 0;
  int toolCalls = 0;

  _MetadataRegistry(this.error) {
    register(FuncTool('echo', '', (_) => toolCalls++));
  }

  @override
  List<ToolSpec> specs() {
    metadataCalls++;
    throw error;
  }
}

class _MetadataModel implements Model {
  final void Function() onCall;
  _MetadataModel(this.onCall);

  @override
  Response generate(Request request) {
    onCall();
    return Response(message: Message.assistant('done'));
  }
}
