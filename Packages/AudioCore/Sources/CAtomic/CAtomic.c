#include "CAtomic.h"
#include <stdatomic.h>
#include <stdlib.h>

struct ca_atomic_int64 {
    _Atomic int64_t value;
};

ca_atomic_int64 *ca_atomic_int64_create(int64_t initial) {
    ca_atomic_int64 *a = malloc(sizeof(ca_atomic_int64));
    atomic_init(&a->value, initial);
    return a;
}

void ca_atomic_int64_destroy(ca_atomic_int64 *a) { free(a); }

int64_t ca_atomic_int64_load(const ca_atomic_int64 *a) {
    return atomic_load_explicit((_Atomic int64_t *)&a->value, memory_order_acquire);
}

void ca_atomic_int64_store(ca_atomic_int64 *a, int64_t value) {
    atomic_store_explicit(&a->value, value, memory_order_release);
}

int64_t ca_atomic_int64_add(ca_atomic_int64 *a, int64_t delta) {
    return atomic_fetch_add_explicit(&a->value, delta, memory_order_acq_rel) + delta;
}
