cmake_minimum_required(VERSION 3.20)
project(praxo_cpp CXX)

include(CTest)
include(GNUInstallDirs)
include(CMakePackageConfigHelpers)
find_package(Threads REQUIRED)

add_library(praxo_cpp STATIC
    src/agent.cpp
    src/agent_run.cpp
    src/candidate.cpp
    src/execution.cpp
    src/jsonschema.cpp
    src/middleware.cpp
    src/plugin.cpp
    src/runtime.cpp
    src/sse.cpp
    src/toolcall.cpp
    src/harmovela.cpp
    src/kelivela.cpp
    src/portable_config.cpp
    src/portable_pattern_parser.cpp
    src/portable_pattern_state.cpp
    src/portable_pattern_match.cpp
    src/portable_shared_config.cpp
    src/portable_shared_validation.cpp
    src/contract04_parse.cpp
    src/contract04_validation.cpp
    src/contract04_schema.cpp
    src/contract04_governance.cpp
    src/contract04_config.cpp
    src/contract04_lifecycle.cpp
    src/contract04_ledger.cpp
    src/contract04_delegation.cpp
    src/contract04_delegation_agent.cpp
    src/correlation_json.cpp
    src/correlation_refs.cpp
    src/correlation_transitions.cpp
    src/correlation_propagation.cpp
    src/correlation_mapping.cpp
    src/correlation_mapping_records.cpp
    src/lifecycle.cpp
    src/otel_lifecycle.cpp
    src/otel_lifecycle_payload.cpp
    src/otel_lifecycle_propagation.cpp
)
target_compile_features(praxo_cpp PUBLIC cxx_std_20)
target_link_libraries(praxo_cpp PUBLIC Threads::Threads)
target_include_directories(praxo_cpp PUBLIC
    $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/include>
    $<INSTALL_INTERFACE:${CMAKE_INSTALL_INCLUDEDIR}>)

install(TARGETS praxo_cpp
    EXPORT praxo-cpp-targets
    ARCHIVE DESTINATION ${CMAKE_INSTALL_LIBDIR}
    LIBRARY DESTINATION ${CMAKE_INSTALL_LIBDIR}
    RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})
install(DIRECTORY include/praxo
    DESTINATION ${CMAKE_INSTALL_INCLUDEDIR})
install(FILES src/portable_shared.hpp
    DESTINATION ${CMAKE_INSTALL_INCLUDEDIR}/praxo)
install(DIRECTORY tests/
    DESTINATION ${CMAKE_INSTALL_DATADIR}/praxo-cpp/tests
    FILES_MATCHING PATTERN "contract04*.cpp" PATTERN "contract04*.hpp")
if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/../../spec/contract-0.4.0")
    install(DIRECTORY ../../spec/contract-0.4.0 ../../spec/portable-config
        DESTINATION ${CMAKE_INSTALL_DATADIR}/praxo-cpp/spec)
endif()
install(EXPORT praxo-cpp-targets
    FILE praxo-cpp-targets.cmake
    NAMESPACE praxo::
    DESTINATION ${CMAKE_INSTALL_LIBDIR}/cmake/praxo-cpp)
configure_package_config_file(
    cmake/praxo-cpp-config.cmake.in
    ${CMAKE_CURRENT_BINARY_DIR}/praxo-cpp-config.cmake
    INSTALL_DESTINATION ${CMAKE_INSTALL_LIBDIR}/cmake/praxo-cpp)
write_basic_package_version_file(
    ${CMAKE_CURRENT_BINARY_DIR}/praxo-cpp-config-version.cmake
    VERSION 0.26.0
    COMPATIBILITY SameMajorVersion)
install(FILES
    ${CMAKE_CURRENT_BINARY_DIR}/praxo-cpp-config.cmake
    ${CMAKE_CURRENT_BINARY_DIR}/praxo-cpp-config-version.cmake
    DESTINATION ${CMAKE_INSTALL_LIBDIR}/cmake/praxo-cpp)

if(BUILD_TESTING)

