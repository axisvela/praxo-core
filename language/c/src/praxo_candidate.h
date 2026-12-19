#ifndef PRAXO_CANDIDATE_H
#define PRAXO_CANDIDATE_H

#include "praxo_execution.h"

#define PRAXO_CANDIDATE_SPEC_VERSION PRAXO_EXECUTION_SPEC_VERSION

bool px_candidate_snapshot_tools(PxArena *arena, PxValue *tools,
    PxValue **out);

#endif
