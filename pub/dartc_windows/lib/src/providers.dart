part of '../dartc_windows.dart';

/// The library of the system that each function comes from, as its reference
/// page names it.
String _provider(String function) =>
    _providers[function] ??
    (throw ImageError('No library of Windows provides $function.'));

final _providers = {
  for (final MapEntry(key: library, value: functions) in const {
    'KERNEL32.dll':
        'AcquireSRWLockExclusive AddVectoredExceptionHandler CloseHandle '
        'CreateThread ExitProcess FreeLibrary GetActiveProcessorCount '
        'GetConsoleMode GetModuleFileNameW GetModuleHandleExW '
        'GetProcAddress K32EnumProcessModules LoadLibraryExW '
        'GetCurrentThreadId GetLastError GetProcessAffinityMask '
        'GetProcessHeap GetStdHandle GetSystemTimePreciseAsFileTime '
        'HeapAlloc HeapFree MultiByteToWideChar QueryPerformanceCounter '
        'QueryPerformanceFrequency ReleaseSRWLockExclusive RtlFillMemory '
        'RtlMoveMemory SetThreadStackGuarantee SleepConditionVariableSRW '
        'TerminateProcess TryAcquireSRWLockExclusive VirtualAlloc '
        'VirtualFree WaitForSingleObject WakeAllConditionVariable '
        'WakeConditionVariable WideCharToMultiByte WriteConsoleW WriteFile',
    'api-ms-win-crt-string-l1-1-0.dll': 'strcmp strlen',
    'api-ms-win-crt-runtime-l1-1-0.dll':
        '__p___argc __p___wargv _configure_wide_argv',
  }.entries)
    for (final function in functions.split(' ')) function: library,
};
