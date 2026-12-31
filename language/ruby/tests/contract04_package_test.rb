require 'rubygems'
require 'rubygems/package'
require 'rubygems/installer'
require 'tmpdir'
require 'fileutils'
require 'rbconfig'
require_relative 'contract04_support'

module Contract04PackageTests
  module_function

  def run
    sdk_root = File.expand_path('..', __dir__)
    version = File.read(File.join(sdk_root, 'VERSION')).strip
    spec_root = Contract04Support.spec_root

    Dir.mktmpdir('praxo-ruby-04-gem-') do |tmp|
      pkg_dir = File.join(tmp, 'pkg')
      FileUtils.mkdir_p(pkg_dir)
      %w[lib api tests].each do |dir|
        source = File.join(sdk_root, dir)
        FileUtils.cp_r(source, File.join(pkg_dir, dir)) if Dir.exist?(source)
      end
      %w[VERSION praxo-core.gemspec README.md REGISTRY.md llms.txt llms.md LICENSE CHANGELOG.md].each do |name|
        source = File.join(sdk_root, name)
        FileUtils.cp(source, File.join(pkg_dir, name)) if File.file?(source)
      end

      dest_spec = File.join(pkg_dir, 'spec')
      FileUtils.mkdir_p(dest_spec)
      FileUtils.cp_r(File.join(spec_root, 'portable-config'), File.join(dest_spec, 'portable-config'))
      FileUtils.mkdir_p(File.join(dest_spec, 'contract-0.4.0'))
      %w[governance.json configuration.json delegation.json config-manifest.json].each do |name|
        src = File.join(spec_root, 'contract-0.4.0', name)
        FileUtils.cp(src, File.join(dest_spec, 'contract-0.4.0', name)) if File.file?(src)
      end
      FileUtils.cp(File.join(spec_root, 'contract-versions.json'), File.join(dest_spec, 'contract-versions.json'))

      gem_file = build_gem(pkg_dir, version)
      verify_gem_contents(gem_file, version)

      gem_home = File.join(tmp, 'gem-home')
      FileUtils.mkdir_p(gem_home)
      Gem::Installer.at(
        gem_file, install_dir: gem_home, ignore_dependencies: true, wrappers: false
      ).install

      consumer_script = File.join(tmp, 'installed_consumer.rb')
      File.write(consumer_script, consumer_source, encoding: 'UTF-8')
      env = {
        'GEM_HOME' => gem_home,
        'GEM_PATH' => gem_home,
        'RUBYOPT' => nil,
        'RUBYLIB' => nil
      }
      output = IO.popen(
        env, [RbConfig.ruby, consumer_script, gem_home],
        chdir: tmp, err: [:child, :out], &:read
      )
      status = $?
      unless status&.success?
        raise "installed gem Contract04 consumer failed (#{status}):\n#{output}"
      end
      unless output.include?('installed gem Contract04 suite passed')
        raise "installed gem consumer output incomplete:\n#{output}"
      end
      unless output.include?('ruby lifecycle OTLP tests passed')
        raise "installed gem lifecycle output incomplete:\n#{output}"
      end
    end
    puts 'ruby installed-gem Contract04 consumer passed'
  end

  def build_gem(pkg_dir, version)
    Dir.chdir(pkg_dir) do
      spec = Gem::Specification.load('praxo-core.gemspec')
      raise "gemspec version mismatch: #{spec.version}" unless spec.version.to_s == version

      built = Gem::Package.build(spec)
      path = File.join(pkg_dir, built)
      raise 'gem build did not produce gem file' unless File.file?(path)

      path
    end
  end

  def verify_gem_contents(gem_file, version)
    names = Gem::Package.new(gem_file).contents
    required = [
      'lib/praxo.rb', 'lib/praxo/contract04.rb', 'lib/praxo/contract04/config_assembly.rb',
      'lib/praxo/contract04/delegation_manager.rb', 'lib/praxo/contract04/governance.rb',
      'lib/praxo/lifecycle.rb', 'lib/praxo/lifecycle_runner.rb',
      'lib/praxo/agent_runtime_helpers.rb', 'lib/praxo/adapters/otel_lifecycle.rb',
      'lib/praxo/adapters/otel_lifecycle_payload.rb', 'lib/praxo/adapters/otel_propagation.rb',
      'lib/praxo/adapters/otel_legacy_projection_dedup.rb',
      'tests/lifecycle_otel_test.rb', 'tests/lifecycle_propagation_test.rb',
      "api/#{version}.txt", 'VERSION',
      'spec/contract-0.4.0/config-manifest.json', 'spec/contract-0.4.0/configuration.json',
      'spec/contract-0.4.0/delegation.json', 'spec/contract-0.4.0/governance.json',
      'spec/portable-config/v1.schema.json', 'spec/contract-versions.json'
    ]
    missing = required - names
    raise "built gem missing required entries: #{missing.inspect}" unless missing.empty?
  end

  def consumer_source
    <<~RUBY
      require 'praxo'
      gem_home = File.realpath(ARGV.fetch(0))
      spec = Gem.loaded_specs['praxo-core']
      raise 'praxo-core gem not activated' unless spec

      gem_dir = File.realpath(spec.full_gem_path)
      raise "loaded wrong gem directory: \#{gem_dir}" unless gem_dir.start_with?(gem_home + File::SEPARATOR)

      praxo_features = $LOADED_FEATURES.filter_map do |feature|
        next unless feature.end_with?('.rb')
        real = File.realpath(feature) rescue next
        next unless real.include?('/praxo')
        real
      end
      praxo_features.each do |real|
        raise "loaded praxo file outside isolated gem home: \#{real}" unless real.start_with?(gem_home + File::SEPARATOR)
      end
      raise 'no praxo features recorded' if praxo_features.empty?

      raise 'active SPEC_VERSION mismatch' unless Praxo::SPEC_VERSION == '0.5.0'
      raise 'Contract04 SPEC_VERSION mismatch' unless Praxo::Contract04::SPEC_VERSION == '0.4.0'

      require File.join(gem_dir, 'tests', 'contract04_suite')
      Contract04Suite.run
      require File.join(gem_dir, 'tests', 'lifecycle_otel_test')
      LifecycleOtelTests.run
      puts 'installed gem Contract04 suite passed'
    RUBY
  end
end
