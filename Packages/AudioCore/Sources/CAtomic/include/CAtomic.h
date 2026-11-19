#ifndef CATOMIC_H
#define CATOMIC_H

#include <stdint.h>

/// macOS 14 沒有 Swift 的 Synchronization.Atomic，用 C11 stdatomic 包一層給 render thread 用。
typedef struct ca_atomic_int64 ca_atomic_int64;

ca_atomic_int64 *ca_atomic_int64_create(int64_t initial);
void ca_atomic_int64_destroy(ca_atomic_int64 *a);
int64_t ca_atomic_int64_load(const ca_atomic_int64 *a);
void ca_atomic_int64_store(ca_atomic_int64 *a, int64_t value);
/// 回傳加完之後的值。
int64_t ca_atomic_int64_add(ca_atomic_int64 *a, int64_t delta);

#endif
