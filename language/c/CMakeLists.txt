cmake_minimum_required(VERSION 3.20)
project(praxo_core C)

set(CMAKE_C_STANDARD 11)
set(CMAKE_C_STANDARD_REQUIRED ON)
if(CMAKE_C_COMPILER_ID STREQUAL "MSVC")
    add_compile_options($<$<COMPILE_LANGUAGE:C>:/utf-8> $<$<COMPILE_LANGUAGE:C>:/experimental:c11atomics>)
endif()

include(CTest)
include(GNUInstallDirs)
include(CMakePackageConfigHelpers)

add_library(praxo_core STATIC
    src/files.c
    src/json.c
    src/json_parse.c
    src/json_equals.c
    src/toolcall.c
    src/jsonschema.c
    src/pattern_parse.c
    src/pattern_match.c
    src/plugin.c
    src/plugin_process.c
    src/core.c
    src/core_context.c
    src/core_middleware.c
    src/candidate.c
    src/candidate_errors.c
    src/execution.c
    src/openai.c
    src/anthropic.c
    src/gemini.c
    src/harmovela.c
    src/mcp.c
    src/otel.c
    src/retriever.c
    src/delegation.c
    src/kelivela.c
    src/vectors_core.c
    src/vectors_agent.c
    src/conformance.c
    src/portable_config.c
    src/portable_shared_validation.c
    src/portable_shared_config.c
    src/config04_parse.c
    src/config04_schema.c
    src/config04_semantics.c
    src/config04_validate.c
    src/config04_digest.c
    src/config04_lifetime.c
    src/config04_lease.c
    src/config04_preflight.c
    src/config04_runtime.c
    src/config04_assembly.c
    src/delegation04_input.c
    src/delegation04_ledger.c
    src/delegation04_node.c
    src/delegation04_manager.c
    src/correlation_json.c
    src/correlation_validation.c
    src/correlation_core.c
    src/correlation_ops.c
    src/correlation_propagation.c
    src/correlation_observation.c
    src/correlation_envelope.c
    src/correlation_mapping.c
    src/correlation_mapping_products.c
    src/correlation_mapping_records.c
    src/correlation_mapping_ontovela.c
    src/otel_lifecycle.c
    src/otel_lifecycle_payload.c
    src/otel_propagation.c
)
target_include_directories(praxo_core PUBLIC
    $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/include>
    $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/src>
    $<INSTALL_INTERFACE:${CMAKE_INSTALL_INCLUDEDIR}>)
if(NOT WIN32)
    target_link_libraries(praxo_core PUBLIC m)
else()
    target_link_libraries(praxo_core PUBLIC bcrypt)
endif()
install(TARGETS praxo_core
    EXPORT praxo-core-targets
    ARCHIVE DESTINATION ${CMAKE_INSTALL_LIBDIR}
    LIBRARY DESTINATION ${CMAKE_INSTALL_LIBDIR}
    RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})
install(FILES include/praxo.h include/praxo_core.h include/praxo_execution.h
    include/praxo_plugin_process.h include/praxo_config04.h
    include/praxo_delegation04.h include/praxo_correlation.h
    include/praxo_lifecycle.h include/praxo_otel_lifecycle.h
    DESTINATION ${CMAKE_INSTALL_INCLUDEDIR})
install(EXPORT praxo-core-targets
    FILE praxo-core-targets.cmake
    NAMESPACE praxo::
    DESTINATION ${CMAKE_INSTALL_LIBDIR}/cmake/praxo-core)
configure_package_config_file(
    cmake/praxo-core-config.cmake.in
    ${CMAKE_CURRENT_BINARY_DIR}/praxo-core-config.cmake
    INSTALL_DESTINATION ${CMAKE_INSTALL_LIBDIR}/cmake/praxo-core)
write_basic_package_version_file(
    ${CMAKE_CURRENT_BINARY_DIR}/praxo-core-config-version.cmake
    VERSION 0.31.0
    COMPATIBILITY SameMajorVersion)
install(FILES
    ${CMAKE_CURRENT_BINARY_DIR}/praxo-core-config.cmake
    ${CMAKE_CURRENT_BINARY_DIR}/praxo-core-config-version.cmake
    DESTINATION ${CMAKE_INSTALL_LIBDIR}/cmake/praxo-core)

if(BUILD_TESTING)

add_executable(praxo-conformance src/main.c)
target_link_libraries(praxo-conformance PRIVATE praxo_core)

add_executable(praxo-c-hitl-example examples/hitl/main.c)
target_link_libraries(praxo-c-hitl-example PRIVATE praxo_core)

add_executable(praxo-c-session-checkpoint-example
    examples/session-checkpoint/main.c)
target_link_libraries(praxo-c-session-checkpoint-example PRIVATE praxo_core)

