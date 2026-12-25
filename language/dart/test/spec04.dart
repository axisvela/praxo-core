import 'spec04_governance.dart';
import 'spec04_configuration.dart';
import 'spec04_delegation.dart';
import 'spec04_delegation_agent.dart';
import 'spec04_lifecycle.dart';
import 'spec04_mcp.dart';

Future<void> main() async {
  governance04Tests();
  await configuration04Tests();
  delegation04Traces();
  delegation04InputTests();
  await delegation04AgentTests();
  await lifecycle04Tests();
  await mcp04Tests();
}
