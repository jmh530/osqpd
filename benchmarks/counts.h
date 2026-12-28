/* Only the allocation experiment links these counters into libosqp. */
#ifndef OSQPD_COUNTS_H
#define OSQPD_COUNTS_H
typedef struct {
    unsigned long long calls, bytes, live;
} NativeCounts;

NativeCounts osqpd_counts(void);
#endif
