#include "praxo_candidate.h"

#include <assert.h>
#include <stdio.h>
#include <string.h>

static bool same(const char *left, const char *right) {
    return left != NULL && right != NULL && strcmp(left, right) == 0;
}

static void test_boundaries_and_identity(void) {
    PxCandidateFailure failure;
    assert(px_candidate_boundary("run.validate.policy", &failure));
    assert(strcmp(failure.code, "AGENT_POLICY_REQUIRED") == 0);
    assert(strcmp(failure.category, "configuration") == 0);
    assert(strcmp(failure.operation, "run.validate") == 0);
    assert(!px_candidate_boundary("bogus", &failure));

    assert(px_candidate_classify("AGENT_POLICY_DENIED", "tool.authorize",
        &failure));
    assert(strcmp(failure.code, "AGENT_POLICY_DENIED") == 0);
    assert(strcmp(failure.category, "governance") == 0);
    assert(strcmp(failure.operation, "policy.authorize") == 0);
    assert(strcmp(failure.cause, "AGENT_POLICY_DENIED") == 0);

    assert(px_candidate_classify("POLICY_BOOM", "policy.authorize", &failure));
    assert(strcmp(failure.code, "AGENT_POLICY_FAILED") == 0);
    assert(strcmp(failure.category, "governance") == 0);
    assert(strcmp(failure.operation, "policy.authorize") == 0);
    assert(strcmp(failure.cause, "POLICY_BOOM") == 0);

    assert(px_candidate_classify("UNKNOWN", "tool.invoke", &failure));
    assert(strcmp(failure.code, "TOOL_INVOCATION_FAILED") == 0);

    assert(px_candidate_classify("MODEL_STREAM", "model.stream", &failure));
    assert(strcmp(failure.code, "MODEL_STREAM") == 0);
    assert(strcmp(failure.operation, "model.stream") == 0);

    assert(px_candidate_classify("X", "model.unsupported", &failure));
    assert(strcmp(failure.code, "MODEL_OPERATION_UNSUPPORTED") == 0);
    assert(strcmp(failure.operation, "model.stream") == 0);

    assert(px_candidate_classify("X", "stream.deliver", &failure));
    assert(strcmp(failure.code, "STREAM_DELIVERY_FAILED") == 0);
    assert(strcmp(failure.operation, "stream.deliver") == 0);
    assert(!same(failure.code, "MODEL_OPERATION_UNSUPPORTED"));
    assert(!same(failure.code, "MODEL_STREAM"));

    assert(!px_candidate_classify("AGENT_CANCELLED", "bogus", &failure));
    assert(strcmp(failure.code, "EXECUTION_INTERNAL") == 0);
    assert(px_candidate_classify("AGENT_CANCELLED", "tool.invoke", &failure));
    assert(strcmp(failure.operation, "tool.invoke") == 0);

    assert(!px_candidate_classify("X", "bogus", &failure));
    assert(strcmp(failure.code, "EXECUTION_INTERNAL") == 0);
    assert(strcmp(failure.category, "internal") == 0);
    assert(strcmp(failure.operation, "run.execute") == 0);
}

static void test_projection_allowlist(void) {
    PxArena arena;
    px_arena_init(&arena);
    PxCandidateFailure failure = {
        .code = "AGENT_POLICY_DENIED",
        .category = "governance",
        .operation = "policy.authorize",
        .cause = "secret-native-cause",
    };
    PxValue *projection = px_candidate_failure_project(&arena, &failure);
    assert(projection != NULL);
    assert(strcmp(px_get_str(projection, "code"), "AGENT_POLICY_DENIED") == 0);
    assert(strcmp(px_get_str(projection, "category"), "governance") == 0);
    assert(strcmp(px_get_str(projection, "operation"), "policy.authorize") == 0);
    assert(px_obj_get(projection, "cause") == NULL);
    assert(px_obj_get(projection, "message") == NULL);
    char *text = px_stringify(&arena, projection);
    assert(text != NULL);
    assert(strstr(text, "secret-native-cause") == NULL);
    px_arena_free(&arena);
}

int main(void) {
    test_boundaries_and_identity();
    test_projection_allowlist();
    printf("C candidate classification tests passed\n");
    return 0;
}
