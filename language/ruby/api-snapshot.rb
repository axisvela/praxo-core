#!/usr/bin/env ruby

require 'fileutils'
require_relative 'lib/praxo/contract'

ROOT = File.expand_path(__dir__)
candidate = ARGV.include?('--candidate')
released_version = File.read(File.join(ROOT, 'VERSION')).strip
VERSION = File.read(File.join(ROOT, candidate ? 'CANDIDATE_VERSION' : 'VERSION')).strip
SPEC = Praxo::SPEC_VERSION
if candidate
  require_relative 'lib/praxo/candidate'
  abort 'candidate version metadata mismatch' unless VERSION == Praxo::Candidate::VERSION
end

entries = []
paths = Dir.glob(File.join(ROOT, 'lib', 'praxo', '*.rb'))
paths.concat(Dir.glob(File.join(ROOT, 'lib', 'praxo', 'candidate', '*.rb')))
paths.concat(Dir.glob(File.join(ROOT, 'lib', 'praxo', 'contract04', '*.rb')))
%w[otel_lifecycle.rb otel_lifecycle_payload.rb otel_propagation.rb otel_legacy_projection_dedup.rb].each do |name|
  paths << File.join(ROOT, 'lib', 'praxo', 'adapters', name)
end
paths.sort.each do |path|
  File.readlines(path, chomp: true).each do |line|
    stripped = line.strip
    if (match = stripped.match(/\A(module|class)\s+([A-Z]\w*)/))
      entries << "#{match[1]} #{match[2]}"
    elsif (match = stripped.match(/\Adef\s+(?:self\.)?([a-z_]\w*[!?]?)/))
      entries << "def #{match[1]}"
    end
  end
end
entries = entries.uniq.sort

header = ["# PRAXO-CORE Ruby API #{VERSION}", "# SPEC_VERSION #{SPEC}"]
if candidate && VERSION != released_version
  header << '# Candidate only; target execution contract 0.3.0; not accepted'
end

content = [
  *header,
  '',
  *entries,
  ''
].join("\n")

target = File.join(ROOT, 'api', "#{VERSION}.txt")
if ARGV.include?('--check')
  unless File.exist?(target)
    warn "missing snapshot: #{target}"
    exit 1
  end
  unless File.read(target) == content
    warn "snapshot is stale: #{target}"
    exit 1
  end
  puts "snapshot is current: #{target}"
else
  FileUtils.mkdir_p(File.dirname(target))
  File.write(target, content)
  puts "wrote #{target}"
end
