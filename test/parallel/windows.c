// Observe only the child launched here, as its debugger. The system tells of
// each thread that starts and ends. No timing gate runs in a test.
#define WIN32_LEAN_AND_MEAN
#include <fcntl.h>
#include <io.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <windows.h>

static void fail(const char *what) {
  fprintf(stderr, "%s: error %lu\n", what, GetLastError());
  exit(125);
}

static HANDLE process;

static HANDLE opened(DWORD thread) {
  HANDLE result = OpenThread(THREAD_ALL_ACCESS, FALSE, thread);
  if (!result) fail("open thread");
  return result;
}

static void read_child(ULONG_PTR address, void *to, size_t bytes) {
  if (!ReadProcessMemory(process, (void *)address, to, bytes, NULL))
    fail("read");
}

// The program and its own libraries. Those of the system start other threads.
struct image {
  ULONG_PTR base;
  struct image *next;
};
static struct image *images;

static IMAGE_NT_HEADERS64 headers(ULONG_PTR base) {
  IMAGE_DOS_HEADER first;
  IMAGE_NT_HEADERS64 result;
  read_child(base, &first, sizeof first);
  read_child(base + first.e_lfanew, &result, sizeof result);
  return result;
}

static void loaded(void *base, HANDLE file) {
  char path[1024], system[MAX_PATH];
  UINT length = GetWindowsDirectoryA(system, sizeof system);
  if (!GetFinalPathNameByHandleA(file, path, sizeof path, VOLUME_NAME_DOS))
    fail("image path");
  CloseHandle(file);
  // The path starts with \\?\.
  if (!_strnicmp(path + 4, system, length)) return;
  struct image *i = malloc(sizeof *i);
  i->base = (ULONG_PTR)base;
  i->next = images;
  images = i;
}

// What the program calls here instead of the system. Nothing is mapped at
// these addresses, so each call stops at the debugger.
enum { CREATE = 0x1000, CLOCK = 0x2000, PROCESSORS = 0x3000 };

// System libraries are at the same address in every process.
static ULONG_PTR original(ULONG_PTR trap) {
  return (ULONG_PTR)GetProcAddress(GetModuleHandleA("kernel32"),
                                   trap == CREATE  ? "CreateThread"
                                   : trap == CLOCK ? "QueryPerformanceCounter"
                                                   : "GetProcessAffinityMask");
}

static void intercept(void) {
  for (struct image *i = images; i; i = i->next) {
    IMAGE_NT_HEADERS64 h = headers(i->base);
    IMAGE_DATA_DIRECTORY slots =
        h.OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IAT];
    for (DWORD at = 0; at < slots.Size; at += sizeof(ULONG_PTR)) {
      void *slot = (void *)(i->base + slots.VirtualAddress + at);
      ULONG_PTR value, trap;
      DWORD before;
      read_child((ULONG_PTR)slot, &value, sizeof value);
      if (value == original(CREATE)) trap = CREATE;
      else if (value == original(CLOCK)) trap = CLOCK;
      else if (value == original(PROCESSORS)) trap = PROCESSORS;
      else continue;
      if (!VirtualProtectEx(process, slot, 8, PAGE_READWRITE, &before) ||
          !WriteProcessMemory(process, slot, &trap, sizeof trap, NULL) ||
          !VirtualProtectEx(process, slot, 8, before, &before))
        fail("intercept");
    }
  }
}

struct worker {
  DWORD id;
  HANDLE thread;
  ULONG_PTR entry;
  ULONG64 caller, start;
  struct worker *next;
};
static struct worker *workers;
static HANDLE owner;

static ULONG64 cycles(HANDLE thread) {
  ULONG64 result;
  if (!QueryThreadCycleTime(thread, &result)) fail("cycles");
  return result;
}

static ULONG64 now(void) {
  LARGE_INTEGER result;
  QueryPerformanceCounter(&result);
  return result.QuadPart;
}

#ifdef _M_ARM64
#define ARGUMENT(c, n) (c).X[n]
#else
#define ARGUMENT(c, n) (n == 0 ? (c).Rcx : n == 1 ? (c).Rdx : (c).R8)
#endif

static void give(CONTEXT *c, ULONG_PTR result) {
#ifdef _M_ARM64
  c->X0 = result;
  c->Pc = c->Lr;
#else
  c->Rax = result;
  read_child(c->Rsp, &c->Rip, sizeof c->Rip);
  c->Rsp += 8;
#endif
}

// Whether this creation has to fail. Only helpers have small stacks. No thread
// joins an isolate.
static int refuses(ULONG_PTR stack, ULONG_PTR entry) {
  static int attempts;
  const char *failure = getenv("FAIL_CREATE");
  if (failure && ++attempts == atoi(failure)) {
    fprintf(stderr, "create failed\n");
    return 1;
  }
  if (stack == 256 * 1024) {
    struct worker *w = malloc(sizeof *w);
    *w = (struct worker){0, NULL, entry, cycles(owner), now(), workers};
    workers = w;
  }
  return 0;
}

static void answer(ULONG_PTR address, ULONG64 value) {
  if (!WriteProcessMemory(process, (void *)address, &value, sizeof value, NULL))
    fail("answer");
}

