Pod::Spec.new do |s|
  s.name             = "PraxoCore"
  s.version          = "0.23.0"
  s.summary          = "Embeddable MIT-licensed AI agent framework for Objective-C"
  s.description      = <<-DESC
Native Objective-C Core for PRAXO-CORE: tools, policy, events, memory,
context, middleware, checkpoints, JSON Schema, plugin manifests, and an agent loop.
Includes the C Core bridge sources used by the native 0.4.0 surface. The
Objective-C process-host wrapper (PraxoPluginProcess) is excluded from this pod.
                       DESC
  s.homepage         = "https://axisvela.github.io/praxo-core/"
  s.license          = { :type => "MIT", :file => "LICENSE" }
  s.author           = { "AxisVela" => "han.hhuiwen@gmail.com" }
  s.source           = {
    :git => "https://github.com/axisvela/praxo-core.git",
    :tag => "objc/v#{s.version}"
  }
  c_sources          = %w[
    files json json_parse json_equals toolcall jsonschema pattern_parse pattern_match
    plugin plugin_process core core_context core_middleware candidate candidate_errors
    execution openai anthropic gemini harmovela mcp otel retriever delegation
    kelivela vectors_core vectors_agent conformance portable_config
    portable_shared_validation portable_shared_config config04_parse config04_schema
    config04_semantics config04_validate config04_digest config04_lifetime
    config04_lease config04_preflight config04_runtime config04_assembly
    delegation04_input delegation04_ledger delegation04_node delegation04_manager
    correlation_json correlation_validation correlation_core correlation_ops
    correlation_propagation correlation_observation correlation_envelope
    correlation_mapping correlation_mapping_products correlation_mapping_records
    correlation_mapping_ontovela otel_lifecycle otel_lifecycle_payload otel_propagation
  ]
  s.source_files     = [
    "language/objc/src/Praxo*.{h,m}",
    "language/c/include/*.h",
    "language/c/src/*.h",
    "language/c/src/*.inc",
  ] + c_sources.map { |name| "language/c/src/#{name}.c" }
  s.exclude_files    = "language/objc/src/PraxoPluginProcess.{h,m}"
  s.public_header_files = "language/objc/src/Praxo*.h", "language/c/include/*.h"
  s.private_header_files = "language/objc/src/*Internal.h", "language/c/src/*.h"
  s.pod_target_xcconfig = {
    "HEADER_SEARCH_PATHS" => '$(inherited) "$(PODS_TARGET_SRCROOT)/language/c/include" "$(PODS_TARGET_SRCROOT)/language/c/src"',
    "GCC_C_LANGUAGE_STANDARD" => "c11"
  }
  s.libraries        = "m"
  s.requires_arc     = true
  s.frameworks       = "Foundation"
  s.ios.deployment_target = "13.0"
  s.osx.deployment_target = "10.15"
end
