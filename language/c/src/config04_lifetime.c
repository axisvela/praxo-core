#include "config04_lifetime.h"

#include <stdlib.h>

static char *c4_strdup(const char *text) {
    const char *src = text == NULL ? "" : text;
    size_t n = strlen(src) + 1;
    char *out = malloc(n);
    if (out != NULL) {
        memcpy(out, src, n);
    }
    return out;
}

static void c4_plan_free_strings(PxConfig04ExtensionPlan *plan) {
    free((void *)plan->id);
    free((void *)plan->version);
    free((void *)plan->digest);
    plan->id = NULL;
    plan->version = NULL;
    plan->digest = NULL;
}

static bool c4_plan_copy(PxConfig04ExtensionPlan *dst,
        const PxConfig04ExtensionPlan *src) {
    memset(dst, 0, sizeof(*dst));
    if (src == NULL) {
        return true;
    }
    dst->id = c4_strdup(src->id);
    dst->version = src->version == NULL ? NULL : c4_strdup(src->version);
    dst->digest = src->digest == NULL ? NULL : c4_strdup(src->digest);
    if (dst->id == NULL || (src->version != NULL && dst->version == NULL)
            || (src->digest != NULL && dst->digest == NULL)) {
        c4_plan_free_strings(dst);
        return false;
    }
    return true;
}

static void c4_entry_free(PxConfig04LifetimeEntry *entry) {
    if (entry->lease != NULL) {
        px_c4_lease_unref(entry->lease);
        entry->lease = NULL;
    }
    if (entry->kind == PX_C4_ENTRY_EXTENSION) {
        c4_plan_free_strings(&entry->plan);
    }
    free((void *)entry->path);
    entry->path = NULL;
}

static bool c4_entry_copy(PxConfig04LifetimeEntry *dst,
        const PxConfig04LifetimeEntry *src) {
    *dst = *src;
    dst->path = c4_strdup(src->path);
    if (dst->path == NULL) {
        return false;
    }
    if (dst->lease != NULL) {
        px_c4_lease_ref(dst->lease);
    }
    if (dst->kind == PX_C4_ENTRY_EXTENSION
            && !c4_plan_copy(&dst->plan, &src->plan)) {
        c4_entry_free(dst);
        return false;
    }
    return true;
}

typedef struct {
    PxSyncMutex mu;
    PxSyncCond cv;
    atomic_int refs;
    bool done;
    int result;
    long long deadline_ms;
    PxConfig04LifetimeEntry entry;
} PxC4Job;

typedef struct {
    PxSyncMutex mu;
    PxSyncCond cv;
    atomic_int refs;
    bool done;
    bool started;
    int timeout_ms;
    long long deadline_ms;
    PxConfig04LifetimeEntry *entries;
    size_t count;
    PxConfig04Diagnostic *diags;
    size_t diag_count;
} PxC4Box;

static void c4_job_unref(PxC4Job *job) {
    if (atomic_fetch_sub_explicit(&job->refs, 1, memory_order_acq_rel) != 1) {
        return;
    }
    c4_entry_free(&job->entry);
    px_sync04_cond_destroy(&job->cv);
    px_sync04_mutex_destroy(&job->mu);
    free(job);
}

static void c4_box_unref(PxC4Box *box) {
    if (atomic_fetch_sub_explicit(&box->refs, 1, memory_order_acq_rel) != 1) {
        return;
    }
    for (size_t i = 0; i < box->count; i++) {
        c4_entry_free(&box->entries[i]);
    }
    free(box->entries);
    free(box->diags);
    px_sync04_cond_destroy(&box->cv);
    px_sync04_mutex_destroy(&box->mu);
    free(box);
}

static void c4_box_diag(PxC4Box *box, const char *code, const char *path) {
    if (box->diag_count >= box->count + 1) {
        return;
    }
    PxConfig04Diagnostic *d = &box->diags[box->diag_count++];
    d->stage = "binding";
    d->code = code;
    d->path = path == NULL ? "" : path;
}

