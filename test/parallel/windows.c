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

// Nothing is mapped here, so a call of it stops at the debugger.
static const ULONG_PTR trap = 0x1000;

static FARPROC create(void) {
  return GetProcAddress(GetModuleHandleA("kernel32"), "CreateThread");
}

// System libraries are at the same address in every process.
static void intercept(void) {
  const ULONG_PTR target = (ULONG_PTR)create();
  for (struct image *i = images; i; i = i->next) {
    IMAGE_NT_HEADERS64 h = headers(i->base);
    IMAGE_DATA_DIRECTORY slots =
        h.OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IAT];
    for (DWORD at = 0; at < slots.Size; at += sizeof target) {
      void *slot = (void *)(i->base + slots.VirtualAddress + at);
      ULONG_PTR value;
      DWORD before;
      read_child((ULONG_PTR)slot, &value, sizeof value);
      if (value != target) continue;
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

// Let the creation go on, or return null to its caller if this is the one that
// has to fail. Only helpers have small stacks. No thread joins an isolate.
static void creating(HANDLE thread) {
  static int attempts;
  CONTEXT c = {.ContextFlags = CONTEXT_CONTROL | CONTEXT_INTEGER};
  if (!GetThreadContext(thread, &c)) fail("get registers");
#ifdef _M_ARM64
  const ULONG_PTR stack = c.X1, entry = c.X2;
#else
  const ULONG_PTR stack = c.Rdx, entry = c.R8;
#endif
  const char *failure = getenv("FAIL_CREATE");
  const int refused = failure && ++attempts == atoi(failure);
  if (refused) {
    fprintf(stderr, "create failed\n");
  } else if (stack == 256 * 1024) {
    struct worker *w = malloc(sizeof *w);
    *w = (struct worker){0, NULL, entry, cycles(owner), now(), workers};
    workers = w;
  }
#ifdef _M_ARM64
  if (refused) c.X0 = 0;
  c.Pc = refused ? c.Lr : (ULONG_PTR)create();
#else
  if (refused) {
    c.Rax = 0;
    read_child(c.Rsp, &c.Rip, sizeof c.Rip);
    c.Rsp += 8;
  } else {
    c.Rip = (ULONG_PTR)create();
  }
#endif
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
                      DEBUG_ONLY_THIS_PROCESS | CREATE_SUSPENDED, NULL, NULL,
                      &start, &child))
    fail("launch");
  // The program gets the first processors, or all if there are fewer.
  DWORD_PTR mask, all;
  GetProcessAffinityMask(child.hProcess, &mask, &all);
  DWORD_PTR few = ((DWORD_PTR)1 << atoi(getenv("TEST_CPUS"))) - 1;
  if (!SetProcessAffinityMask(child.hProcess, all & few)) fail("affinity");
  ResumeThread(child.hThread);
  return child.hProcess;
}

int main(void) {
  _setmode(_fileno(stderr), _O_BINARY);
  HANDLE child = launch();
  int prepared = 0;
  for (;;) {
    DEBUG_EVENT event;
    if (!WaitForDebugEvent(&event, INFINITE)) fail("wait");
    DWORD answer = DBG_CONTINUE;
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
      if (!prepared && e->ExceptionCode == EXCEPTION_BREAKPOINT) {
        // The loader stops here once it has bound the imports.
        prepared = 1;
        intercept();
      } else if ((ULONG_PTR)e->ExceptionAddress == trap) {
        HANDLE thread = opened(event.dwThreadId);
        creating(thread);
        CloseHandle(thread);
      } else {
        answer = DBG_EXCEPTION_NOT_HANDLED;
      }
      break;
    }
    case EXIT_PROCESS_DEBUG_EVENT:
      if (workers) fail("missing join");
      ContinueDebugEvent(event.dwProcessId, event.dwThreadId, answer);
      // Its file can be deleted from then on.
      WaitForSingleObject(child, INFINITE);
      return event.u.ExitProcess.dwExitCode;
    }
    ContinueDebugEvent(event.dwProcessId, event.dwThreadId, answer);
  }
}