// The pool does not grow where starts are slow, as they are here. This time
// goes on as if they took none, or a millisecond.
static ULONG64 told_time(void) {
  static unsigned ticks;
  LARGE_INTEGER second;
  QueryPerformanceFrequency(&second);
  return second.QuadPart * (1 + ticks++ / 32) +
         (workers && getenv("TEST_LAG") ? second.QuadPart / 1000 : 0);
}

static void called(HANDLE thread, ULONG_PTR trap) {
  CONTEXT c = {.ContextFlags = CONTEXT_CONTROL | CONTEXT_INTEGER};
  if (!GetThreadContext(thread, &c)) fail("get registers");
  if (trap == CLOCK) {
    answer(ARGUMENT(c, 0), told_time());
    give(&c, 1);
  } else if (trap == PROCESSORS) {
    // The machine can have fewer.
    const ULONG64 mask = (1ULL << atoi(getenv("TEST_CPUS"))) - 1;
    answer(ARGUMENT(c, 1), mask);
    answer(ARGUMENT(c, 2), mask);
    give(&c, 1);
  } else if (refuses(ARGUMENT(c, 1), ARGUMENT(c, 2))) {
    give(&c, 0);
  } else {
#ifdef _M_ARM64
    c.Pc = original(CREATE);
#else
    c.Rip = original(CREATE);
#endif
  }
  if (!SetThreadContext(thread, &c)) fail("set registers");
}

static void started(DWORD id, ULONG_PTR entry) {
  struct worker *w = workers;
  while (w && (w->id || w->entry != entry)) w = w->next;
  if (!w) return;
  w->id = id;
  w->thread = opened(id);
}

static void ended(DWORD id) {
  for (struct worker **at = &workers; *at; at = &(*at)->next) {
    struct worker *w = *at;
    if (w->id != id) continue;
    fprintf(stderr, "joined %llu %llu %llu\n", cycles(owner) - w->caller,
            cycles(w->thread), now() - w->start);
    CloseHandle(w->thread);
    *at = w->next;
    free(w);
    return;
  }
}

static HANDLE launch(void) {
  // All that follows the name of this program.
  char *line = GetCommandLineA();
  char *end = *line == '"' ? strchr(line + 1, '"') + 1 : strchr(line, ' ');
  while (*end == ' ') ++end;
  STARTUPINFOA start = {
      .cb = sizeof start,
      .dwFlags = STARTF_USESTDHANDLES,
      .hStdInput = GetStdHandle(STD_INPUT_HANDLE),
      .hStdOutput = GetStdHandle(STD_OUTPUT_HANDLE),
      .hStdError = GetStdHandle(STD_ERROR_HANDLE),
  };
  PROCESS_INFORMATION child;
  if (!CreateProcessA(NULL, end, NULL, NULL, TRUE,
                      DEBUG_ONLY_THIS_PROCESS, NULL, NULL,
                      &start, &child))
    fail("launch");
  CloseHandle(child.hThread);
  return child.hProcess;
}

int main(void) {
  _setmode(_fileno(stderr), _O_BINARY);
  HANDLE child = launch();
  int prepared = 0;
  for (;;) {
    DEBUG_EVENT event;
    if (!WaitForDebugEvent(&event, INFINITE)) fail("wait");
    DWORD status = DBG_CONTINUE;
    switch (event.dwDebugEventCode) {
    case CREATE_PROCESS_DEBUG_EVENT:
      process = event.u.CreateProcessInfo.hProcess;
      owner = opened(event.dwThreadId);
      loaded(event.u.CreateProcessInfo.lpBaseOfImage,
             event.u.CreateProcessInfo.hFile);
      break;
    case LOAD_DLL_DEBUG_EVENT:
      loaded(event.u.LoadDll.lpBaseOfDll, event.u.LoadDll.hFile);
      break;
    case CREATE_THREAD_DEBUG_EVENT:
      started(event.dwThreadId,
              (ULONG_PTR)event.u.CreateThread.lpStartAddress);
      break;
    case EXIT_THREAD_DEBUG_EVENT:
      ended(event.dwThreadId);
      break;
    case EXCEPTION_DEBUG_EVENT: {
      const EXCEPTION_RECORD *e = &event.u.Exception.ExceptionRecord;
      const ULONG_PTR at = (ULONG_PTR)e->ExceptionAddress;
      if (!prepared && e->ExceptionCode == EXCEPTION_BREAKPOINT) {
        // The loader stops here once it has bound the imports.
        prepared = 1;
        intercept();
      } else if (at == CREATE || at == CLOCK || at == PROCESSORS) {
        HANDLE thread = opened(event.dwThreadId);
        called(thread, at);
        CloseHandle(thread);
      } else {
        status = DBG_EXCEPTION_NOT_HANDLED;
      }
      break;
    }
    case EXIT_PROCESS_DEBUG_EVENT:
      if (workers) fail("missing join");
      ContinueDebugEvent(event.dwProcessId, event.dwThreadId, status);
      // Its file can be deleted from then on.
      WaitForSingleObject(child, INFINITE);
      return event.u.ExitProcess.dwExitCode;
    }
    ContinueDebugEvent(event.dwProcessId, event.dwThreadId, status);
  }
}
