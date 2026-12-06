require 'rubygems'

version, starter_path = ARGV
gem_home = File.expand_path(ENV.fetch('GEM_HOME'))
gem 'praxo-core', version
spec = Gem.loaded_specs['praxo-core']
raise 'packaged praxo-core was not activated' if spec.nil?
unless File.expand_path(spec.full_gem_path).start_with?(gem_home)
  raise "praxo-core loaded outside the packaged gem home: #{spec.full_gem_path}"
end
require 'praxo/candidate'
loaded = $LOADED_FEATURES.find { |path| path.end_with?('/praxo/candidate.rb') }
raise "candidate loaded outside the packaged artifact: #{loaded.inspect}" unless loaded
unless File.expand_path(loaded).start_with?(gem_home)
  raise "candidate loaded from a checkout: #{loaded}"
end
require starter_path
Starter.run
puts 'packaged consumer: allow and deny governance passed'