static int c4_job_execute(PxC4Job *job) {
    if (job->entry.kind == PX_C4_ENTRY_LEASE) {
        return px_c4_lease_close_run(job->entry.lease, job->deadline_ms);
    }
    if (job->entry.extension_cleanup == NULL || job->entry.resource == NULL) {
        return 1;
    }
    if (job->deadline_ms - px_sync04_now_ms() <= 0) {
        return -1;
    }
    bool ok = job->entry.extension_cleanup(&job->entry.plan,
        job->entry.resource, job->entry.host_ctx);
    return ok ? 1 : 0;
}

static PX_SYNC04_THREAD_RET c4_job_thread(void *arg) {
    PxC4Job *job = arg;
    int result = c4_job_execute(job);
    px_sync04_lock(&job->mu);
    job->result = result;
    job->done = true;
    px_sync04_broadcast(&job->cv);
    px_sync04_unlock(&job->mu);
    c4_job_unref(job);
    PX_SYNC04_THREAD_EXIT();
}

static void c4_coordinator_run(PxC4Box *box) {
    for (size_t i = box->count; i > 0; i--) {
        PxConfig04LifetimeEntry *entry = &box->entries[i - 1];
        if (px_sync04_now_ms() >= box->deadline_ms) {
            c4_box_diag(box, "CONFIG_CLEANUP_INCOMPLETE", entry->path);
            continue;
        }
        PxC4Job *job = calloc(1, sizeof(*job));
        if (job == NULL) {
            c4_box_diag(box, "CONFIG_CLEANUP_INCOMPLETE", entry->path);
            continue;
        }
        bool mu_ok = px_sync04_mutex_init(&job->mu);
        bool cv_ok = mu_ok && px_sync04_cond_init(&job->cv);
        bool copy_ok = cv_ok && c4_entry_copy(&job->entry, entry);
        if (!copy_ok) {
            if (cv_ok) {
                px_sync04_cond_destroy(&job->cv);
            }
            if (mu_ok) {
                px_sync04_mutex_destroy(&job->mu);
            }
            free(job);
            c4_box_diag(box, "CONFIG_CLEANUP_INCOMPLETE", entry->path);
            continue;
        }
        atomic_init(&job->refs, 2);
        job->deadline_ms = box->deadline_ms;
        PxSyncThread thread;
        memset(&thread, 0, sizeof(thread));
        if (px_sync04_thread_start(&thread, c4_job_thread, job)) {
            px_sync04_thread_detach(&thread);
        } else {
            int r = c4_job_execute(job);
            px_sync04_lock(&job->mu);
            job->result = r;
            job->done = true;
            px_sync04_unlock(&job->mu);
            c4_job_unref(job);
        }
        px_sync04_lock(&job->mu);
        while (!job->done) {
            long long rem = box->deadline_ms - px_sync04_now_ms();
            if (rem <= 0 || !px_sync04_wait_ms(&job->cv, &job->mu, rem)) {
                break;
            }
        }
        if (job->done) {
            if (job->result == 0) {
                c4_box_diag(box, "CONFIG_CLEANUP_FAILED", entry->path);
            } else if (job->result < 0) {
                c4_box_diag(box, "CONFIG_CLEANUP_INCOMPLETE", entry->path);
            }
        } else {
            c4_box_diag(box, "CONFIG_CLEANUP_INCOMPLETE", entry->path);
        }
        px_sync04_unlock(&job->mu);
        c4_job_unref(job);
    }
    px_sync04_lock(&box->mu);
    box->done = true;
    px_sync04_broadcast(&box->cv);
    px_sync04_unlock(&box->mu);
    c4_box_unref(box);
}

static PX_SYNC04_THREAD_RET c4_coordinator_thread(void *arg) {
    c4_coordinator_run(arg);
    PX_SYNC04_THREAD_EXIT();
}

