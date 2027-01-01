part of '../dartc_windows.dart';

/// The library of the system that each function comes from, as its reference
/// page names it, and the name of the function there.
(String, String) _provider(String function) {
  if (isInputImport(function)) {
    // Names of functions can have the sign too.
    final place = importedName(function), at = place.lastIndexOf('@');
    return (place.substring(at + 1), place.substring(0, at));
  }
  return (
    _providers[function] ??
        (throw ImageError('No library of Windows provides $function.')),
    function,
  );
}

final _providers = {
  for (final MapEntry(key: library, value: functions) in const {
    'KERNEL32.dll':
        'AcquireSRWLockExclusive AddVectoredExceptionHandler CancelIoEx '
        'CloseHandle CreateDirectoryW CreateEventW CreateFileW '
        'CreateIoCompletionPort CreateNamedPipeW CreatePipe CreateProcessW '
        'CreateSymbolicLinkW CreateThread CreateWaitableTimerExW '
        'DeleteFileW DeleteProcThreadAttributeList DeviceIoControl '
        'DiscardVirtualMemory DuplicateHandle ExitProcess ExitThread '
        'FileTimeToSystemTime FindClose FindFirstFileW FindNextFileW '
        'FlsAlloc FlsFree FlsGetValue FlsSetValue FlushFileBuffers '
        'FlushInstructionCache FormatMessageW FreeEnvironmentStringsW '
        'FreeLibrary FreeLibraryAndExitThread GetACP GetActiveProcessorCount GetCommandLineW '
        'GetComputerNameExW GetConsoleMode GetConsoleScreenBufferInfo '
        'GetCurrentDirectoryW GetCurrentProcessId GetCurrentThreadId '
        'GetDynamicTimeZoneInformation GetEnvironmentStringsW '
        'GetExitCodeProcess GetFileAttributesW GetFileInformationByHandle '
        'GetFileInformationByHandleEx GetFileType GetFinalPathNameByHandleW '
        'GetFullPathNameW GetLastError GetModuleFileNameW '
        'GetModuleHandleExW GetModuleHandleW GetOverlappedResult GetProcAddress '
        'GetProcessAffinityMask GetProcessHeap GetQueuedCompletionStatusEx '
        'GetStdHandle GetSystemTimePreciseAsFileTime GetTempPathW '
        'GetTimeZoneInformationForYear HeapAlloc HeapFree '
        'InitializeProcThreadAttributeList IsDBCSLeadByte '
        'K32EnumProcessModules K32GetProcessMemoryInfo LoadLibraryExW '
        'LockFileEx MoveFileExW MultiByteToWideChar OpenProcess '
        'PeekNamedPipe PostQueuedCompletionStatus QueryPerformanceCounter '
        'QueryPerformanceFrequency QueueUserWorkItem ReadConsoleW '
        'ReadDirectoryChangesExW ReadFile RegisterWaitForSingleObject '
        'ReleaseSRWLockExclusive RemoveDirectoryW ResetEvent RtlFillMemory '
        'RtlMoveMemory SetConsoleCtrlHandler SetConsoleMode '
        'SetCurrentDirectoryW SetEvent SetFileAttributesW '
        'SetFileInformationByHandle SetFilePointerEx SetFileTime SetThreadStackGuarantee '
        'SetWaitableTimer Sleep SleepConditionVariableSRW '
        'SystemTimeToFileTime SystemTimeToTzSpecificLocalTimeEx '
        'TerminateProcess TlsAlloc TlsGetValue TlsSetValue '
        'TryAcquireSRWLockExclusive UnlockFileEx UnregisterWaitEx '
        'UpdateProcThreadAttribute VirtualAlloc VirtualFree VirtualProtect '
        'VirtualQuery '
        'WaitForMultipleObjects WaitForSingleObject '
        'WakeAllConditionVariable WakeConditionVariable WideCharToMultiByte '
        'WriteConsoleW WriteFile',
    // Its functions for text are those of C, in every process already.
    'ntdll.dll': 'RtlGetVersion strcmp strlen',
    'api-ms-win-core-synch-l1-2-0.dll':
        'WaitOnAddress WakeByAddressAll WakeByAddressSingle',
    'bcrypt.dll': 'BCryptGenRandom',
    'DNSAPI.dll': 'DnsFree DnsQuery_W',
    'IPHLPAPI.DLL': 'GetAdaptersAddresses',
    'WS2_32.dll':
        'ProcessSocketNotifications WSADuplicateSocketW WSAIoctl WSAPoll '
        'WSASocketW WSAStartup accept bind closesocket connect getpeername '
        'getsockname getsockopt ioctlsocket listen recvfrom sendto '
        'setsockopt shutdown',
  }.entries)
    for (final function in functions.split(' ')) function: library,
};
