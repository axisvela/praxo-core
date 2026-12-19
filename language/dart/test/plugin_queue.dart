import 'dart:convert';
import 'dart:io';

import '../lib/praxo_core.dart';

Future<String> outcome(Future<List<int>> operation) async {
  try {
    return utf8.decode(await operation);
  } on PluginCallException catch (error) {
    return error.code;
  }
}

void check(bool value, String message) {
  if (!value) throw StateError(message);
}

Future<void> main() async {
  final python = Platform.environment['PRAXO_TEST_PYTHON'] ??
      (Platform.isWindows ? r'C:\Python314\python.exe' : 'python3');
  final host = PluginProcessHost(PluginProcessConfig(
    pluginId: 'com.example.echo',
    path: python,
    args: [File('test/fixtures/process_plugin.py').absolute.path],
    invokeTimeout: const Duration(milliseconds: 400),
    gracePeriod: const Duration(milliseconds: 100),
  ));
  await host.start();
  try {
    final first = outcome(host.invoke('tool.provider', 'block'));
    final elapsed = Stopwatch()..start();
    final queued = outcome(host.invoke('tool.provider', 'echo', [],
        const Duration(milliseconds: 50)));
    final waiting = List.generate(
        62, (_) => outcome(host.invoke('tool.provider', 'echo')));
    final full = await outcome(host.invoke('tool.provider', 'echo'));
    check(full == 'INVALID_REQUEST', 'queue capacity enforced');
    check(await queued == 'TIMEOUT', 'queue deadline enforced');
    check(elapsed.elapsedMilliseconds < 350, 'queue timeout precedes active call');
    check(await first == 'TIMEOUT', 'active exchange timeout');
    await Future.wait(waiting);
    check(!host.isActive, 'timed out host inactive');
  } finally {
    await host.stop();
  }
  print('plugin queue tests passed');
}