static PxC4Box *c4_box_new(const PxConfig04Lifetime *lt) {
    PxC4Box *box = calloc(1, sizeof(*box));
    if (box == NULL) {
        return NULL;
    }
    if (!px_sync04_mutex_init(&box->mu)) {
        free(box);
        return NULL;
    }
    if (!px_sync04_cond_init(&box->cv)) {
        px_sync04_mutex_destroy(&box->mu);
        free(box);
        return NULL;
    }
    atomic_init(&box->refs, 1);
    box->timeout_ms = lt->cleanup_timeout_ms;
    box->deadline_ms = px_sync04_now_ms() + lt->cleanup_timeout_ms;
    box->count = lt->len;
    box->entries = calloc(box->count == 0 ? 1 : box->count,
        sizeof(*box->entries));
    box->diags = calloc(box->count + 1, sizeof(*box->diags));
    if (box->entries == NULL || box->diags == NULL) {
        free(box->entries);
        free(box->diags);
        px_sync04_cond_destroy(&box->cv);
        px_sync04_mutex_destroy(&box->mu);
        free(box);
        return NULL;
    }
    for (size_t i = 0; i < box->count; i++) {
        if (!c4_entry_copy(&box->entries[i], &lt->entries[i])) {
            for (size_t j = 0; j < i; j++) {
                c4_entry_free(&box->entries[j]);
            }
            free(box->entries);
            free(box->diags);
            px_sync04_cond_destroy(&box->cv);
            px_sync04_mutex_destroy(&box->mu);
            free(box);
            return NULL;
        }
    }
    return box;
}

bool px_c4_lifetime_init(PxConfig04Lifetime *lt, int open_timeout_ms,
        int cleanup_timeout_ms) {
    memset(lt, 0, sizeof(*lt));
    lt->open_timeout_ms = open_timeout_ms;
    lt->cleanup_timeout_ms = cleanup_timeout_ms;
    if (!px_sync04_mutex_init(&lt->mu)) {
        return false;
    }
    lt->mu_ready = true;
    if (!px_sync04_mutex_init(&lt->cache_mu)) {
        px_sync04_mutex_destroy(&lt->mu);
        lt->mu_ready = false;
        return false;
    }
    lt->cache_mu_ready = true;
    return true;
}

static bool c4_lifetime_push_entry(PxConfig04Lifetime *lt,
        const PxConfig04LifetimeEntry *entry) {
    px_sync04_lock(&lt->mu);
    if (lt->box != NULL) {
        px_sync04_unlock(&lt->mu);
        return false;
    }
    if (lt->len == lt->cap) {
        size_t next = lt->cap == 0 ? 8 : lt->cap * 2;
        PxConfig04LifetimeEntry *items = realloc(lt->entries,
            next * sizeof(*items));
        if (items == NULL) {
            px_sync04_unlock(&lt->mu);
            return false;
        }
        lt->entries = items;
        lt->cap = next;
    }
    PxConfig04LifetimeEntry *dst = &lt->entries[lt->len];
    if (!c4_entry_copy(dst, entry)) {
        px_sync04_unlock(&lt->mu);
        return false;
    }
    lt->len++;
    px_sync04_unlock(&lt->mu);
    return true;
}

bool px_c4_lifetime_add_lease(PxConfig04Lifetime *lt,
        PxConfig04Lease *lease, const char *path) {
    PxConfig04LifetimeEntry entry;
    memset(&entry, 0, sizeof(entry));
    entry.kind = PX_C4_ENTRY_LEASE;
    entry.lease = lease;
    entry.path = path;
    return c4_lifetime_push_entry(lt, &entry);
}

bool px_c4_lifetime_add_extension(PxConfig04Lifetime *lt,
        void *installed, const PxConfig04ExtensionPlan *plan,
        bool (*cleanup_fn)(const PxConfig04ExtensionPlan *, void *, void *),
        void *host_ctx, const char *path) {
    PxConfig04LifetimeEntry entry;
    memset(&entry, 0, sizeof(entry));
    entry.kind = PX_C4_ENTRY_EXTENSION;
    entry.resource = installed;
    entry.extension_cleanup = cleanup_fn;
    entry.host_ctx = host_ctx;
    entry.path = path;
    if (plan != NULL) {
        entry.plan = *plan;
    }
    return c4_lifetime_push_entry(lt, &entry);
}

