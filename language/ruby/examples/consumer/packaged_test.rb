require 'rubygems'
require 'rubygems/package'
require 'rubygems/installer'
require 'tmpdir'
require 'fileutils'
require 'rbconfig'

ruby_root = File.expand_path('../..', __dir__)
consumer_root = File.expand_path(__dir__)
version = File.read(File.join(ruby_root, 'VERSION')).strip
consumer = File.join(consumer_root, 'packaged_consumer.rb')
starter = File.join(consumer_root, 'starter.rb')

Dir.mktmpdir('praxo-ruby-packaged-') do |temporary|
  gem_file = nil
  Dir.chdir(ruby_root) do
    spec = Gem::Specification.load('praxo-core.gemspec')
    raise 'gemspec version mismatch' unless spec.version.to_s == version
    built = Gem::Package.build(spec)
    gem_file = File.join(temporary, built)
    FileUtils.mv(File.join(ruby_root, built), gem_file)
  end
  gem_home = File.join(temporary, 'gem-home')
  FileUtils.mkdir_p(gem_home)
  Gem::Installer.at(
    gem_file, install_dir: gem_home, ignore_dependencies: true, wrappers: false
  ).install

  env = {
    'GEM_HOME' => gem_home,
    'GEM_PATH' => gem_home,
    'RUBYOPT' => nil,
    'RUBYLIB' => nil
  }
  output = IO.popen(
    env, [RbConfig.ruby, consumer, version, starter],
    chdir: temporary, err: [:child, :out], &:read
  )
  unless $?.success?
    raise "packaged consumer failed:\n#{output}"
  end
  unless output.include?('allow: recorded; effects=1') &&
         output.include?('deny: policy rejected; effects=0') &&
         output.include?('packaged consumer: allow and deny governance passed')
    raise "packaged consumer output incomplete:\n#{output}"
  end
  puts 'ruby packaged consumer passed'
end
