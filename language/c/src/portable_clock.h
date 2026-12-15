#ifndef PRAXO_PORTABLE_CLOCK_H
#define PRAXO_PORTABLE_CLOCK_H

#include <time.h>

#if defined(_WIN32)
#include <windows.h>

/* MinGW's <time.h> does not always declare timespec_get/TIME_UTC, so use the
 * Windows API: FILETIME is 100ns intervals since 1601-01-01 UTC. */
static inline long long px_now_ns(void) {
    FILETIME filetime;
    ULARGE_INTEGER value;
    GetSystemTimeAsFileTime(&filetime);
    value.LowPart = filetime.dwLowDateTime;
    value.HighPart = filetime.dwHighDateTime;
    unsigned long long ticks = value.QuadPart - 116444736000000000ULL;
    return (long long)(ticks * 100ULL);
}
#else
static inline long long px_now_ns(void) {
#if defined(CLOCK_REALTIME)
    {
        struct timespec now;
        if (clock_gettime(CLOCK_REALTIME, &now) == 0) {
            return (long long)now.tv_sec * 1000000000LL
                + (long long)now.tv_nsec;
        }
    }
#endif
#if defined(TIME_UTC) && !defined(__ANDROID__)
    {
        struct timespec now;
        if (timespec_get(&now, TIME_UTC) == TIME_UTC) {
            return (long long)now.tv_sec * 1000000000LL
                + (long long)now.tv_nsec;
        }
    }
#endif
    return (long long)time(NULL) * 1000000000LL;
}
#endif

#endif