add_executable(praxo-c-consumer-example examples/consumer/main.c)
target_link_libraries(praxo-c-consumer-example PRIVATE praxo_core)

add_executable(praxo-c-live-model-example examples/live-model/main.c)
target_link_libraries(praxo-c-live-model-example PRIVATE praxo_core)

add_executable(praxo-c-tests tests/test_core.c)
target_link_libraries(praxo-c-tests PRIVATE praxo_core)

add_executable(praxo-c-json-bounds-tests tests/test_json_bounds.c)
target_link_libraries(praxo-c-json-bounds-tests PRIVATE praxo_core)

add_executable(praxo-c-core-tests tests/test_core_api.c)
target_link_libraries(praxo-c-core-tests PRIVATE praxo_core)

add_executable(praxo-c-candidate-tests tests/test_candidate.c
    tests/test_candidate_governance.c)
target_link_libraries(praxo-c-candidate-tests PRIVATE praxo_core)

add_executable(praxo-c-candidate-classification-tests
    tests/test_candidate_classification.c)
target_link_libraries(praxo-c-candidate-classification-tests PRIVATE praxo_core)

add_executable(praxo-c-portable-config-tests tests/test_portable_config.c)
target_link_libraries(praxo-c-portable-config-tests PRIVATE praxo_core)

add_executable(praxo-c-portable-shared-tests tests/test_portable_shared.c)
target_link_libraries(praxo-c-portable-shared-tests PRIVATE praxo_core)

add_executable(praxo-c-config04-tests tests/test_config04.c)
target_link_libraries(praxo-c-config04-tests PRIVATE praxo_core)

add_executable(praxo-c-config04-parser-tests tests/test_config04_parser.c)
target_link_libraries(praxo-c-config04-parser-tests PRIVATE praxo_core)

add_executable(praxo-c-config04-lifecycle-tests
    tests/test_config04_lifecycle.c)
target_link_libraries(praxo-c-config04-lifecycle-tests PRIVATE praxo_core)

add_executable(praxo-c-config04-lifecycle-cleanup-tests
    tests/test_config04_lifecycle_cleanup.c)
target_link_libraries(praxo-c-config04-lifecycle-cleanup-tests PRIVATE praxo_core)

add_executable(praxo-c-delegation04-tests tests/test_delegation04.c)
target_link_libraries(praxo-c-delegation04-tests PRIVATE praxo_core)

add_executable(praxo-c-delegation04-agent-tests
    tests/test_delegation04_agent.c)
target_link_libraries(praxo-c-delegation04-agent-tests PRIVATE praxo_core)

add_executable(praxo-c-governance-v1-tests tests/test_governance_v1.c)
target_link_libraries(praxo-c-governance-v1-tests PRIVATE praxo_core)

add_executable(praxo-c-execution-contract-tests
    tests/test_execution_contract.c)
target_link_libraries(praxo-c-execution-contract-tests PRIVATE praxo_core)

add_executable(praxo-c-adapter-tests tests/test_vector_adapters.c)
target_link_libraries(praxo-c-adapter-tests PRIVATE praxo_core)

add_executable(praxo-c-openai-tests tests/test_openai.c)
target_link_libraries(praxo-c-openai-tests PRIVATE praxo_core)

add_executable(praxo-c-anthropic-tests tests/test_anthropic.c)
target_link_libraries(praxo-c-anthropic-tests PRIVATE praxo_core)

add_executable(praxo-c-gemini-tests tests/test_gemini.c)
target_link_libraries(praxo-c-gemini-tests PRIVATE praxo_core)

add_executable(praxo-c-plugin-process-tests tests/test_plugin_process.c)
target_link_libraries(praxo-c-plugin-process-tests PRIVATE praxo_core)

add_executable(praxo-c-harmovela-tests tests/test_harmovela.c)
target_link_libraries(praxo-c-harmovela-tests PRIVATE praxo_core)

add_executable(praxo-c-mcp-tests tests/test_mcp.c)
target_link_libraries(praxo-c-mcp-tests PRIVATE praxo_core)
add_executable(praxo-c-otel-tests tests/test_otel.c)
target_link_libraries(praxo-c-otel-tests PRIVATE praxo_core)
add_executable(praxo-c-retriever-tests tests/test_retriever.c)
target_link_libraries(praxo-c-retriever-tests PRIVATE praxo_core)
add_executable(praxo-c-delegation-tests tests/test_delegation.c)
target_link_libraries(praxo-c-delegation-tests PRIVATE praxo_core)
add_executable(praxo-c-delegation-governance-tests
    tests/test_delegation_governance.c)
target_link_libraries(praxo-c-delegation-governance-tests PRIVATE praxo_core)

add_executable(praxo-c-representative-chain-tests
    tests/test_representative_chain.c)
