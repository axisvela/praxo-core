project(
  'praxo-core',
  'c',
  version: '0.23.0',
  license: 'MIT',
  meson_version: '>=1.2.0',
)

pkgconfig = import('pkgconfig')
cc = meson.get_compiler('c')
public_inc = include_directories('include')
private_inc = include_directories('src')
m_dep = cc.find_library('m', required: false)

sources = files(
  'src/files.c',
  'src/json.c',
  'src/json_parse.c',
  'src/json_equals.c',
  'src/toolcall.c',
  'src/jsonschema.c',
  'src/pattern_parse.c',
  'src/pattern_match.c',
  'src/plugin.c',
  'src/plugin_process.c',
  'src/core.c',
  'src/core_context.c',
  'src/core_middleware.c',
  'src/openai.c',
  'src/anthropic.c',
  'src/gemini.c',
  'src/harmovela.c',
  'src/mcp.c',
  'src/otel.c',
  'src/retriever.c',
  'src/delegation.c',
  'src/vectors_core.c',
  'src/vectors_agent.c',
  'src/conformance.c',
  'src/correlation_json.c',
  'src/correlation_validation.c',
  'src/correlation_core.c',
  'src/correlation_ops.c',
  'src/correlation_propagation.c',
  'src/correlation_observation.c',
  'src/correlation_envelope.c',
  'src/correlation_mapping.c',
  'src/correlation_mapping_products.c',
  'src/correlation_mapping_records.c',
  'src/correlation_mapping_ontovela.c',
  'src/otel_lifecycle.c',
  'src/otel_lifecycle_payload.c',
  'src/otel_propagation.c',
)

libpraxo_core = static_library(
  'praxo_core',
  sources,
  include_directories: [public_inc, private_inc],
  dependencies: m_dep,
  install: true,
)

install_headers(
  'include/praxo.h',
  'include/praxo_core.h',
  'include/praxo_plugin_process.h',
  'include/praxo_correlation.h',
  'include/praxo_lifecycle.h',
  'include/praxo_otel_lifecycle.h',
)

praxo_core_dep = declare_dependency(
  link_with: libpraxo_core,
  include_directories: public_inc,
  dependencies: m_dep,
)

meson.override_dependency('praxo-core', praxo_core_dep)

pkgconfig.generate(
  libpraxo_core,
  name: 'praxo-core',
  description: 'Embeddable C agent runtime',
  version: meson.project_version(),
)
