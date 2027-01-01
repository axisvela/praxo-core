import 'dart:io';
import 'dart:isolate';

import 'package:praxo_core/praxo_core.dart';
import '../../installed/test/spec04.dart' as suite;

Future<void> main() async {
  final installed = Directory(Platform.environment['PRAXO_INSTALL_ROOT']!)
      .resolveSymbolicLinksSync();
  for (final name in [
    'version.dart',
    'contract04/config_validate.dart',
    'contract04/delegation.dart'
  ]) {
    final uri = await Isolate.resolvePackageUri(
        Uri.parse('package:praxo_core/src/$name'));
    if (uri == null) throw StateError('package origin unavailable');
    final origin = File.fromUri(uri).resolveSymbolicLinksSync();
    if (!origin.startsWith('$installed${Platform.pathSeparator}')) {
      throw StateError('runtime origin outside isolated installation');
    }
  }
  final expectedVersion = File('$installed/VERSION').readAsStringSync().trim();
  if (SPEC_VERSION != '0.5.0' || praxoCoreVersion != expectedVersion) {
    throw StateError('artifact version mismatch');
  }
  if (!File('$installed/pubspec.yaml')
      .readAsStringSync()
      .contains('version: $praxoCoreVersion')) {
    throw StateError('manifest/runtime version mismatch');
  }
  print(
      'SPEC04 installed package origin/version passed: $praxoCoreVersion / $SPEC_VERSION');
  await suite.main();
}