static void c4_cache_populate(PxConfig04Lifetime *lt, const PxC4Box *box) {
    px_sync04_lock(&lt->cache_mu);
    if (!lt->cached_ready) {
        size_t n = box->diag_count;
        PxConfig04Diagnostic *items = calloc(n == 0 ? 1 : n, sizeof(*items));
        if (items != NULL) {
            size_t filled = 0;
            for (size_t i = 0; i < n; i++) {
                items[i].stage = box->diags[i].stage;
                items[i].code = box->diags[i].code;
                items[i].path = c4_strdup(box->diags[i].path);
                if (items[i].path == NULL) {
                    break;
                }
                filled++;
            }
            if (filled == n) {
                lt->cached_items = items;
                lt->cached_len = n;
                lt->cached_ready = true;
            } else {
                for (size_t i = 0; i < filled; i++) {
                    free((void *)items[i].path);
                }
                free(items);
            }
        }
    }
    px_sync04_unlock(&lt->cache_mu);
}

void px_c4_lifetime_cleanup(PxConfig04Lifetime *lt, int timeout_ms,
        PxConfig04DiagBuilder *out) {
    bool start_now = false;
    PxC4Box *box = NULL;
    px_sync04_lock(&lt->mu);
    if (lt->box == NULL) {
        box = c4_box_new(lt);
        lt->box = box;
    } else {
        box = lt->box;
    }
    if (box != NULL && !box->started) {
        box->started = true;
        atomic_fetch_add_explicit(&box->refs, 1, memory_order_relaxed);
        start_now = true;
    }
    px_sync04_unlock(&lt->mu);
    if (box == NULL) {
        px_c4_diag_simple(out, "binding", "CONFIG_CLEANUP_INCOMPLETE", "");
        return;
    }
    if (start_now) {
        PxSyncThread thread;
        memset(&thread, 0, sizeof(thread));
        if (px_sync04_thread_start(&thread, c4_coordinator_thread, box)) {
            px_sync04_thread_detach(&thread);
        } else {
            c4_coordinator_run(box);
        }
    }
    if (timeout_ms <= 0) {
        timeout_ms = lt->cleanup_timeout_ms > 0 ? lt->cleanup_timeout_ms : 1000;
    }
    long long deadline = px_sync04_now_ms() + timeout_ms;
    px_sync04_lock(&box->mu);
    while (!box->done) {
        long long rem = deadline - px_sync04_now_ms();
        if (rem <= 0) {
            break;
        }
        px_sync04_wait_ms(&box->cv, &box->mu, rem);
    }
    bool done = box->done;
    px_sync04_unlock(&box->mu);
    if (!done) {
        px_c4_diag_simple(out, "binding", "CONFIG_CLEANUP_INCOMPLETE", "");
        return;
    }
    c4_cache_populate(lt, box);
    px_sync04_lock(&lt->cache_mu);
    if (lt->cached_ready) {
        for (size_t i = 0; i < lt->cached_len; i++) {
            px_c4_diag_simple(out, lt->cached_items[i].stage,
                lt->cached_items[i].code, lt->cached_items[i].path);
        }
        px_sync04_unlock(&lt->cache_mu);
        return;
    }
    for (size_t i = 0; i < box->diag_count; i++) {
        px_c4_diag_simple(out, box->diags[i].stage, box->diags[i].code,
            box->diags[i].path);
    }
    px_sync04_unlock(&lt->cache_mu);
}

void px_c4_lifetime_destroy(PxConfig04Lifetime *lt) {
    px_sync04_lock(&lt->mu);
    PxC4Box *box = lt->box;
    lt->box = NULL;
    px_sync04_unlock(&lt->mu);
    if (box != NULL) {
        c4_box_unref(box);
    }
    for (size_t i = 0; i < lt->len; i++) {
        c4_entry_free(&lt->entries[i]);
    }
    free(lt->entries);
    lt->entries = NULL;
    lt->len = 0;
    lt->cap = 0;
    for (size_t i = 0; i < lt->cached_len; i++) {
        free((void *)lt->cached_items[i].path);
    }
    free(lt->cached_items);
    lt->cached_items = NULL;
    lt->cached_len = 0;
    lt->cached_ready = false;
    if (lt->cache_mu_ready) {
        px_sync04_mutex_destroy(&lt->cache_mu);
        lt->cache_mu_ready = false;
    }
    if (lt->mu_ready) {
        px_sync04_mutex_destroy(&lt->mu);
        lt->mu_ready = false;
    }
}
