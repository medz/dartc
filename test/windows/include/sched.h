// Lets another thread go on, for a compiler whose library has no such name.
#pragma once
#define WIN32_LEAN_AND_MEAN
#include <windows.h>

static inline int sched_yield(void) { return !SwitchToThread(); }
