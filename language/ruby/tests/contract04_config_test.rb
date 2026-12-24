require 'tmpdir'
require_relative '../lib/praxo'
require_relative 'contract04_support'

module Contract04ConfigTests
  C04 = Praxo::Contract04

  module_function

  def run
    manifest_40_cases
    configuration_8_cases
    strict_numeric_and_limits
    schema_and_binding_guards
    legacy_version_isolation
    metadata_contract_binding
    puts 'ruby contract04 config tests passed'
  end

  def manifest_40_cases
    manifest = Contract04Support.read_json(File.join(Contract04Support.spec04_root, 'config-manifest.json'))
    Contract04Support.check(manifest['targetSpecVersion'] == '0.4.0', 'manifest target version')
    Contract04Support.check(manifest['cases'].length == 40, 'manifest has 40 cases')
    root = Contract04Support.proposal_root
    sources = Hash.new(0)

    manifest['cases'].each do |item|
      sources[item['source']] += 1
      file = File.join(root, item['file'])
      raw = File.binread(file).gsub('"contractVersion": "0.3.0"', '"contractVersion": "0.4.0"')
      allow_no_policy = item.fetch('hostAllowNoPolicy', false)
      diags = C04.validate_config(raw, host_allow_no_policy: allow_no_policy)
      pairs = diags.map { |d| [d.stage, d.code] }
      Contract04Support.check(diags.empty? == item['valid'],
                              "manifest #{item['file']} valid mismatch: #{pairs.inspect}")
      Array(item['expect']).each do |expected|
        pair = [expected['stage'], expected['code']]
        Contract04Support.check(pairs.include?(pair),
                                "manifest #{item['file']} missing #{pair.inspect} in #{pairs.inspect}")
      end

      created = nil
      report = nil
      error = nil
      begin
        created, report = C04.load_config(raw, full_host_for(raw), allow_no_policy: allow_no_policy)
      rescue C04::ConfigError => caught
        error = caught
      end

      if item['valid']
        Contract04Support.check(!created.nil? && error.nil? && diags.empty?,
                                "valid 0.4.0 native assembly failed: #{item['file']} #{error&.diagnostics&.map(&:code)}")
        Contract04Support.check(report.revision == Digest::SHA256.hexdigest(raw), 'report sha256 revision')
        Contract04Support.check(report.release == [], 'initial release clean')
        Contract04Support.check(report.release == [], 'repeated release clean')
      else
        Contract04Support.check(created.nil? && !error.nil?, "invalid manifest assembled: #{item['file']}")
        actual = error.diagnostics.map { |d| [d.stage, d.code] }
        Array(item['expect']).each do |expected|
          Contract04Support.check(actual.include?([expected['stage'], expected['code']]),
                                  "native assembly missing #{expected.inspect} for #{item['file']}: #{actual.inspect}")
        end
      end
    end
    Contract04Support.check(sources == {
                              'fixtures/manifest.json' => 32,
                              'fixtures/mcp-manifest.json' => 6,
                              'strict-numeric/manifest.json' => 2
                            }, "source coverage mismatch: #{sources.inspect}")

    manifest['cases'].each do |item|
      next if item['valid']

      raw = File.binread(File.join(root, item['file'])).gsub('"contractVersion": "0.3.0"', '"contractVersion": "0.4.0"')
      error = Contract04Support.capture_error(C04::ConfigError) do
        C04.load_config(raw, full_host_for(raw), allow_no_policy: item.fetch('hostAllowNoPolicy', false))
      end
      Array(item['expect']).each do |expected|
        found = error.diagnostics.any? { |d| d.stage == expected['stage'] && d.code == expected['code'] }
        Contract04Support.check(found, "raised diagnostics missing #{expected.inspect} for #{item['file']}")
      end
    end

    dir_diags = Contract04Support.timeout_after(5) do
      C04.validate_config_file(File.join(root, 'parse/invalid-utf8.json'))
    end
    Contract04Support.check(dir_diags.first&.code == 'CONFIG_JSON_INVALID_UTF8', 'validate_file utf8 code')
  end

  def full_host_for(raw)
    document = begin
      JSON.parse(raw)
    rescue JSON::ParserError
      {}
    end
    document = {} unless document.is_a?(Hash)
    agent = document['agent']
    agent = {} unless agent.is_a?(Hash)
    requirements = Array(agent['requirements']).select { |r| r.is_a?(String) }
    capabilities = requirements.include?('final-tool-reauthorization') ? requirements : (requirements + ['final-tool-reauthorization']).uniq

    tools_map = {}
    Array(agent['tools']).each do |item|
      next unless item.is_a?(Hash) && item['name'].is_a?(String)

      tools_map[item['binding']] = Praxo::Agent::FuncTool.new(item['name'], item['name'], ->(args) { args })
    end
    policy_bindings = []
    policy_spec = agent.dig('governance', 'policy')
    policy_bindings << policy_spec['binding'] if policy_spec.is_a?(Hash) && policy_spec['binding'].is_a?(String)
    policy_bindings << 'policy.catalog-read.v1' << 'policy.read.v1'

    installer_log = []
    installer = Contract04Support::FakeInstaller.new(installer_log)

    base = C04::Bindings.new(
      model: ->(_adapter, _name) { model_object('done') },
      tool: lambda { |name, binding|
        tool = tools_map[binding] || tools_map.values.find { |t| t.name == name }
        raise ArgumentError, "missing tool #{name}" unless tool

        tool
      },
      policy: ->(_binding) { ->(_action) { Praxo::Models.decision(allowed: true) } },
      capabilities: capabilities,
      extension_installer: installer
    )
    servers = {}
    Array(document['mcpServers']).each do |server|
      next unless server.is_a?(Hash) && server['binding'].is_a?(String)

      servers[server['binding']] = C04::MCPServerBinding.new(
        server['id'], server['binding'], Array(server['capabilities'])
      )
    end
    base.mcp_servers = servers
    base
  end

  def model_object(text)
    Object.new.tap do |object|
      object.define_singleton_method(:generate) { |_request| Contract04Support.text_response(text) }
    end
  end

  def configuration_8_cases
    fixture = Contract04Support.read_json(File.join(Contract04Support.spec04_root, 'configuration.json'))
    Contract04Support.check(fixture['cases'].length == 8, '8 configuration scenarios')
    fixture['cases'].each do |case_spec|
      outcome = C04::ConfigScenarios.evaluate(fixture, case_spec)
      Contract04Support.check(outcome.result == case_spec['expect'],
                              "configuration #{case_spec['id']} got #{outcome.result.inspect} want #{case_spec['expect'].inspect}")
      if outcome.accepted?
        Contract04Support.check(outcome.stats['model_calls'] == 0, 'model called before run')
        result = outcome.run(case_spec['id'])
        Contract04Support.check(result.output == 'configured', "accepted config run output #{result.output.inspect}")
        Contract04Support.check(outcome.stats['model_calls'] == 1, 'accepted config model calls')
        Contract04Support.check(outcome.report.release == [], 'accepted report release')
      else
        Contract04Support.check(outcome.created.nil?, 'rejected scenario produced agent')
        Contract04Support.check(outcome.stats['model_calls'] == 0 && outcome.stats['factories'] == 0,
                                "rejected scenario resolved model: #{outcome.stats.inspect}")
      end
    end

    fixture['cases'].select { |c| c['expect']['decision'] == 'accepted' }.each do |case_spec|
      outcome = C04::ConfigScenarios.evaluate(fixture, case_spec)
      Contract04Support.check(outcome.report.release == [], 'repeat release clean')
    end
  end

  def strict_numeric_and_limits
    root = Contract04Support.proposal_root
    strict = Contract04Support.read_json(File.join(root, 'strict-numeric/manifest.json'))
    strict['cases'].each do |item|
      raw = File.binread(File.join(root, item['file'])).gsub('"contractVersion": "0.3.0"', '"contractVersion": "0.4.0"')
      factory_calls = 0
      host = C04::Bindings.new(model: ->(_a, _m) { factory_calls += 1; model_object('done') })
      error = Contract04Support.capture_error(C04::ConfigError) do
        C04.load_config(raw, host, allow_no_policy: item['allowNoPolicy'])
      end
      Contract04Support.check(factory_calls.zero?, 'non-finite rejected after binding resolution')
      Array(item['expect']).each do |expected|
        Contract04Support.check(error.diagnostics.any? { |d| d.stage == expected['stage'] && d.code == expected['code'] },
                                "strict numeric code mismatch: #{error.diagnostics.map(&:code)}")
      end
    end

    base_doc = JSON.parse(File.read(File.join(root, 'example.catalog-read.json')))
    base_doc['contractVersion'] = '0.4.0'
    %w[NaN Infinity -Infinity 1e999 -1e999].each do |token|
      doc = Contract04Support.deep_copy(base_doc)
      doc['extensions'] = [{ 'id' => 'example.numeric.v1', 'required' => false, 'config' => { 'values' => [1, 2] } }]
      raw2 = JSON.generate(doc).sub('"values":[1,2]', "\"values\":[#{token}]")
      diags = C04.validate_config(raw2)
      Contract04Support.check(diags.any? { |d| d.stage == 'parse' && d.code == 'CONFIG_JSON_INVALID' },
                              "expected parse CONFIG_JSON_INVALID for #{token}, got #{diags.map(&:code)}")
      error = Contract04Support.capture_error(C04::ConfigError) { C04.load_config(raw2, full_host_for(JSON.generate(base_doc))) }
      Contract04Support.check(error.diagnostics.first.code == 'CONFIG_JSON_INVALID', 'assembly non-finite code')
    end

    dup_cases = {
      '{"a":1,"a":2}' => 'CONFIG_JSON_DUPLICATE_KEY',
      '{"agent":{"model":1,"model":2}}' => 'CONFIG_JSON_DUPLICATE_KEY',
      '{"a":[1,{"b":1,"b":2}]}' => 'CONFIG_JSON_DUPLICATE_KEY',
      '{"a":1} {"b":2}' => 'CONFIG_JSON_TRAILING',
      '[1,2]' => 'CONFIG_JSON_NOT_OBJECT',
      '"text"' => 'CONFIG_JSON_NOT_OBJECT',
      '{"a":01}' => 'CONFIG_JSON_INVALID',
      '{"a":+1}' => 'CONFIG_JSON_INVALID',
      '{"a":.5}' => 'CONFIG_JSON_INVALID',
      '{"a":1.}' => 'CONFIG_JSON_INVALID',
      '{"a":0x10}' => 'CONFIG_JSON_INVALID'
    }
    dup_cases.each do |text, code|
      diags = C04.validate_config(text)
      Contract04Support.check(diags.length == 1 && diags.first.stage == 'parse' && diags.first.code == code,
                              "strict parse #{text.inspect} got #{diags.map(&:code).inspect} want #{code}")
    end

    oversized = ' ' * ((1 << 20) + 1)
    Contract04Support.check(C04.validate_config(oversized).first.code == 'CONFIG_JSON_TOO_LARGE', 'max input bytes')
    invalid_utf8 = (+"{\"a\":\"\xFF\"}").force_encoding(Encoding::UTF_8)
    Contract04Support.check(C04.validate_config(invalid_utf8).first.code == 'CONFIG_JSON_INVALID_UTF8', 'invalid utf8 code')
    bad_ctrl = (+"{\"a\":\"\x01\"}").force_encoding(Encoding::UTF_8)
    Contract04Support.check(C04.validate_config(bad_ctrl).first.code == 'CONFIG_JSON_INVALID', 'unescaped control char')
    surrogate = '{"a":"\\ud800"}'
    Contract04Support.check(C04.validate_config(surrogate).first.code == 'CONFIG_JSON_INVALID', 'lone surrogate rejected')
    pair = '{"a":"\\ud83d\\ude00"}'
    Contract04Support.check(C04::StrictJson.load_document_bytes(pair)['a'] == "\u{1F600}", 'surrogate pair decoded')

    %w[timeoutMs maxSteps].each do |field|
      [true, false, 1.0, 2.5, -1, 0, 2_147_483_648, '5', nil].each do |bad|
        doc = deep_doc_with(field, bad, base_doc)
        diags = C04.validate_config(JSON.generate(doc))
        Contract04Support.check(diags.any? { |d| d.code == 'CONFIG_SCHEMA_INVALID' },
                                "#{field}=#{bad.inspect} should fail schema")
      end
      [1, 2_147_483_647].each do |good|
        doc = deep_doc_with(field, good, base_doc)
        diags = C04.validate_config(JSON.generate(doc))
        Contract04Support.check(diags.empty?, "#{field}=#{good} valid integer rejected: #{diags.map(&:code)}")
      end
    end
  end

  def deep_doc_with(field, value, base_doc)
    doc = Contract04Support.deep_copy(base_doc)
    if field == 'timeoutMs'
      doc['agent']['model']['timeoutMs'] = value
    else
      doc['agent']['limits'] ||= {}
      doc['agent']['limits']['maxSteps'] = value
    end
    doc
  end

  def schema_and_binding_guards
    doc = JSON.parse(File.read(File.join(Contract04Support.proposal_root, 'valid/with-mcp-servers.json')))
    doc['contractVersion'] = '0.4.0'
    doc['mcpServers'][0]['id'] = 'catalog.v1'
    Contract04Support.check(C04.validate_config(JSON.generate(doc)).empty?, 'MCP id catalog.v1 schema valid')

    doc['extensions'] = [{ 'id' => 'catalog.v1' }]
    diags = C04.validate_config(JSON.generate(doc))
    Contract04Support.check(diags.any? { |d| d.stage == 'schema' && d.code == 'CONFIG_SCHEMA_INVALID' },
                            'extension id grammar widened')

    doc = JSON.parse(File.read(File.join(Contract04Support.proposal_root, 'example.catalog-read.json')))
    doc['contractVersion'] = '0.4.0'
    doc['mcpServers'] = [{
      'id' => 'catalog.v1', 'transport' => 'host-bound', 'binding' => 'mcp.catalog.v1', 'capabilities' => ['tools.list']
    }]
    server_bad = C04::MCPServerBinding.new('catalog.v1', 'mcp.other.v1', [])
    host = full_host_for(JSON.generate(doc))
    host.mcp_servers = { 'mcp.catalog.v1' => server_bad }
    error = Contract04Support.capture_error(C04::ConfigError) { C04.load_config(JSON.generate(doc), host) }
    Contract04Support.check(error.diagnostics.first.code == 'CONFIG_BINDING_UNRESOLVED', 'mcp binding mismatch code')

    optional_doc = Contract04Support.deep_copy(doc)
    optional_doc['mcpServers'][0]['required'] = false
    [nil, C04::MCPServerBinding.new('catalog.v1', 'mcp.catalog.v1', [])].each do |present|
      factories = []
      mcp_host = full_host_for(JSON.generate(optional_doc))
      mcp_host.model_proc = ->(_a, _m) { factories << 'model'; model_object('done') }
      mcp_host.mcp_servers = { 'mcp.catalog.v1' => present }
      err = Contract04Support.capture_error(C04::ConfigError) do
        C04.load_config(JSON.generate(optional_doc), mcp_host)
      end
      Contract04Support.check(err.diagnostics.first.code == 'CONFIG_BINDING_UNRESOLVED',
                              'optional present mismatch/nil must deny, not skip')
      Contract04Support.check(factories.empty?, 'optional present mismatch resolved model factory')
    end

    ceiling_doc = Contract04Support.deep_copy(doc)
    ceiling_doc['mcpServers'] = []
    ceiling_doc['agent']['limits'] = { 'maxSteps' => 8 }
    err = Contract04Support.capture_error(C04::ConfigError) do
      C04.load_config(JSON.generate(ceiling_doc), full_host_for(JSON.generate(ceiling_doc)), max_steps_ceiling: 4)
    end
    Contract04Support.check(err.diagnostics.first.code == 'CONFIG_LIMIT_EXCEEDS_CEILING', 'max steps ceiling code')

    no_policy = deep_doc_with('maxSteps', 2, ceiling_doc)
    no_policy['agent']['governance']['policy'] = { 'mode' => 'none' }
    raw_no_policy = JSON.generate(no_policy)
    denied_diags = C04.validate_config(raw_no_policy, host_allow_no_policy: false)
    Contract04Support.check(denied_diags.any? { |d| d.code == 'CONFIG_POLICY_NOT_PERMITTED' }, 'no policy denied by default')
    allowed_created, report = C04.load_config(raw_no_policy, full_host_for(raw_no_policy), allow_no_policy: true)
    Contract04Support.check(!allowed_created.nil?, 'no policy accepted with host opt-in')
    report.release
  end

  def legacy_version_isolation
    Contract04Support.check(Praxo::PortableConfig::SUPPORTED_CONTRACT == '0.3.0', 'legacy supported contract constant')
    old_path = File.join(Contract04Support.proposal_root, 'example.catalog-read.json')
    old_raw = File.binread(old_path)
    host = full_host_for(old_raw)
    base_bindings = legacy_base(host)
    legacy_options, _ = Praxo::PortableConfig.load(old_raw, base_bindings)
    Contract04Support.check(!legacy_options.nil?, 'legacy 0.3.0 loader still accepts 0.3.0 fixture')

    old_err = Contract04Support.capture_error(Praxo::PortableConfig::ConfigError) do
      Praxo::PortableConfig.load(old_raw.gsub('0.3.0', '0.4.0'), base_bindings)
    end
    Contract04Support.check(old_err.diagnostics.first.code == 'CONFIG_CONTRACT_UNSUPPORTED',
                            'legacy loader must reject 0.4.0 doc')

    candidate_err = Contract04Support.capture_error(C04::ConfigError) do
      C04.load_config(old_raw, host)
    end
    Contract04Support.check(candidate_err.diagnostics.first.code == 'CONFIG_CONTRACT_UNSUPPORTED',
                            '0.4.0 loader must reject legacy 0.3.0 doc')

    fixture = Contract04Support.read_json(File.join(Contract04Support.spec04_root, 'configuration.json'))
    old_case = fixture['cases'].find { |c| c['id'] == 'config.old-artifact-cannot-claim-new-contract' }
    outcome = C04::ConfigScenarios.evaluate(fixture, old_case)
    Contract04Support.check(outcome.result == { 'decision' => 'contract-denied', 'skipped' => [] },
                            'old artifact scenario exact result')
  end

  def legacy_base(host)
    Object.new.tap do |obj|
      obj.define_singleton_method(:model) { |_a, _m| host.model('a', 'm') }
      obj.define_singleton_method(:tool) { |name, _b| host.tool(name, 'tool.catalog-lookup.v1') }
      obj.define_singleton_method(:policy) { |_b| ->(_action) { Praxo::Models.decision(allowed: true) } }
      obj.define_singleton_method(:supports_capability?) { |_id| true }
      obj.define_singleton_method(:supports_extension?) { |_id| false }
      obj.define_singleton_method(:mcp_server) { |binding| host.mcp_servers[binding] }
    end
  end

  def metadata_contract_binding
    Contract04Support.check(Praxo::SPEC_VERSION == '0.4.0', 'active Praxo SPEC_VERSION')
    Contract04Support.check(C04::SPEC_VERSION == '0.4.0', 'Contract04 SPEC_VERSION')
    spec_root = Contract04Support.spec_root
    catalog = Contract04Support.read_json(File.join(spec_root, 'contract-versions.json'))
    Contract04Support.check(catalog['versions']['0.4.0']['vectors'] == 'vectors', '0.4.0 catalog vectors')
    Contract04Support.check(catalog['versions']['0.4.0']['execution'] == 'execution', '0.4.0 catalog execution')
    Contract04Support.check(catalog['versions']['0.4.0']['wire'] == 'wire', '0.4.0 catalog wire')

    errors_path = File.join(spec_root, 'execution/errors.json')
    if File.file?(errors_path)
      catalog_errors = Contract04Support.read_json(errors_path)
      Contract04Support.check(catalog_errors['baseSpecVersion'] == '0.4.0', 'execution baseSpecVersion active')
      codes = catalog_errors['codes'].map { |entry| entry['code'] }
      Contract04Support.check(!codes.include?('CONFIG_CLEANUP_FAILED') && !codes.include?('CONFIG_CLEANUP_INCOMPLETE'),
                              'cleanup diagnostics must never be wire execution codes')
    end
  end
end
