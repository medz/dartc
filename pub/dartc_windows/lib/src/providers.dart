part of '../dartc_windows.dart';

/// The library of the system that each function comes from, as its reference
/// page names it.
String _provider(String function) =>
    _providers[function] ??
    (throw ImageError('No library of Windows provides $function.'));

final _providers = {
  for (final MapEntry(key: library, value: functions) in const {
    'KERNEL32.dll':
        'AcquireSRWLockExclusive AddVectoredExceptionHandler CancelIoEx '
        'CloseHandle CreateDirectoryW CreateEventW CreateFileW '
        'CreateIoCompletionPort CreateNamedPipeW CreatePipe '
        'CreateSymbolicLinkW CreateThread CreateWaitableTimerExW '
        'DeleteFileW DeviceIoControl ExitProcess ExitThread FileTimeToSystemTime '
        'FindClose FindFirstFileW FindNextFileW FlushFileBuffers '
        'FormatMessageW FreeEnvironmentStringsW FreeLibrary '
        'GetActiveProcessorCount GetCommandLineW GetComputerNameExW '
        'GetConsoleMode GetConsoleScreenBufferInfo GetCurrentDirectoryW '
        'GetCurrentProcessId GetCurrentThreadId '
        'GetDynamicTimeZoneInformation GetEnvironmentStringsW '
        'GetFileAttributesW GetFileInformationByHandle '
        'GetFileInformationByHandleEx GetFileType GetFinalPathNameByHandleW '
        'GetFullPathNameW GetLastError GetModuleFileNameW '
        'GetModuleHandleExW GetOverlappedResult GetProcAddress '
        'GetProcessAffinityMask GetProcessHeap GetQueuedCompletionStatusEx '
        'GetStdHandle GetSystemTimePreciseAsFileTime GetTempPathW '
        'GetTimeZoneInformationForYear HeapAlloc HeapFree '
        'K32EnumProcessModules K32GetProcessMemoryInfo LoadLibraryExW '
        'LockFileEx MoveFileExW MultiByteToWideChar PeekNamedPipe '
        'PostQueuedCompletionStatus QueryPerformanceCounter '
        'QueryPerformanceFrequency ReadConsoleW ReadFile '
        'RegisterWaitForSingleObject ReleaseSRWLockExclusive '
        'RemoveDirectoryW ResetEvent RtlFillMemory RtlMoveMemory '
        'SetConsoleMode SetCurrentDirectoryW SetEvent '
        'SetFileInformationByHandle SetFilePointerEx SetFileTime '
        'SetThreadStackGuarantee SetWaitableTimer SleepConditionVariableSRW '
        'SystemTimeToFileTime SystemTimeToTzSpecificLocalTimeEx '
        'TerminateProcess TlsAlloc TlsGetValue TlsSetValue TryAcquireSRWLockExclusive UnlockFileEx '
        'UnregisterWaitEx VirtualAlloc VirtualFree WaitForMultipleObjects '
        'WaitForSingleObject WakeAllConditionVariable WakeConditionVariable '
        'WideCharToMultiByte WriteConsoleW WriteFile',
    'ntdll.dll': 'RtlGetVersion',
    'bcrypt.dll': 'BCryptGenRandom',
    'api-ms-win-crt-string-l1-1-0.dll': 'strcmp strlen',
    'api-ms-win-crt-runtime-l1-1-0.dll':
        '__p___argc __p___wargv _configure_wide_argv',
  }.entries)
    for (final function in functions.split(' ')) function: library,
};
