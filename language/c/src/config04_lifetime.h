#ifndef PRAXO_CONFIG04_LIFETIME_H
#define PRAXO_CONFIG04_LIFETIME_H

#include "config04_internal.h"
#include "sync04.h"

#include <stdatomic.h>

typedef struct PxConfig04Lease PxConfig04Lease;

struct PxConfig04Lease {
    PxSyncMutex mu;
    PxSyncCond cv;
    atomic_int refs;
    bool open_done;
    bool closing;
    bool close_started;
    bool close_done;
    bool close_ok;
    void *resource;
    bool (*close_transport)(void *transport, void *ctx);
    void *host_ctx;
    void *(*open_transport)(const char *id, const char *binding, void *ctx);
    void *open_host_ctx;
    char *open_id;
    char *open_binding;
};

typedef enum {
    PX_C4_ENTRY_LEASE = 0,
    PX_C4_ENTRY_EXTENSION = 1
} PxConfig04EntryKind;

typedef struct {
    int kind;
    PxConfig04Lease *lease;
    void *resource;
    PxConfig04ExtensionPlan plan;
    bool (*extension_cleanup)(const PxConfig04ExtensionPlan *plan,
        void *installed, void *ctx);
    void *host_ctx;
    const char *path;
} PxConfig04LifetimeEntry;

typedef struct {
    PxConfig04LifetimeEntry *entries;
    size_t len;
    size_t cap;
    int open_timeout_ms;
    int cleanup_timeout_ms;
    PxSyncMutex mu;
    bool mu_ready;
    void *box;
    PxSyncMutex cache_mu;
    bool cache_mu_ready;
    bool cached_ready;
    PxConfig04Diagnostic *cached_items;
    size_t cached_len;
} PxConfig04Lifetime;

bool px_c4_lifetime_init(PxConfig04Lifetime *lt, int open_timeout_ms,
    int cleanup_timeout_ms);
void px_c4_lifetime_destroy(PxConfig04Lifetime *lt);

PxConfig04Lease *px_c4_lease_create(bool (*close_transport)(void *, void *),
    void *host_ctx);
void px_c4_lease_ref(PxConfig04Lease *lease);
void px_c4_lease_unref(PxConfig04Lease *lease);
int px_c4_lease_close_run(PxConfig04Lease *lease, long long deadline_ms);
bool px_c4_lease_start_open(PxConfig04Lease *lease,
    void *(*open_fn)(const char *, const char *, void *), void *open_ctx,
    const char *id, const char *binding);

bool px_c4_lifetime_add_lease(PxConfig04Lifetime *lt,
    PxConfig04Lease *lease, const char *path);
bool px_c4_lifetime_add_extension(PxConfig04Lifetime *lt,
    void *installed, const PxConfig04ExtensionPlan *plan,
    bool (*cleanup_fn)(const PxConfig04ExtensionPlan *, void *, void *),
    void *host_ctx, const char *path);

void px_c4_lifetime_cleanup(PxConfig04Lifetime *lt, int timeout_ms,
    PxConfig04DiagBuilder *out);

#endif
