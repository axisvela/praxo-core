#ifndef CORRELATION05_COR_SUPPORT_H
#define CORRELATION05_COR_SUPPORT_H

#include "praxo_correlation.h"

PxValue *root_run(PxArena *arena, const char *id, const char *session);
PxValue *start_action(PxArena *arena, const PxValue *snap, const char *id);
PxValue *start_attempt(PxArena *arena, const PxValue *snap, const char *id);
PxValue *with_link(PxArena *arena, const PxValue *snap, const char *type,
    const char *source, const char *target_type, const char *id);
PxValue *with_domain(PxArena *arena, const PxValue *snap, const char *source,
    const char *type, const char *id, const char *version);
const char *capture_validate(PxArena *arena, const char *json);
PxValue *array_of_field(PxArena *arena, const PxValue *list, const char *key);

PxValue *correlation05_scenario_a(const char *scenario, const PxValue *input,
    PxArena *arena);
PxValue *correlation05_scenario_b(const char *scenario, const PxValue *input,
    PxArena *arena);
PxValue *correlation05_run_scenario(const char *scenario, const PxValue *input,
    PxArena *arena);

#endif