target_link_libraries(praxo-c-representative-chain-tests PRIVATE praxo_core)

add_executable(praxo-c-kelivela-tests tests/test_kelivela.c)
target_link_libraries(praxo-c-kelivela-tests PRIVATE praxo_core)

add_executable(praxo-c-correlation05-tests tests/test_correlation05.c
    tests/correlation05_cor_a.c tests/correlation05_cor_b.c
    tests/correlation05_cor_common.c)
target_link_libraries(praxo-c-correlation05-tests PRIVATE praxo_core)

add_executable(praxo-c-lifecycle-otel-tests tests/test_lifecycle_otel.c)
target_link_libraries(praxo-c-lifecycle-otel-tests PRIVATE praxo_core)

add_executable(praxo-c-device-diagnostics-tutorial
    Tutorial/device-diagnostics/main.c)
target_link_libraries(praxo-c-device-diagnostics-tutorial PRIVATE praxo_core)

if(MSVC)
    target_compile_options(praxo-c-tests PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-json-bounds-tests PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-core-tests PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-candidate-tests PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-candidate-classification-tests PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-execution-contract-tests PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-adapter-tests PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-openai-tests PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-anthropic-tests PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-gemini-tests PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-plugin-process-tests PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-harmovela-tests PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-mcp-tests PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-otel-tests PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-retriever-tests PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-delegation-tests PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-delegation-governance-tests PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-representative-chain-tests PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-kelivela-tests PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-correlation05-tests PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-lifecycle-otel-tests PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-portable-config-tests PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-portable-shared-tests PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-config04-tests PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-config04-parser-tests PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-config04-lifecycle-tests PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-config04-lifecycle-cleanup-tests
        PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-delegation04-tests PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-delegation04-agent-tests PRIVATE /UNDEBUG)
    target_compile_options(praxo-c-governance-v1-tests PRIVATE /UNDEBUG)
else()
    target_compile_options(praxo-c-tests PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-json-bounds-tests PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-core-tests PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-candidate-tests PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-candidate-classification-tests PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-execution-contract-tests PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-adapter-tests PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-openai-tests PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-anthropic-tests PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-gemini-tests PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-plugin-process-tests PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-harmovela-tests PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-mcp-tests PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-otel-tests PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-retriever-tests PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-delegation-tests PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-delegation-governance-tests PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-representative-chain-tests PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-kelivela-tests PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-correlation05-tests PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-lifecycle-otel-tests PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-portable-config-tests PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-portable-shared-tests PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-config04-tests PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-config04-parser-tests PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-config04-lifecycle-tests PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-config04-lifecycle-cleanup-tests
        PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-delegation04-tests PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-delegation04-agent-tests PRIVATE -UNDEBUG)
    target_compile_options(praxo-c-governance-v1-tests PRIVATE -UNDEBUG)
endif()

add_test(NAME praxo-conformance COMMAND praxo-conformance)
add_test(NAME praxo-c-tests COMMAND praxo-c-tests)
add_test(NAME praxo-c-json-bounds-tests COMMAND praxo-c-json-bounds-tests)
add_test(NAME praxo-c-core-tests COMMAND praxo-c-core-tests)
add_test(NAME praxo-c-candidate-tests COMMAND praxo-c-candidate-tests)
add_test(NAME praxo-c-candidate-classification-tests
    COMMAND praxo-c-candidate-classification-tests)
add_test(NAME praxo-c-portable-config-tests
    COMMAND praxo-c-portable-config-tests)
add_test(NAME praxo-c-portable-shared-tests
    COMMAND praxo-c-portable-shared-tests)
add_test(NAME praxo-c-config04-tests COMMAND praxo-c-config04-tests)
add_test(NAME praxo-c-config04-parser-tests
    COMMAND praxo-c-config04-parser-tests)
add_test(NAME praxo-c-config04-lifecycle-tests
    COMMAND praxo-c-config04-lifecycle-tests)
add_test(NAME praxo-c-config04-lifecycle-cleanup-tests
    COMMAND praxo-c-config04-lifecycle-cleanup-tests)
add_test(NAME praxo-c-delegation04-tests COMMAND praxo-c-delegation04-tests)
add_test(NAME praxo-c-delegation04-agent-tests
    COMMAND praxo-c-delegation04-agent-tests)
add_test(NAME praxo-c-governance-v1-tests
    COMMAND praxo-c-governance-v1-tests)
add_test(NAME praxo-c-exec-01-effective-call-history
    COMMAND praxo-c-execution-contract-tests exec-01)
add_test(NAME praxo-c-exec-02-model-middleware
    COMMAND praxo-c-execution-contract-tests exec-02)
add_test(NAME praxo-c-exec-03-batch-outcomes
    COMMAND praxo-c-execution-contract-tests exec-03)