add_executable(praxo-cpp-contract04-tests
    tests/contract04_main.cpp
    tests/contract04_governance.cpp
    tests/contract04_config.cpp
    tests/contract04_lifecycle.cpp
    tests/contract04_delegation.cpp
    tests/contract04_delegation_agent.cpp)
target_include_directories(praxo-cpp-contract04-tests PRIVATE src)
target_link_libraries(praxo-cpp-contract04-tests PRIVATE praxo_cpp)
add_test(NAME praxo-cpp-contract04-tests COMMAND praxo-cpp-contract04-tests)
set_tests_properties(praxo-cpp-contract04-tests PROPERTIES
    WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}"
    ENVIRONMENT "PRAXO_SPEC_ROOT=${CMAKE_CURRENT_SOURCE_DIR}/../../spec"
    PASS_REGULAR_EXPRESSION "token=contract04-all-suites-passed")

add_executable(praxo-cpp-correlation05-tests
    tests/correlation05_main.cpp
    tests/correlation05_cor.cpp
    tests/correlation05_cor_scenarios.cpp
    tests/correlation05_vectors.cpp)
target_link_libraries(praxo-cpp-correlation05-tests PRIVATE praxo_cpp)
add_test(NAME praxo-cpp-correlation05-tests
    COMMAND praxo-cpp-correlation05-tests)
set_tests_properties(praxo-cpp-correlation05-tests PROPERTIES
    WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}"
    ENVIRONMENT "PRAXO_SPEC_ROOT=${CMAKE_CURRENT_SOURCE_DIR}/../../spec"
    PASS_REGULAR_EXPRESSION "token=correlation05-all-passed")

add_executable(praxo-cpp-lifecycle-otel-tests tests/lifecycle_otel.cpp)
target_include_directories(praxo-cpp-lifecycle-otel-tests PRIVATE src)
target_link_libraries(praxo-cpp-lifecycle-otel-tests PRIVATE praxo_cpp)
add_test(NAME praxo-cpp-lifecycle-otel-tests
    COMMAND praxo-cpp-lifecycle-otel-tests)
set_tests_properties(praxo-cpp-lifecycle-otel-tests PROPERTIES
    WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}"
    PASS_REGULAR_EXPRESSION "token=lifecycle-otel-all-passed")

add_executable(praxo-cpp-conformance
    conformance/main.cpp
    conformance/run.cpp
)
target_link_libraries(praxo-cpp-conformance PRIVATE praxo_cpp)

add_executable(praxo-cpp-tests tests/core.cpp)
target_link_libraries(praxo-cpp-tests PRIVATE praxo_cpp)

add_executable(praxo-cpp-json-schema-portable-tests
    tests/jsonschema_portable.cpp)
target_link_libraries(praxo-cpp-json-schema-portable-tests PRIVATE praxo_cpp)

add_executable(praxo-cpp-candidate-tests tests/candidate.cpp
    tests/candidate_governance.cpp)
target_link_libraries(praxo-cpp-candidate-tests PRIVATE praxo_cpp)

add_executable(praxo-cpp-portable-config-tests tests/portable_config.cpp)
target_include_directories(praxo-cpp-portable-config-tests PRIVATE src)
target_link_libraries(praxo-cpp-portable-config-tests PRIVATE praxo_cpp)

add_executable(praxo-cpp-portable-shared-tests tests/portable_shared.cpp)
target_include_directories(praxo-cpp-portable-shared-tests PRIVATE src)
target_link_libraries(praxo-cpp-portable-shared-tests PRIVATE praxo_cpp)

add_executable(praxo-cpp-execution-contract-tests tests/execution_contract.cpp)
target_link_libraries(praxo-cpp-execution-contract-tests PRIVATE praxo_cpp)

add_executable(praxo-cpp-checkpoint-example examples/checkpoint/main.cpp)
target_link_libraries(praxo-cpp-checkpoint-example PRIVATE praxo_cpp)

add_executable(praxo-cpp-event-sink-example examples/event-sink/main.cpp)
target_link_libraries(praxo-cpp-event-sink-example PRIVATE praxo_cpp)

