import 'dart:io';

import 'errors.dart';
import 'json.dart';
import 'middleware.dart';
import 'models.dart';

/// The EventSink API.
abstract class EventSink {
  /// Handles emit().
  void emit(Event event);
}

/// The MultiSink API.
class MultiSink implements EventSink {
  /// The sinks value.
  final List<EventSink> sinks;

  /// Creates a MultiSink instance.
  MultiSink(this.sinks);

  @override
  void emit(Event event) {
    for (final sink in sinks) {
      sink.emit(event);
    }
  }
}

/// The FilterSink API.
class FilterSink implements EventSink {
  /// The sink value.
  final EventSink sink;
  /// Handles Function().
  final bool Function(Event) predicate;

  /// Creates a FilterSink instance.
  FilterSink(this.sink, this.predicate);

  @override
  void emit(Event event) {
    if (predicate(event)) sink.emit(event);
  }
}

/// The PiiRedactedSink API.
class PiiRedactedSink implements EventSink {
  /// The sink value.
  final EventSink sink;
  /// The redactor value.
  final PiiRedactor redactor;

  /// Creates a PiiRedactedSink instance.
  PiiRedactedSink(this.sink, this.redactor);

  @override
  void emit(Event event) {
    final data =
        event.data == null ? null : redactor.redactEventValue(event.data);
    sink.emit(Event(
      type: event.type,
      sessionId: event.sessionId,
      runId: event.runId,
      data: data,
    ));
  }
}

/// The MemoryStore API.
class MemoryStore {
  final Map<String, List<MemoryRecord>> _records = {};
  int _sequence = 0;

  /// Handles put().
  MemoryRecord put(String sessionId, MemoryRecord record) {
    if (record.id.isEmpty) {
      record.id = 'mem-${DateTime.now().millisecondsSinceEpoch}-${_sequence++}';
    }
    record.createdAt ??= DateTime.now().toUtc().toIso8601String();
    _records.putIfAbsent(sessionId, () => []).add(record);
    return record;
  }

  /// Handles search().
  List<MemoryRecord> search(String sessionId, String query, int limit) {
    final needle = query.trim().toLowerCase();
    final matches = (_records[sessionId] ?? [])
        .where((record) => needle.isEmpty || record.content.toLowerCase().contains(needle))
        .toList();
    matches.sort((a, b) => (b.createdAt ?? '').compareTo(a.createdAt ?? ''));
    if (limit > 0 && matches.length > limit) return matches.take(limit).toList();
    return matches;
  }
}

/// The CheckpointAllowlist API.
class CheckpointAllowlist {
  final Set<String> _registered = {};

  /// Handles register().
  void register(String type) {
    if (type.isEmpty) {
      throw const PraxoError('CHECKPOINT_ERROR', 'checkpoint: type is required');
    }
    _registered.add(type);
  }

  /// Handles marshal().
  String marshal(String type, dynamic value) {
    if (!_registered.contains(type)) {
      throw PraxoError('CHECKPOINT_TYPE_NOT_ALLOWED',
          'checkpoint: payload type not allowed: $type');
    }
    return Json.stringify({'type': type, 'data': value});
  }

  /// Handles unmarshal().
  dynamic unmarshal(String data) {
    final envelope = Json.parse(data);
    if (envelope is! Map) {
      throw const PraxoError('CHECKPOINT_ERROR',
          'checkpoint: envelope must be an object');
    }
    final type = envelope['type'] is String ? envelope['type'] as String : '';
    if (!_registered.contains(type)) {
      throw PraxoError('CHECKPOINT_TYPE_NOT_ALLOWED',
          'checkpoint: payload type not allowed: $type');
    }
    return envelope['data'];
  }
}

/// The PathChecker API.
class PathChecker {
  /// The grants value.
  final List<PathGrant> grants;

  /// Creates a PathChecker instance.
  PathChecker(List<PathGrant> grants)
      : grants = [
          for (final grant in grants)
            PathGrant(root: _normalizeRoot(grant.root), access: grant.access)
        ];

  /// Handles check().
  Decision check(String target, String need) {
    if (!const {'read', 'write', 'readwrite'}.contains(need)) {
      throw const PraxoError('POLICY_ERROR', 'policy: invalid access');
    }
    if (grants.isEmpty) {
      return const Decision(allowed: false, reason: 'no allowed roots');
    }
    final resolved = _normalize(target);
    String? matched;
    for (final grant in grants) {
      final root = grant.root;
      if (!_within(root, resolved)) continue;
      matched = root;
      if (_allows(grant.access, need)) {
        return Decision(allowed: true, reason: 'path within $root');
      }
    }
    return Decision(
      allowed: false,
      reason: matched == null ? 'outside roots' : 'insufficient grant',
    );
  }

  /// Handles allowed().
  bool allowed(String target, String need) {
    try {
      return check(target, need).allowed;
    } on PraxoError {
      return false;
    }
  }
}

String _normalizeRoot(String value) {
  if (value.isEmpty) {
    throw const PraxoError('POLICY_ERROR', 'policy: path grant root is required');
  }
  return _normalize(value);
}

String _normalize(String value) {
  var path = value.replaceAll('\\', '/');
  if (Platform.isWindows &&
      RegExp(r'^[a-zA-Z]:').hasMatch(path) &&
      !RegExp(r'^[a-zA-Z]:/').hasMatch(path)) {
    throw const PraxoError('POLICY_ERROR', 'policy: drive-relative path');
  }
  if (!_isAbsolutePath(path)) {
    final current = Directory.current.path.replaceAll('\\', '/');
    path = '$current/$path';
  }
  try {
    return _clean(_resolvePath(path, 0));
  } on FileSystemException catch (error) {
    throw PraxoError('POLICY_ERROR', 'policy: resolve path: $error');
  }
}

