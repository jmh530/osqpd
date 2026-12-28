/* GNU ld --wrap redirects only references in the instrumented OSQP library.
 * This experiment runs on one thread. Count requested bytes, not heap sizes. */
#include <stdlib.h>
#include "counts.h"

static NativeCounts stats;

NativeCounts osqpd_counts(void) { return stats; }

void *__real_malloc(size_t);
void *__real_calloc(size_t, size_t);
void *__real_realloc(void *, size_t);
void __real_free(void *);

void *__wrap_malloc(size_t size) {
    void *p = __real_malloc(size);
    stats.calls++;
    stats.bytes += size;
    if (p) stats.live++;
    return p;
}

void *__wrap_calloc(size_t n, size_t size) {
    void *p = __real_calloc(n, size);
    stats.calls++;
    stats.bytes += n * size;
    if (p) stats.live++;
    return p;
}

void *__wrap_realloc(void *old, size_t size) {
    int existing = old != NULL;
    void *p = __real_realloc(old, size);
    stats.calls++;
    stats.bytes += size;
    if (!existing && p) stats.live++;
    if (existing && !size && !p) stats.live--; /* glibc realloc(p, 0) */
    return p;
}

void __wrap_free(void *p) {
    if (p) stats.live--;
    __real_free(p);
}
