part of 'agent.dart';

extension _AgentLifecycle on Agent {
  Response _generateObserved(Request request) {
    final model = options.model;
    Response invoke() {
      final onDelta = options.onDelta;
      if (onDelta == null) return model.generate(request);
      if (model is! StreamingModel) {
        throw const PraxoError(
            'AGENT_STREAM', 'agent: model does not support streaming');
      }
      return (model as StreamingModel).generateStream(request, (delta) {
        _checkDeadline();
        onDelta(delta);
      });
    }

    if (options.onDelta != null && model is! StreamingModel) return invoke();
    return model is LifecycleAttemptModel
        ? invoke()
        : modelAttempt(() {
            final value = invoke();
            _checkDeadline();
            return value;
          }, streaming: options.onDelta != null);
  }
}
