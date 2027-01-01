project(
  'praxo-cpp',
  'cpp',
  version: '0.26.0',
  license: 'MIT',
  meson_version: '>=1.2.0',
)

pkgconfig = import('pkgconfig')
public_inc = include_directories('include')

sources = files(
  'src/agent.cpp',
  'src/agent_run.cpp',
  'src/execution.cpp',
  'src/jsonschema.cpp',
  'src/middleware.cpp',
  'src/portable_pattern_parser.cpp',
  'src/portable_pattern_state.cpp',
  'src/portable_pattern_match.cpp',
  'src/plugin.cpp',
  'src/runtime.cpp',
  'src/sse.cpp',
  'src/toolcall.cpp',
  'src/harmovela.cpp',
  'src/contract04_parse.cpp',
  'src/contract04_validation.cpp',
  'src/contract04_schema.cpp',
  'src/contract04_governance.cpp',
  'src/contract04_config.cpp',
  'src/contract04_lifecycle.cpp',
  'src/contract04_ledger.cpp',
  'src/contract04_delegation.cpp',
  'src/contract04_delegation_agent.cpp',
  'src/correlation_json.cpp',
  'src/correlation_refs.cpp',
  'src/correlation_transitions.cpp',
  'src/correlation_propagation.cpp',
  'src/correlation_mapping.cpp',
  'src/correlation_mapping_records.cpp',
  'src/lifecycle.cpp',
  'src/otel_lifecycle.cpp',
  'src/otel_lifecycle_payload.cpp',
  'src/otel_lifecycle_propagation.cpp',
)

libpraxo_cpp = static_library(
  'praxo_cpp',
  sources,
  include_directories: public_inc,
  cpp_args: ['-std=c++20'],
  install: true,
)

install_subdir('include/praxo', install_dir: get_option('includedir'))

praxo_cpp_dep = declare_dependency(
  link_with: libpraxo_cpp,
  include_directories: public_inc,
)

meson.override_dependency('praxo-cpp', praxo_cpp_dep)

pkgconfig.generate(
  libpraxo_cpp,
  name: 'praxo-cpp',
  description: 'C++20 agent runtime',
  version: meson.project_version(),
)
