require 'json'
require_relative '../lib/praxo/candidate'

root = File.expand_path('../../..', __dir__)
ruby_root = File.expand_path('..', __dir__)
candidate = Praxo::Candidate
raise 'candidate version mismatch' unless File.read(File.join(ruby_root, 'CANDIDATE_VERSION')).strip == candidate::VERSION
raise 'release binding mismatch' unless Praxo::SPEC_VERSION == '0.3.0'
raise 'candidate target mismatch' unless candidate::TARGET_SPEC_VERSION == '0.3.0'
catalog = JSON.parse(File.read(File.join(root, 'spec/execution/errors.json')))
entries = catalog.fetch('codes').to_h { |entry| [entry.fetch('code'), entry] }
boundary = candidate.const_get(:Boundary)
boundary::KNOWN.each do |code, (category, operation)|
  entry = entries.fetch(code)
  raise "category mismatch: #{code}" unless entry.fetch('category') == category
  operations = operation ? [operation] : boundary::MULTI.fetch(code)
  raise "operation mismatch: #{code}" unless operations.sort == entry.fetch('operations').sort ||
                                             (operation && entry.fetch('operations').include?(operation))
  operations.each do |owner|
    native = Praxo::Error.new(code, 'credential')
    classified = boundary.classify(native, owner)
    raise "lost classification: #{code}" unless classified.code == code && classified.operation == owner
  end
end
raise 'catalog identities missing' unless (entries.keys - boundary::KNOWN.keys).empty?
boundary::FALLBACK.each do |operation, (code, category)|
  entry = entries.fetch(code)
  raise "invalid fallback: #{operation}" unless entry.fetch('category') == category && entry.fetch('operations').include?(operation)
end
parity = File.read(File.join(root, 'spec/parity/ruby.md'))
%w[Options Runner Error VERSION TARGET_SPEC_VERSION].each do |name|
  raise "missing candidate parity symbol: #{name}" unless parity.include?("Praxo::Candidate::#{name}")
end
%i[allow_no_policy allow_all_tools all_registered_tools!].each do |name|
  raise "missing candidate method: #{name}" unless candidate::Options.method_defined?(name)
  raise "missing candidate parity method: #{name}" unless parity.include?(name.to_s)
end
%w[Praxo::Execution outcome metric_labels model_middleware on_tool_result].each do |name|
  raise "missing execution parity symbol: #{name}" unless parity.include?(name)
end
raise 'missing execution outcome' unless Praxo::Execution.outcome(state: 'failed').effect_certainty == 'unknown'
raise 'missing error outcome' unless candidate::Error.instance_method(:outcome)
raise 'missing error metric labels' unless candidate::Error.instance_method(:metric_labels)
puts "ruby candidate metadata/parity checks passed (#{entries.length} catalog identities)"
