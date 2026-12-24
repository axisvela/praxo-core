#include "config04_lifetime.h"

#include <stdlib.h>

static char *c4_lease_strdup(const char *text) {
    const char *src = text == NULL ? "" : text;
    size_t n = strlen(src) + 1;
    char *out = malloc(n);
    if (out != NULL) {
        memcpy(out, src, n);
    }
    return out;
}

PxConfig04Lease *px_c4_lease_create(bool (*close_transport)(void *, void *),
        void *host_ctx) {
    PxConfig04Lease *lease = calloc(1, sizeof(*lease));
    if (lease == NULL) {
        return NULL;
    }
    if (!px_sync04_mutex_init(&lease->mu)) {
        free(lease);
        return NULL;
    }
    if (!px_sync04_cond_init(&lease->cv)) {
        px_sync04_mutex_destroy(&lease->mu);
        free(lease);
        return NULL;
    }
    atomic_init(&lease->refs, 1);
    lease->close_ok = true;
    lease->close_transport = close_transport;
    lease->host_ctx = host_ctx;
    return lease;
}

void px_c4_lease_ref(PxConfig04Lease *lease) {
    if (lease != NULL) {
        atomic_fetch_add_explicit(&lease->refs, 1, memory_order_relaxed);
    }
}

void px_c4_lease_unref(PxConfig04Lease *lease) {
    if (lease == NULL) {
        return;
    }
    if (atomic_fetch_sub_explicit(&lease->refs, 1, memory_order_acq_rel) != 1) {
        return;
    }
    px_sync04_cond_destroy(&lease->cv);
    px_sync04_mutex_destroy(&lease->mu);
    free(lease->open_id);
    free(lease->open_binding);
    free(lease);
}

int px_c4_lease_close_run(PxConfig04Lease *lease, long long deadline_ms) {
    if (lease == NULL) {
        return 1;
    }
    for (;;) {
        px_sync04_lock(&lease->mu);
        lease->closing = true;
        px_sync04_broadcast(&lease->cv);
        if (!lease->open_done) {
            long long rem = deadline_ms - px_sync04_now_ms();
            if (rem <= 0) {
                px_sync04_unlock(&lease->mu);
                return -1;
            }
            px_sync04_wait_ms(&lease->cv, &lease->mu, rem);
            px_sync04_unlock(&lease->mu);
            continue;
        }
        if (lease->resource == NULL) {
            px_sync04_unlock(&lease->mu);
            return 1;
        }
        if (!lease->close_started) {
            lease->close_started = true;
            px_sync04_unlock(&lease->mu);
            bool ok = lease->close_transport != NULL
                && lease->close_transport(lease->resource, lease->host_ctx);
            px_sync04_lock(&lease->mu);
            lease->close_ok = ok;
            lease->close_done = true;
            px_sync04_broadcast(&lease->cv);
            px_sync04_unlock(&lease->mu);
            return ok ? 1 : 0;
        }
        if (lease->close_done) {
            bool ok = lease->close_ok;
            px_sync04_unlock(&lease->mu);
            return ok ? 1 : 0;
        }
        long long rem = deadline_ms - px_sync04_now_ms();
        if (rem <= 0) {
            px_sync04_unlock(&lease->mu);
            return -1;
        }
        px_sync04_wait_ms(&lease->cv, &lease->mu, rem);
        px_sync04_unlock(&lease->mu);
    }
}

static PX_SYNC04_THREAD_RET c4_lease_open_thread(void *arg) {
    PxConfig04Lease *lease = arg;
    void *resource = lease->open_transport(lease->open_id, lease->open_binding,
        lease->open_host_ctx);
    px_sync04_lock(&lease->mu);
    lease->resource = resource;
    lease->open_done = true;
    bool close_now = lease->closing && resource != NULL
        && !lease->close_started;
    if (close_now) {
        lease->close_started = true;
    }
    px_sync04_broadcast(&lease->cv);
    px_sync04_unlock(&lease->mu);
    if (close_now) {
        bool ok = lease->close_transport != NULL
            && lease->close_transport(resource, lease->host_ctx);
        px_sync04_lock(&lease->mu);
        lease->close_ok = ok;
        lease->close_done = true;
        px_sync04_broadcast(&lease->cv);
        px_sync04_unlock(&lease->mu);
    }
    px_c4_lease_unref(lease);
    PX_SYNC04_THREAD_EXIT();
}

bool px_c4_lease_start_open(PxConfig04Lease *lease,
        void *(*open_fn)(const char *, const char *, void *), void *open_ctx,
        const char *id, const char *binding) {
    if (lease == NULL || open_fn == NULL) {
        return false;
    }
    lease->open_transport = open_fn;
    lease->open_host_ctx = open_ctx;
    lease->open_id = c4_lease_strdup(id);
    lease->open_binding = c4_lease_strdup(binding);
    if (lease->open_id == NULL || lease->open_binding == NULL) {
        px_sync04_lock(&lease->mu);
        lease->open_done = true;
        px_sync04_broadcast(&lease->cv);
        px_sync04_unlock(&lease->mu);
        return false;
    }
    px_c4_lease_ref(lease);
    PxSyncThread thread;
    memset(&thread, 0, sizeof(thread));
    if (!px_sync04_thread_start(&thread, c4_lease_open_thread, lease)) {
        px_sync04_lock(&lease->mu);
        lease->open_done = true;
        px_sync04_broadcast(&lease->cv);
        px_sync04_unlock(&lease->mu);
        px_c4_lease_unref(lease);
        return false;
    }
    px_sync04_thread_detach(&thread);
    return true;
}

