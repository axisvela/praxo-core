class OtelTraceContext {
  final String traceId;
  final String spanId;
  final String flags;
  final String tracestate;

  const OtelTraceContext._(
      this.traceId, this.spanId, this.flags, this.tracestate);

  static OtelTraceContext parse(String traceparent, {String tracestate = ''}) {
    final match = RegExp(r'^00-([0-9a-f]{32})-([0-9a-f]{16})-([0-9a-f]{2})$')
        .firstMatch(traceparent);
    if (match == null ||
        match.group(1) == '00000000000000000000000000000000' ||
        match.group(2) == '0000000000000000' ||
        !validTracestate(tracestate)) {
      throw ArgumentError('invalid W3C trace context');
    }
    return OtelTraceContext._(
        match.group(1)!, match.group(2)!, match.group(3)!, tracestate);
  }

  String get traceparent => '00-$traceId-$spanId-$flags';

  static bool validTracestate(String value) {
    if (value.isEmpty) return true;
    if (value.length > 512 || value.codeUnits.any((c) => c > 126 || c < 32)) {
      return false;
    }
    final members = value.split(',');
    if (members.length > 32) return false;
    final keys = <String>{};
    final simple = RegExp(r'^[a-z][a-z0-9_\-*/]{0,255}$');
    final tenant =
        RegExp(r'^[a-z0-9][a-z0-9_\-*/]{0,240}@[a-z][a-z0-9_\-*/]{0,13}$');
    for (final member in members) {
      final trimmed = member.trim();
      final equal = trimmed.indexOf('=');
      if (equal <= 0) return false;
      final key = trimmed.substring(0, equal);
      final content = trimmed.substring(equal + 1);
      if ((!simple.hasMatch(key) && !tenant.hasMatch(key)) ||
          !keys.add(key) ||
          content.isEmpty ||
          content.length > 256 ||
          content.endsWith(' ') ||
          content.contains('=')) {
        return false;
      }
    }
    return true;
  }
}
