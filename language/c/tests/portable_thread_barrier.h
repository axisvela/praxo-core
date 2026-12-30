#ifndef PRAXO_TEST_PORTABLE_THREAD_BARRIER_H
#define PRAXO_TEST_PORTABLE_THREAD_BARRIER_H

#include <assert.h>
#include <pthread.h>

typedef struct {
    pthread_mutex_t mutex;
    pthread_cond_t changed;
    unsigned participants;
    unsigned waiting;
    unsigned generation;
} PxTestThreadBarrier;

static void px_test_barrier_init(PxTestThreadBarrier *barrier,
        unsigned participants) {
    assert(participants > 0);
    assert(pthread_mutex_init(&barrier->mutex, NULL) == 0);
    assert(pthread_cond_init(&barrier->changed, NULL) == 0);
    barrier->participants = participants;
    barrier->waiting = 0;
    barrier->generation = 0;
}

static void px_test_barrier_wait(PxTestThreadBarrier *barrier) {
    assert(pthread_mutex_lock(&barrier->mutex) == 0);
    unsigned generation = barrier->generation;
    if (++barrier->waiting == barrier->participants) {
        barrier->waiting = 0;
        barrier->generation++;
        assert(pthread_cond_broadcast(&barrier->changed) == 0);
    } else {
        while (generation == barrier->generation) {
            assert(pthread_cond_wait(&barrier->changed, &barrier->mutex) == 0);
        }
    }
    assert(pthread_mutex_unlock(&barrier->mutex) == 0);
}

static void px_test_barrier_destroy(PxTestThreadBarrier *barrier) {
    assert(pthread_cond_destroy(&barrier->changed) == 0);
    assert(pthread_mutex_destroy(&barrier->mutex) == 0);
}

#endif
