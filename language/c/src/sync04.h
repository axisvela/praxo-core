#ifndef PRAXO_SYNC04_H
#define PRAXO_SYNC04_H

#if !defined(_WIN32) && !defined(_POSIX_C_SOURCE)
#define _POSIX_C_SOURCE 200809L
#endif

#include <stdbool.h>
#include <stddef.h>
#include <time.h>

#if defined(_WIN32)
#include <windows.h>
#include <process.h>
#else
#include <pthread.h>
#endif

#if defined(_WIN32)
#define PX_SYNC04_THREAD_RET unsigned __stdcall
#define PX_SYNC04_THREAD_EXIT() return 0
typedef unsigned (__stdcall *PxSyncThreadFn)(void *arg);
typedef struct {
    HANDLE handle;
    unsigned int tid;
} PxSyncThread;
typedef struct {
    CRITICAL_SECTION cs;
} PxSyncMutex;
typedef struct {
    CONDITION_VARIABLE cv;
} PxSyncCond;
#else
#define PX_SYNC04_THREAD_RET void *
#define PX_SYNC04_THREAD_EXIT() return NULL
typedef void *(*PxSyncThreadFn)(void *arg);
typedef struct {
    pthread_t tid;
    bool started;
} PxSyncThread;
typedef struct {
    pthread_mutex_t m;
} PxSyncMutex;
typedef struct {
    pthread_cond_t c;
} PxSyncCond;
#endif

static inline long long px_sync04_now_ms(void) {
#if defined(_WIN32)
    FILETIME ft;
    ULARGE_INTEGER ticks;
    GetSystemTimeAsFileTime(&ft);
    ticks.LowPart = ft.dwLowDateTime;
    ticks.HighPart = ft.dwHighDateTime;
    return (long long)((ticks.QuadPart - 116444736000000000ULL) / 10000ULL);
#else
    struct timespec ts;
    if (clock_gettime(CLOCK_REALTIME, &ts) != 0) {
        return 0;
    }
    return (long long)ts.tv_sec * 1000LL + (long long)(ts.tv_nsec / 1000000L);
#endif
}

static inline void px_sync04_sleep_ms(long long ms) {
    if (ms <= 0) {
        return;
    }
#if defined(_WIN32)
    Sleep((DWORD)ms);
#else
    struct timespec req;
    req.tv_sec = (time_t)(ms / 1000);
    req.tv_nsec = (long)(ms % 1000) * 1000000L;
    nanosleep(&req, NULL);
#endif
}

static inline bool px_sync04_mutex_init(PxSyncMutex *m) {
    if (m == NULL) {
        return false;
    }
#if defined(_WIN32)
    InitializeCriticalSection(&m->cs);
    return true;
#else
    return pthread_mutex_init(&m->m, NULL) == 0;
#endif
}

static inline void px_sync04_mutex_destroy(PxSyncMutex *m) {
    if (m == NULL) {
        return;
    }
#if defined(_WIN32)
    DeleteCriticalSection(&m->cs);
#else
    pthread_mutex_destroy(&m->m);
#endif
}

static inline void px_sync04_lock(PxSyncMutex *m) {
#if defined(_WIN32)
    EnterCriticalSection(&m->cs);
#else
    pthread_mutex_lock(&m->m);
#endif
}

static inline void px_sync04_unlock(PxSyncMutex *m) {
#if defined(_WIN32)
    LeaveCriticalSection(&m->cs);
#else
    pthread_mutex_unlock(&m->m);
#endif
}

static inline bool px_sync04_cond_init(PxSyncCond *c) {
    if (c == NULL) {
        return false;
    }
#if defined(_WIN32)
    InitializeConditionVariable(&c->cv);
    return true;
#else
    return pthread_cond_init(&c->c, NULL) == 0;
#endif
}

static inline void px_sync04_cond_destroy(PxSyncCond *c) {
    if (c == NULL) {
        return;
    }
#if !defined(_WIN32)
    pthread_cond_destroy(&c->c);
#else
    (void)c;
#endif
}

static inline void px_sync04_signal(PxSyncCond *c) {
#if defined(_WIN32)
    WakeConditionVariable(&c->cv);
#else
    pthread_cond_signal(&c->c);
#endif
}

static inline void px_sync04_broadcast(PxSyncCond *c) {
#if defined(_WIN32)
    WakeAllConditionVariable(&c->cv);
#else
    pthread_cond_broadcast(&c->c);
#endif
}

static inline void px_sync04_wait(PxSyncCond *c, PxSyncMutex *m) {
#if defined(_WIN32)
    SleepConditionVariableCS(&c->cv, &m->cs, INFINITE);
#else
    pthread_cond_wait(&c->c, &m->m);
#endif
}

static inline bool px_sync04_wait_ms(PxSyncCond *c, PxSyncMutex *m, long long ms) {
    if (ms <= 0) {
        return false;
    }
#if defined(_WIN32)
    return SleepConditionVariableCS(&c->cv, &m->cs, (DWORD)ms) != 0;
#else
    long long target = px_sync04_now_ms() + ms;
    struct timespec ts;
    ts.tv_sec = (time_t)(target / 1000);
    ts.tv_nsec = (long)(target % 1000) * 1000000L;
    return pthread_cond_timedwait(&c->c, &m->m, &ts) == 0;
#endif
}

static inline bool px_sync04_thread_start(PxSyncThread *t, PxSyncThreadFn fn,
        void *arg) {
    if (t == NULL || fn == NULL) {
        return false;
    }
#if defined(_WIN32)
    t->handle = (HANDLE)_beginthreadex(NULL, 0, fn, arg, 0, &t->tid);
    return t->handle != NULL && t->handle != (HANDLE)-1;
#else
    if (pthread_create(&t->tid, NULL, fn, arg) != 0) {
        t->started = false;
        return false;
    }
    t->started = true;
    return true;
#endif
}

static inline void px_sync04_thread_detach(PxSyncThread *t) {
    if (t == NULL) {
        return;
    }
#if defined(_WIN32)
    if (t->handle != NULL) {
        CloseHandle(t->handle);
        t->handle = NULL;
    }
#else
    if (t->started) {
        pthread_detach(t->tid);
        t->started = false;
    }
#endif
}

static inline void px_sync04_thread_join(PxSyncThread *t) {
    if (t == NULL) {
        return;
    }
#if defined(_WIN32)
    if (t->handle != NULL) {
        WaitForSingleObject(t->handle, INFINITE);
        CloseHandle(t->handle);
        t->handle = NULL;
    }
#else
    if (t->started) {
        pthread_join(t->tid, NULL);
        t->started = false;
    }
#endif
}

#endif
