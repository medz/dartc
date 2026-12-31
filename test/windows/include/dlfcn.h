// Libraries that the C programs of the tests load.
#pragma once
#define WIN32_LEAN_AND_MEAN
#include <stdio.h>
#include <windows.h>

#define RTLD_NOW 0
#define RTLD_LOCAL 0
#define RTLD_NOLOAD 1

static inline void *dlopen(const char *path, int mode) {
  HMODULE library = NULL;
  if (mode != RTLD_NOLOAD) return LoadLibraryA(path);
  GetModuleHandleExA(0, path, &library);
  return library;
}

static inline void *dlsym(void *library, const char *name) {
  return (void *)GetProcAddress(library, name);
}

static inline int dlclose(void *library) { return !FreeLibrary(library); }

static inline const char *dlerror(void) {
  static char text[32];
  snprintf(text, sizeof text, "error %lu", GetLastError());
  return text;
}
