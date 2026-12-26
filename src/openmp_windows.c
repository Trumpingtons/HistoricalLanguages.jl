/* Copyright (c) 2026 Antonio Saragga
 * SPDX-License-Identifier: MIT
 *
 * LFortran's parallel loops call the functions of GNU's OpenMP, which LLVM's library of OpenMP also has on macOS and
 * Linux, but not on Windows. These are those of parallel regions, atomic, critical and barrier, by the library's own;
 * loops with a schedule other than the usual one are not among them. Linked with each program on Windows. */

#ifdef _MSC_VER
#include <intrin.h>
__declspec(dllimport) int __stdcall SwitchToThread(void);
#define WAIT() SwitchToThread()
#define TAKEN(name) _InterlockedCompareExchangePointer((void *volatile *)(name), (void *)name, 0)
#define FREE(name) _InterlockedExchangePointer((void *volatile *)(name), 0)
#else
#include <sched.h>
#define WAIT() sched_yield()
#define TAKEN(name) __sync_val_compare_and_swap(name, (void *)0, (void *)name)
#define FREE(name) __sync_lock_release(name)
#endif

typedef struct { int reserved_1, flags, reserved_2, reserved_3; const char *source; } place;
typedef int lock[8];

int __kmpc_global_thread_num(place *);
void __kmpc_push_num_threads(place *, int, int);
void __kmpc_fork_call(place *, int, void (*)(int *, int *, ...), ...);
void __kmpc_critical(place *, int, lock *);
void __kmpc_end_critical(place *, int, lock *);
void __kmpc_barrier(place *, int);

static place here = {0, 2, 0, 0, ";unknown;unknown;0;0;;"};
static lock atomic_lock, critical_lock;

static void one_thread(int *thread, int *bound, void (*body)(void *), void *data) { body(data); }

void GOMP_parallel(void (*body)(void *), void *data, unsigned threads, unsigned flags) {
	if (threads > 0) __kmpc_push_num_threads(&here, __kmpc_global_thread_num(&here), (int)threads);
	__kmpc_fork_call(&here, 2, (void (*)(int *, int *, ...))one_thread, body, data);
}

void GOMP_atomic_start(void) { __kmpc_critical(&here, __kmpc_global_thread_num(&here), &atomic_lock); }
void GOMP_atomic_end(void) { __kmpc_end_critical(&here, __kmpc_global_thread_num(&here), &atomic_lock); }
void GOMP_critical_start(void) { __kmpc_critical(&here, __kmpc_global_thread_num(&here), &critical_lock); }
void GOMP_critical_end(void) { __kmpc_end_critical(&here, __kmpc_global_thread_num(&here), &critical_lock); }
/* Each named section has a variable of its own, which holds zero while no thread is inside. */
void GOMP_critical_name_start(void **name) { while (TAKEN(name)) WAIT(); }
void GOMP_critical_name_end(void **name) { FREE(name); }

void GOMP_barrier(void) { __kmpc_barrier(&here, __kmpc_global_thread_num(&here)); }
