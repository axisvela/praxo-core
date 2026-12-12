#include "portable_config.h"

#include <assert.h>
#include <stdio.h>
#include <string.h>

static bool accepts_demo(const char *id, void *ctx) {
    (void)ctx;
    return strcmp(id, "acme.demo.v1") == 0;
}

static bool accepts_none(const char *id, void *ctx) {
    (void)id;
    (void)ctx;
    return false;
}

static PxValue *stub_model(PxArena *arena, PxValue *messages, PxValue *tools,
        void *ctx) {
    (void)arena;
    (void)messages;
    (void)tools;
    (void)ctx;
    return NULL;
}

static PxValue *stub_tool(const char *name, PxValue *arguments, void *ctx) {
    (void)name;
    (void)arguments;
    (void)ctx;
    return NULL;
}

static bool stub_policy(const char *action, void *ctx) {
    (void)action;
    (void)ctx;
    return true;
}

static void expect(PxArena *arena, const char *text,
        PxPortableExtensionKnown known, PxPortableStatus status,
        const char *code) {
    PxPortableReport report = {0};
    PxPortableStatus got =
        px_portable_config_validate(arena, text, known, NULL, &report);
    assert(got == status);
    assert(report.code != NULL);
    assert(strcmp(report.code, code) == 0);
}

int main(void) {
    PxArena arena;
    px_arena_init(&arena);

    static const char *valid =
        "{\"localId\":\"agent:demo\",\"core_config_version\":\"1.0\","
        "\"app\":{\"name\":\"Demo\",\"description\":\"demo\"},"
        "\"model\":{\"id\":\"openai:gpt-5\"},"
        "\"observability\":{\"log_level\":\"info\"},"
        "\"profile\":{\"mode\":\"react\",\"effort\":\"medium\"},"
        "\"tools\":[{\"name\":\"catalog.lookup\",\"description\":\"lookup\"}]}";

    PxPortableConfig config;
    PxPortableReport report = {0};
    assert(px_portable_config_load(&arena, valid, NULL, NULL, &config, &report)
        == PX_PC_OK);
    assert(strcmp(config.local_id, "agent:demo") == 0);
    assert(strcmp(config.model_id, "openai:gpt-5") == 0);
    assert(strcmp(config.log_level, "info") == 0);
    assert(strcmp(config.profile_mode, "react") == 0);
    assert(px_portable_config_allows_tool(&config, "catalog.lookup"));
    assert(!px_portable_config_allows_tool(&config, "catalog.delete"));

    PxPortableBindings bindings = {0};
    bindings.model_generate = stub_model;
    bindings.tool_invoke = stub_tool;
    bindings.policy = stub_policy;
    PxPortableBindingSpec specs[] = {
        {"model", "openai:gpt-5"},
        {"tool", "catalog.lookup"}
    };
    assert(px_portable_config_bind(&config, &bindings, specs, 2, &report)
        == PX_PC_OK);
    PxPortableBindingSpec missing[] = {{"tool", "catalog.delete"}};
    assert(px_portable_config_bind(&config, &bindings, missing, 1, &report)
        == PX_PC_BINDING_UNRESOLVED);

    static const char *valid_extension =
        "{\"localId\":\"agent:demo\",\"core_config_version\":\"1.0\","
        "\"app\":{\"name\":\"Demo\"},\"model\":{\"id\":\"openai:gpt-5\"},"
        "\"extensions\":[{\"id\":\"acme.demo.v1\",\"config\":{\"x\":1}}]}";
    assert(px_portable_config_validate(&arena, valid_extension, accepts_demo,
        NULL, &report) == PX_PC_OK);

    expect(&arena, "{\"localId\":\"a\"}x", NULL, PX_PC_INVALID_JSON,
        "INVALID_JSON");
    expect(&arena,
        "{\"localId\":\"a\",\"localId\":\"b\",\"core_config_version\":\"1.0\","
        "\"app\":{\"name\":\"A\"},\"model\":{\"id\":\"m\"}}",
        NULL, PX_PC_INVALID_JSON, "INVALID_JSON");
    expect(&arena,
        "{\"localId\":\"\xC3\x28\",\"core_config_version\":\"1.0\","
        "\"app\":{\"name\":\"A\"},\"model\":{\"id\":\"m\"}}",
        NULL, PX_PC_INVALID_JSON, "INVALID_JSON");
    expect(&arena,
        "{\"core_config_version\":\"1.0\",\"app\":{\"name\":\"A\"},"
        "\"model\":{\"id\":\"m\"}}",
        NULL, PX_PC_INVALID_SCHEMA, "INVALID_SCHEMA");
    expect(&arena,
        "{\"localId\":\"a\",\"core_config_version\":\"1.0\","
        "\"app\":{\"name\":\"A\"},\"model\":{\"id\":\"m\"},"
        "\"tools\":[{\"name\":\"bad/name\"}]}",
        NULL, PX_PC_INVALID_SCHEMA, "INVALID_SCHEMA");
    expect(&arena,
        "{\"localId\":\"a\",\"core_config_version\":\"1.0\","
        "\"app\":{\"name\":\"A\"},\"model\":{\"id\":\"m\"},"
        "\"tools\":[{\"name\":\"t\"},{\"name\":\"t\"}]}",
        NULL, PX_PC_INVALID_SCHEMA, "INVALID_SCHEMA");
    expect(&arena,
        "{\"localId\":\"a\",\"core_config_version\":\"1.0\","
        "\"app\":{\"name\":\"a\"},\"model\":{\"id\":\"m\"}}",
        NULL, PX_PC_INVALID_SEMANTICS, "INVALID_SEMANTICS");
    expect(&arena, valid_extension, accepts_none, PX_PC_INVALID_SEMANTICS,
        "INVALID_SEMANTICS");
    expect(&arena,
        "{\"localId\":\"a\",\"core_config_version\":\"1.0\","
        "\"app\":{\"name\":\"A\"},\"model\":{\"id\":\"m\"},"
        "\"extensions\":[{\"id\":\"acme\"}]}",
        accepts_demo, PX_PC_INVALID_SCHEMA, "INVALID_SCHEMA");

    px_arena_free(&arena);
    printf("test_portable_config passed\n");
    return 0;
}
