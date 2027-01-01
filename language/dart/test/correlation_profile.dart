import 'correlation_profile_scenarios.dart';
import 'correlation_profile_vectors.dart';

void correlationProfileTests() {
  final vectors = runCorrelationVectorFixtures();
  correlationCheck(vectors == 56, 'expected 56 correlation vectors');
  final scenarios = runCorrelationScenarios();
  correlationCheck(scenarios == 24, 'expected 24 cor scenarios');
  print('dart correlation profile tests passed: vectors=$vectors scenarios=$scenarios');
}

void main() {
  correlationProfileTests();
}
