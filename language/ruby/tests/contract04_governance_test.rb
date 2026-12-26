require_relative '../lib/praxo'
require_relative 'contract04_support'

module Contract04GovernanceTests
  G = Praxo::Contract04::Governance

  module_function

  def run
    fixture = Contract04Support.read_json(File.join(Contract04Support.spec_root, 'contract-0.4.0/governance.json'))
    Contract04Support.check(fixture['status'] == 'active' && fixture['targetSpecVersion'] == '0.4.0',
                            'governance proposal metadata')
    common = G.common_vectors(fixture)
    Contract04Support.check(common.length == 11, "expected 11 common governance vectors, got #{common.length}")
    common.each do |vector|
      Contract04Support.check(!vector.key?('requiresSeam'), 'common vector must not require seam')
    end

    report = G.run_common_vectors(fixture)
    Contract04Support.check(report['passed'].length == 11 && report['failures'].empty?, 'all 11 common vectors pass')

    evaluated = G.evaluate_fixture(fixture)
    Contract04Support.check(evaluated['passed'].length == 11, 'evaluate_fixture passed count')
    non_common = fixture['vectors'].reject { |v| v['scope'] == 'common' }
    expected_skipped = non_common.map { |v| v['id'] }
    Contract04Support.check(evaluated['skipped'].sort == expected_skipped.sort,
                            "non-common seams skipped explicitly: #{evaluated['skipped'].inspect}")
    Contract04Support.check((evaluated['passed'] & evaluated['skipped']).empty?, 'skipped vector counted as pass')
    Contract04Support.check(G::SUPPORTED_SEAMS.empty?, 'ruby does not declare Go on-tool-call seam')
    Contract04Support.check(G::SEAM_REASON.key?('on-tool-call'), 'unsupported seam reason documented')

    common.each do |vector|
      result = G.run_vector(vector)
      problems = G.vector_problems(vector, result)
      Contract04Support.check(problems.empty?, "vector #{vector['id']} failed: #{problems.inspect}")
      Contract04Support.check(result.error_code != 'CONFIG_CLEANUP_FAILED' && result.error_code != 'CONFIG_CLEANUP_INCOMPLETE',
                              'internal cleanup code surfaced as wire error')

      tampered = Contract04Support.deep_copy(vector)
      tampered['expect'] = { 'error' => false, 'toolInvocations' => 99 }
      unless result.error.nil? && result.invocations.length == 99
        Contract04Support.check(!G.vector_problems(tampered, result).empty?,
                                'negative control did not detect wrong expectation')
      end
    end

    final_denied = common.find { |v| v['id'] == 'governance.final-reauthorization-denied' }
    denied_result = G.run_vector(final_denied)
    Contract04Support.check(denied_result.invocations.empty? && denied_result.error_code == 'AGENT_POLICY_DENIED',
                            'final argument patch executed tool or missed policy denial')

    unmodified = common.find { |v| v['id'] == 'governance.unmodified-approval-executes-once' }
    approved = G.run_vector(unmodified)
    Contract04Support.check(approved.invocations.length == 1 && approved.error.nil?, 'unmodified approval did not execute once')
    Contract04Support.check(approved.events == %w[run.started tool.interrupt tool.call run.completed], 'approval event sequence')

    puts 'ruby contract04 governance tests passed'
  end
end