add_executable(praxo-cpp-streaming-example examples/streaming/main.cpp)
target_link_libraries(praxo-cpp-streaming-example PRIVATE praxo_cpp)

add_executable(praxo-cpp-structured-output-example examples/structured-output/main.cpp)
target_link_libraries(praxo-cpp-structured-output-example PRIVATE praxo_cpp)

add_executable(praxo-cpp-identity-policy-example examples/identity-policy/main.cpp)
target_link_libraries(praxo-cpp-identity-policy-example PRIVATE praxo_cpp)

add_executable(praxo-cpp-hitl-example examples/hitl/main.cpp)
target_link_libraries(praxo-cpp-hitl-example PRIVATE praxo_cpp)

add_executable(praxo-cpp-session-checkpoint-example examples/session-checkpoint/main.cpp)
target_link_libraries(praxo-cpp-session-checkpoint-example PRIVATE praxo_cpp)

add_executable(praxo-cpp-mcp-example examples/mcp/main.cpp)
target_link_libraries(praxo-cpp-mcp-example PRIVATE praxo_cpp)

add_executable(praxo-cpp-consumer-example examples/consumer/main.cpp)
target_link_libraries(praxo-cpp-consumer-example PRIVATE praxo_cpp)

add_executable(praxo-cpp-live-model-example examples/live-model/main.cpp)
target_link_libraries(praxo-cpp-live-model-example PRIVATE praxo_cpp)

add_executable(praxo-cpp-harmovela-tests tests/harmovela.cpp)
target_link_libraries(praxo-cpp-harmovela-tests PRIVATE praxo_cpp)

add_executable(praxo-cpp-kelivela-tests tests/kelivela.cpp)
target_link_libraries(praxo-cpp-kelivela-tests PRIVATE praxo_cpp)

add_executable(praxo-cpp-provider-tests tests/providers.cpp)
target_link_libraries(praxo-cpp-provider-tests PRIVATE praxo_cpp)

add_executable(praxo-cpp-mcp-tests tests/mcp.cpp)
target_link_libraries(praxo-cpp-mcp-tests PRIVATE praxo_cpp)
add_executable(praxo-cpp-seams-tests tests/seams.cpp)
target_link_libraries(praxo-cpp-seams-tests PRIVATE praxo_cpp)
add_executable(praxo-cpp-delegation-governance-tests
    tests/delegation_governance.cpp)
target_link_libraries(praxo-cpp-delegation-governance-tests PRIVATE praxo_cpp)

add_executable(praxo-cpp-representative-chain-tests
    tests/representative_chain.cpp)
target_link_libraries(praxo-cpp-representative-chain-tests PRIVATE praxo_cpp)

add_executable(praxo-cpp-industrial-edge-tutorial
    Tutorial/industrial-edge/main.cpp)
target_link_libraries(praxo-cpp-industrial-edge-tutorial PRIVATE praxo_cpp)

add_library(praxo-cpp-ai-edge-application STATIC
    application/main.cpp)
target_link_libraries(praxo-cpp-ai-edge-application PRIVATE praxo_cpp)

add_executable(praxo-cpp-traffic-signal-plan-tutorial
    Tutorial/traffic-signal-plan/main.cpp)
target_link_libraries(praxo-cpp-traffic-signal-plan-tutorial PRIVATE praxo_cpp)

add_executable(praxo-cpp-eda-placement-tutorial
    Tutorial/eda-placement/main.cpp)
target_link_libraries(praxo-cpp-eda-placement-tutorial PRIVATE praxo_cpp)

add_executable(praxo-cpp-mesh-review-tutorial
    Tutorial/mesh-review/main.cpp)
target_link_libraries(praxo-cpp-mesh-review-tutorial PRIVATE praxo_cpp)

add_executable(praxo-cpp-ocean-routing-tutorial
    Tutorial/ocean-routing/main.cpp)
target_link_libraries(praxo-cpp-ocean-routing-tutorial PRIVATE praxo_cpp)

add_executable(praxo-cpp-container-yard-tutorial
    Tutorial/container-yard/main.cpp)
target_link_libraries(praxo-cpp-container-yard-tutorial PRIVATE praxo_cpp)