add_test(NAME praxo-c-exec-04-cancel-terminal
    COMMAND praxo-c-execution-contract-tests exec-04)
add_test(NAME praxo-c-exec-05-primary-error
    COMMAND praxo-c-execution-contract-tests exec-05)
add_test(NAME praxo-c-exec-06-completion-delivery
    COMMAND praxo-c-execution-contract-tests exec-06)
add_test(NAME praxo-c-err-03-outcome-effects
    COMMAND praxo-c-execution-contract-tests err-03)
add_test(NAME praxo-c-obs-01-metric-labels
    COMMAND praxo-c-execution-contract-tests obs-01)
add_test(NAME praxo-c-runtime-deadline-success
    COMMAND praxo-c-execution-contract-tests runtime-deadline-success)
add_test(NAME praxo-c-runtime-deadline-expiry
    COMMAND praxo-c-execution-contract-tests runtime-deadline-expiry)
add_test(NAME praxo-c-runtime-cancellation
    COMMAND praxo-c-execution-contract-tests runtime-cancellation)
add_test(NAME praxo-c-runtime-secondary
    COMMAND praxo-c-execution-contract-tests runtime-secondary)
add_test(NAME praxo-c-runtime-outcome
    COMMAND praxo-c-execution-contract-tests runtime-outcome)
add_test(NAME praxo-c-runtime-candidate
    COMMAND praxo-c-execution-contract-tests runtime-candidate)
add_test(NAME praxo-c-adapter-tests COMMAND praxo-c-adapter-tests)
add_test(NAME praxo-c-openai-tests COMMAND praxo-c-openai-tests)
add_test(NAME praxo-c-anthropic-tests COMMAND praxo-c-anthropic-tests)
add_test(NAME praxo-c-gemini-tests COMMAND praxo-c-gemini-tests)
add_test(NAME praxo-c-plugin-process-tests COMMAND praxo-c-plugin-process-tests)
add_test(NAME praxo-c-harmovela-tests COMMAND praxo-c-harmovela-tests)
add_test(NAME praxo-c-mcp-tests COMMAND praxo-c-mcp-tests)
add_test(NAME praxo-c-otel-tests COMMAND praxo-c-otel-tests)
add_test(NAME praxo-c-retriever-tests COMMAND praxo-c-retriever-tests)
add_test(NAME praxo-c-delegation-tests COMMAND praxo-c-delegation-tests)
add_test(NAME praxo-c-delegation-governance-tests
    COMMAND praxo-c-delegation-governance-tests)
add_test(NAME praxo-c-representative-chain-tests
    COMMAND praxo-c-representative-chain-tests)
add_test(NAME praxo-c-kelivela-tests COMMAND praxo-c-kelivela-tests)
add_test(NAME praxo-c-correlation05-tests
    COMMAND praxo-c-correlation05-tests)
add_test(NAME praxo-c-lifecycle-otel-tests
    COMMAND praxo-c-lifecycle-otel-tests)
add_test(NAME praxo-c-device-diagnostics-tutorial
    COMMAND praxo-c-device-diagnostics-tutorial --test)

if(BUILD_TESTING)
    find_package(Python3 3.10 REQUIRED COMPONENTS Interpreter)
    set_tests_properties(praxo-c-plugin-process-tests PROPERTIES
        ENVIRONMENT "PYTHON=${Python3_EXECUTABLE}"
        WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/../.."
        TIMEOUT 30)
    include(cmake/ApiCompiler.cmake)
    praxo_api_compiler_args(PRAXO_API_COMPILER_ARGS "${CMAKE_C_COMPILER_ID}"
        "${CMAKE_C_COMPILER_FRONTEND_VARIANT}" "${CMAKE_C_COMPILER}")
    add_test(NAME praxo-c-api-snapshot
        COMMAND "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/api-snapshot.py"
            --check ${PRAXO_API_COMPILER_ARGS})
    add_test(NAME praxo-c-api-snapshot-tests
        COMMAND "${Python3_EXECUTABLE}" -m unittest discover
            -s "${CMAKE_CURRENT_SOURCE_DIR}/tests" -p test_api_snapshot.py -v)
    add_test(NAME praxo-c-inventory-tests
        COMMAND "${Python3_EXECUTABLE}"
            "${CMAKE_CURRENT_SOURCE_DIR}/tests/test_conformance_inventory.py"
            $<TARGET_FILE:praxo-conformance>)
    if(PRAXO_API_COMPILER_ARGS)
        set_tests_properties(praxo-c-api-snapshot-tests PROPERTIES
            ENVIRONMENT "PRAXO_API_TEST_COMPILER=${CMAKE_C_COMPILER}")
    endif()
endif()

endif()