bool _isAbsolutePath(String path) {
  return path.startsWith('/') || RegExp(r'^[a-zA-Z]:/').hasMatch(path);
}

String _resolvePath(String path, int depth) {
  if (depth > 64) {
    throw const PraxoError('POLICY_ERROR', 'policy: too many links');
  }
  if (_exists(path)) {
    return File(path).resolveSymbolicLinksSync();
  }
  final target = _linkTarget(path);
  if (target != null) {
    final combined =
        _isAbsolutePath(target) ? target : '${_parentPath(path)}/$target';
    return _resolvePath(combined, depth + 1);
  }
  final parent = _parentPath(path);
  if (parent == path || parent.isEmpty) {
    return path;
  }
  final base = _baseName(path);
  final resolvedParent = _resolvePath(parent, depth + 1);
  return _join(resolvedParent, base);
}

bool _exists(String path) {
  try {
    return FileStat.statSync(path).type != FileSystemEntityType.notFound;
  } on FileSystemException catch (error) {
    final code = error.osError?.errorCode;
    if (code == 2 || code == 3 || code == 20) {
      return false;
    }
    rethrow;
  }
}

String? _linkTarget(String path) {
  if (!FileSystemEntity.isLinkSync(path)) {
    return null;
  }
  return Link(path).targetSync();
}

String _clean(String value) {
  final path = value.replaceAll('\\', '/');
  return Platform.isWindows ? path.toLowerCase() : path;
}

String _join(String parent, String child) {
  if (parent.endsWith('/')) {
    return '$parent$child';
  }
  return '$parent/$child';
}

String _parentPath(String path) {
  final index = path.lastIndexOf('/');
  if (index < 0) return '.';
  if (index == 0) return '/';
  if (index == 2 && path.length > 2 && path[1] == ':') {
    return path.substring(0, 3);
  }
  return path.substring(0, index);
}

String _baseName(String path) {
  final index = path.lastIndexOf('/');
  return index < 0 ? path : path.substring(index + 1);
}

bool _within(String root, String target) {
  if (target == root) return true;
  if (root.endsWith('/')) return target.startsWith(root);
  return target.startsWith('$root/');
}
bool _allows(String grant, String need) {
  if (need == 'read') return grant == 'read' || grant == 'readwrite';
  if (need == 'write') return grant == 'write' || grant == 'readwrite';
  return grant == 'readwrite';
}

/// The ContextBudget API.
class ContextBudget {
  /// The maxTokens value.
  final int maxTokens;
  /// The keepRecent value.
  final int keepRecent;

  /// Creates a ContextBudget instance.
  const ContextBudget({this.maxTokens = 0, this.keepRecent = 0});

  /// Handles compact().
  (List<Message>, bool) compact(List<Message> messages) {
    if (maxTokens <= 0 || estimateTokens(messages) <= maxTokens) {
      return (messages, true);
    }
    final system = <Message>[];
    final rest = <Message>[];
    for (final message in messages) {
      if (message.role == roleSystem) {
        if ((message.content ?? '').startsWith('[context compacted:')) continue;
        system.add(message);
      } else {
        rest.add(message);
      }
    }
    if (estimateTokens(system) > maxTokens) {
      if (system.isEmpty) return (<Message>[], false);
      final first = Message(
        role: system.first.role,
        content: truncateToTokens(system.first.content ?? '', maxTokens - 4),
        contentBlocks: system.first.contentBlocks,
        toolCalls: system.first.toolCalls,
        toolId: system.first.toolId,
      );
      system
        ..clear()
        ..add(first);
      if (estimateTokens(system) > maxTokens) return (<Message>[], false);
    }
    final keep = keepRecent > 0 ? keepRecent : 4;
    var start = rest.length - keep;
    if (start < 0) start = 0;
    while (start > 0 && rest[start].role == roleTool) {
      start--;
    }
    final marker = Message.text(roleSystem,
        '[context compacted: $start older messages omitted]');
    final kept = rest.sublist(start);
    List<Message> build() => [
          ...system,
          if (start > 0) marker,
          ...kept,
        ];
    var output = build();
    while (estimateTokens(output) > maxTokens && kept.length > 1) {
      if (kept[1].role == roleTool) break;
      kept.removeAt(0);
      output = build();
    }
    return (output, estimateTokens(output) <= maxTokens);
  }
}

/// Handles estimateTokens().
int estimateTokens(List<Message> messages) {
  var total = 0;
  for (final message in messages) {
    total += 4 + (message.content ?? '').length ~/ 4;
    total += (message.toolId ?? '').length ~/ 4;
    for (final block in message.contentBlocks) {
      total += 4 + (block.text ?? '').length ~/ 4;
      total += (block.imageUrl ?? '').length ~/ 4;
      total += (block.data ?? '').length ~/ 4;
    }
    for (final call in message.toolCalls) {
      total += 4 + call.name.length ~/ 4;
      total += Json.stringify(call.arguments).length ~/ 4;
    }
  }
  return total;
}

/// Handles truncateToTokens().
String truncateToTokens(String value, int tokens) {
  if (tokens <= 0) return '';
  final limit = tokens * 4;
  if (value.length <= limit) return value;
  if (limit <= 16) return value.substring(0, limit);
  return '${value.substring(0, limit - 16)}\n[truncated]';
}