add_executable(praxo-cpp-molecule-screen-tutorial
    Tutorial/molecule-screen/main.cpp)
target_link_libraries(praxo-cpp-molecule-screen-tutorial PRIVATE praxo_cpp)

add_executable(praxo-cpp-materials-design-tutorial
    Tutorial/materials-design/main.cpp)
target_link_libraries(praxo-cpp-materials-design-tutorial PRIVATE praxo_cpp)


add_executable(praxo-cpp-quant-risk-tutorial
    Tutorial/quant-risk/main.cpp)
target_link_libraries(praxo-cpp-quant-risk-tutorial PRIVATE praxo_cpp)

add_executable(praxo-cpp-production-scheduling-tutorial
    Tutorial/production-scheduling/main.cpp)
target_link_libraries(praxo-cpp-production-scheduling-tutorial PRIVATE praxo_cpp)

add_executable(praxo-cpp-bom-review-tutorial
    Tutorial/bom-review/main.cpp)
target_link_libraries(praxo-cpp-bom-review-tutorial PRIVATE praxo_cpp)

add_executable(praxo-cpp-household-robot-tutorial
    Tutorial/household-robot/main.cpp)
target_link_libraries(praxo-cpp-household-robot-tutorial PRIVATE praxo_cpp)

add_executable(praxo-cpp-drone-fleet-plan-tutorial
    Tutorial/drone-fleet-plan/main.cpp)
target_link_libraries(praxo-cpp-drone-fleet-plan-tutorial PRIVATE praxo_cpp)

add_executable(praxo-cpp-fleet-map-tutorial
    Tutorial/fleet-map/main.cpp)
target_link_libraries(praxo-cpp-fleet-map-tutorial PRIVATE praxo_cpp)

add_executable(praxo-cpp-storyboard-previs-tutorial
    Tutorial/storyboard-previs/main.cpp)
target_link_libraries(praxo-cpp-storyboard-previs-tutorial PRIVATE praxo_cpp)

add_executable(praxo-cpp-dubbing-plan-tutorial
    Tutorial/dubbing-plan/main.cpp)
target_link_libraries(praxo-cpp-dubbing-plan-tutorial PRIVATE praxo_cpp)

add_executable(praxo-cpp-construction-safety-tutorial
    Tutorial/construction-safety/main.cpp)
target_link_libraries(praxo-cpp-construction-safety-tutorial PRIVATE praxo_cpp)

add_executable(praxo-cpp-mining-slope-tutorial
    Tutorial/mining-slope/main.cpp)
target_link_libraries(praxo-cpp-mining-slope-tutorial PRIVATE praxo_cpp)

add_test(NAME praxo-cpp-conformance COMMAND praxo-cpp-conformance)
add_test(NAME praxo-cpp-tests COMMAND praxo-cpp-tests)
add_test(NAME praxo-cpp-json-schema-portable-tests
    COMMAND praxo-cpp-json-schema-portable-tests)
add_test(NAME praxo-cpp-candidate-tests COMMAND praxo-cpp-candidate-tests)
add_test(NAME praxo-cpp-portable-config-tests
    COMMAND praxo-cpp-portable-config-tests)
add_test(NAME praxo-cpp-portable-shared-tests
    COMMAND praxo-cpp-portable-shared-tests)
add_test(NAME praxo-cpp-exec-01-effective-call-history
    COMMAND praxo-cpp-execution-contract-tests exec-01)
add_test(NAME praxo-cpp-exec-02-stream-model-middleware
    COMMAND praxo-cpp-execution-contract-tests exec-02)
add_test(NAME praxo-cpp-exec-03-parallel-outcome-observation
    COMMAND praxo-cpp-execution-contract-tests exec-03)
add_test(NAME praxo-cpp-exec-04-terminal-cancellation-ordering
    COMMAND praxo-cpp-execution-contract-tests exec-04)
add_test(NAME praxo-cpp-exec-05-primary-error-precedence
    COMMAND praxo-cpp-execution-contract-tests exec-05)
