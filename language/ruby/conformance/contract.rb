require 'json'

module Praxo
  module Conformance
    module_function

    def vectors(root)
      spec = File.join(root, 'spec')
      catalog = JSON.parse(File.read(File.join(spec, 'contract-versions.json')))
      raise 'unsupported contract catalog schema' unless catalog['schema'] == 1
      versions = catalog['versions']
      raise 'missing contract versions' unless versions.is_a?(Hash)
      active = File.read(File.join(spec, 'SPEC_VERSION')).strip
      selected = versions.select do |_, entry|
        entry.is_a?(Hash) && entry['status'] == 'active'
      end.keys
      raise 'contract catalog does not match SPEC_VERSION' unless selected == [active]
      entry = versions[Praxo::SPEC_VERSION]
      unless entry.is_a?(Hash) && %w[active supported].include?(entry['status'])
        raise 'SDK contract is not active or supported'
      end
      directory = entry['vectors']
      unless directory.is_a?(String) && !directory.empty?
        raise 'missing contract vector directory'
      end
      base = File.realpath(spec)
      path = File.realpath(File.join(base, directory))
      unless path == base || path.start_with?(base + File::SEPARATOR)
        raise 'invalid contract vector directory'
      end
      raise 'invalid contract vector directory' unless File.directory?(path)
      path
    end
  end
end
