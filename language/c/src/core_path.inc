static bool within(const char *root, const char *target) {
    if (root[0] == '\0') {
        return false;
    }
    if (strcmp(root, target) == 0) {
        return true;
    }
    if (strcmp(root, ".") == 0) {
        return target[0] != '/' && strcmp(target, "..") != 0
            && strncmp(target, "../", 3) != 0 && strchr(target, ':') == NULL;
    }
    size_t size = strlen(root);
    if (root[size - 1] == '/') {
        return strncmp(target, root, size) == 0 && target[size] != '\0';
    }
    return strncmp(target, root, size) == 0 && target[size] == '/';
}

const char *px_normalize_path(PxArena *arena, const char *value, char **out) {
    if (value == NULL) {
        return "POLICY_ERROR";
    }
    size_t size = strlen(value);
    char *raw = px_arena_alloc(arena, size + 1);
    for (size_t index = 0; index <= size; index++) {
        raw[index] = value[index] == '\\' ? '/' : value[index];
    }
    if (size >= 2 && raw[0] == '/' && raw[1] == '/') {
        return "POLICY_ERROR";
    }
    bool absolute = false;
    char prefix[4] = {0};
    char *cursor = raw;
    if (size >= 2 && isalpha((unsigned char)raw[0]) && raw[1] == ':') {
        if (size < 3 || raw[2] != '/') {
            return "POLICY_ERROR";
        }
        prefix[0] = raw[0];
        prefix[1] = ':';
        absolute = true;
        prefix[2] = '/';
        cursor = raw + 3;
    } else if (*cursor == '/') {
        absolute = true;
        prefix[0] = '/';
        cursor++;
    }
    char *parts[128];
    size_t count = 0;
    while (*cursor != '\0') {
        if (*cursor == '/') {
            cursor++;
            continue;
        }
        char *start = cursor;
        while (*cursor != '\0' && *cursor != '/') {
            cursor++;
        }
        if (*cursor == '/') {
            *cursor = '\0';
            cursor++;
        }
        if (strcmp(start, ".") == 0) {
            continue;
        }
        if (strcmp(start, "..") == 0) {
            if (count > 0 && strcmp(parts[count - 1], "..") != 0) {
                count--;
            } else if (!absolute && count < 128) {
                parts[count++] = start;
            } else if (!absolute) {
                return "POLICY_ERROR";
            }
            continue;
        }
        if (count >= 128) {
            return "POLICY_ERROR";
        }
        parts[count++] = start;
    }
    char *output = px_arena_alloc(arena, size + 4);
    size_t written = 0;
    for (size_t index = 0; prefix[index] != '\0'; index++) {
        output[written++] = prefix[index];
    }
    for (size_t index = 0; index < count; index++) {
        if (written > 0 && output[written - 1] != '/') {
            output[written++] = '/';
        }
        size_t part_size = strlen(parts[index]);
        memcpy(output + written, parts[index], part_size);
        written += part_size;
    }
    if (written == 0) {
        output[written++] = '.';
    }
    output[written] = '\0';
    *out = output;
    return NULL;
}

bool px_path_checker(PxArena *arena, const PxPathGrant *grants, size_t count,
        PxPathChecker *checker, const char **code) {
    PxPathGrant *normalized = px_arena_alloc(arena, sizeof(PxPathGrant) * (count + 1));
    for (size_t index = 0; index < count; index++) {
        if (grants[index].root == NULL || grants[index].root[0] == '\0'
                || (strcmp(grants[index].access, "read") != 0
                    && strcmp(grants[index].access, "write") != 0
                    && strcmp(grants[index].access, "readwrite") != 0)) {
            *code = "POLICY_ERROR";
            return false;
        }
        char *root = NULL;
        const char *error = px_normalize_path(arena, grants[index].root, &root);
        if (error != NULL) {
            *code = error;
            return false;
        }
        normalized[index].root = root;
        normalized[index].access = grants[index].access;
    }
    checker->grants = normalized;
    checker->len = count;
    *code = NULL;
    return true;
}

bool px_path_check(PxArena *arena, const PxPathChecker *checker,
        const char *target, const char *need, PxDecision *decision,
        const char **code) {
    decision->allowed = false;
    decision->reason = "";
    if (need == NULL || (strcmp(need, "read") != 0 && strcmp(need, "write") != 0
            && strcmp(need, "readwrite") != 0)) {
        *code = "POLICY_ERROR";
        return false;
    }
    if (checker->len == 0) {
        decision->reason = "no allowed roots";
        *code = NULL;
        return true;
    }
    char *resolved = NULL;
    const char *error = px_normalize_path(arena, target, &resolved);
    if (error != NULL) {
        *code = error;
        return false;
    }
    for (size_t index = 0; index < checker->len; index++) {
        const PxPathGrant *grant = &checker->grants[index];
        bool access = strcmp(grant->access, "readwrite") == 0
            || (strcmp(grant->access, "read") == 0 && strcmp(need, "read") == 0)
            || (strcmp(grant->access, "write") == 0 && strcmp(need, "write") == 0);
        if (within(grant->root, resolved) && access) {
            decision->allowed = true;
            decision->reason = "allowed";
            *code = NULL;
            return true;
        }
    }
    for (size_t index = 0; index < checker->len; index++) {
        if (within(checker->grants[index].root, resolved)) {
            decision->reason = "insufficient grant";
            *code = NULL;
            return true;
        }
    }
    decision->reason = "outside roots";
    *code = NULL;
    return true;
}

bool px_path_allowed(PxArena *arena, const PxPathChecker *checker,
        const char *target, const char *need) {
    PxDecision decision;
    const char *code = NULL;
    px_path_check(arena, checker, target, need, &decision, &code);
    return code == NULL && decision.allowed;
}