add_test(NAME praxo-cpp-exec-06-completion-delivery-terminal
    COMMAND praxo-cpp-execution-contract-tests exec-06)
add_test(NAME praxo-cpp-exec-07-deadline-outcome-ledger
    COMMAND praxo-cpp-execution-contract-tests exec-07)
add_test(NAME praxo-cpp-exec-08-secondary-error-retention
    COMMAND praxo-cpp-execution-contract-tests exec-08)
add_test(NAME praxo-cpp-err-03-effect-certainty
    COMMAND praxo-cpp-execution-contract-tests err-03)
add_test(NAME praxo-cpp-err-04-outcome-validation
    COMMAND praxo-cpp-execution-contract-tests err-04)
add_test(NAME praxo-cpp-obs-01-bounded-metric-labels
    COMMAND praxo-cpp-execution-contract-tests obs-01)
add_test(NAME praxo-cpp-harmovela-tests COMMAND praxo-cpp-harmovela-tests)
add_test(NAME praxo-cpp-kelivela-tests COMMAND praxo-cpp-kelivela-tests)
add_test(NAME praxo-cpp-provider-tests COMMAND praxo-cpp-provider-tests)
add_test(NAME praxo-cpp-mcp-tests COMMAND praxo-cpp-mcp-tests)
add_test(NAME praxo-cpp-seams-tests COMMAND praxo-cpp-seams-tests)
add_test(NAME praxo-cpp-delegation-governance-tests
    COMMAND praxo-cpp-delegation-governance-tests)
add_test(NAME praxo-cpp-representative-chain-tests
    COMMAND praxo-cpp-representative-chain-tests)
add_test(NAME praxo-cpp-industrial-edge-tutorial
    COMMAND praxo-cpp-industrial-edge-tutorial --test)
add_test(NAME praxo-cpp-traffic-signal-plan-tutorial
    COMMAND praxo-cpp-traffic-signal-plan-tutorial --test)
add_test(NAME praxo-cpp-eda-placement-tutorial
    COMMAND praxo-cpp-eda-placement-tutorial --test)
add_test(NAME praxo-cpp-mesh-review-tutorial
    COMMAND praxo-cpp-mesh-review-tutorial --test)
add_test(NAME praxo-cpp-ocean-routing-tutorial
    COMMAND praxo-cpp-ocean-routing-tutorial --test)
add_test(NAME praxo-cpp-container-yard-tutorial
    COMMAND praxo-cpp-container-yard-tutorial --test)
add_test(NAME praxo-cpp-molecule-screen-tutorial
    COMMAND praxo-cpp-molecule-screen-tutorial --test)
add_test(NAME praxo-cpp-materials-design-tutorial
    COMMAND praxo-cpp-materials-design-tutorial --test)


add_test(NAME praxo-cpp-quant-risk-tutorial
    COMMAND praxo-cpp-quant-risk-tutorial --test)

add_test(NAME praxo-cpp-production-scheduling-tutorial
    COMMAND praxo-cpp-production-scheduling-tutorial --test)

add_test(NAME praxo-cpp-bom-review-tutorial
    COMMAND praxo-cpp-bom-review-tutorial --test)

add_test(NAME praxo-cpp-household-robot-tutorial
    COMMAND praxo-cpp-household-robot-tutorial --test)

add_test(NAME praxo-cpp-drone-fleet-plan-tutorial
    COMMAND praxo-cpp-drone-fleet-plan-tutorial --test)

add_test(NAME praxo-cpp-fleet-map-tutorial
    COMMAND praxo-cpp-fleet-map-tutorial --test)

add_test(NAME praxo-cpp-storyboard-previs-tutorial
    COMMAND praxo-cpp-storyboard-previs-tutorial --test)

add_test(NAME praxo-cpp-dubbing-plan-tutorial
    COMMAND praxo-cpp-dubbing-plan-tutorial --test)

add_test(NAME praxo-cpp-construction-safety-tutorial
    COMMAND praxo-cpp-construction-safety-tutorial --test)

add_test(NAME praxo-cpp-mining-slope-tutorial
    COMMAND praxo-cpp-mining-slope-tutorial --test)

endif()
