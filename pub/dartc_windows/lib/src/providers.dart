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
        'CreateIoCompletionPort CreateNamedPipeW CreatePipe CreateProcessW '
        'CreateSymbolicLinkW CreateThread CreateWaitableTimerExW '
        'DeleteFileW DeleteProcThreadAttributeList DeviceIoControl '
        'DiscardVirtualMemory DuplicateHandle ExitProcess ExitThread '
        'FileTimeToSystemTime FindClose FindFirstFileW FindNextFileW '
        'FlushFileBuffers '
        'FlushInstructionCache FormatMessageW FreeEnvironmentStringsW '
        'FreeLibrary GetACP GetActiveProcessorCount GetCommandLineW '
        'GetComputerNameExW GetConsoleMode GetConsoleScreenBufferInfo '
        'GetCurrentDirectoryW GetCurrentProcessId GetCurrentThreadId '
        'GetDynamicTimeZoneInformation GetEnvironmentStringsW '
        'GetExitCodeProcess GetFileAttributesW GetFileInformationByHandle '
        'GetFileInformationByHandleEx GetFileType GetFinalPathNameByHandleW '
        'GetFullPathNameW GetLastError GetModuleFileNameW '
        'GetModuleHandleExW GetOverlappedResult GetProcAddress '
        'GetProcessAffinityMask GetProcessHeap GetQueuedCompletionStatusEx '
        'GetStdHandle GetSystemTimePreciseAsFileTime GetTempPathW '
        'GetTimeZoneInformationForYear HeapAlloc HeapFree '
        'InitializeProcThreadAttributeList IsDBCSLeadByte '
        'IsProcessorFeaturePresent '
        'K32EnumProcessModules K32GetProcessMemoryInfo LoadLibraryExW '
        'LockFileEx MoveFileExW MultiByteToWideChar OpenProcess '
        'PeekNamedPipe PostQueuedCompletionStatus QueryPerformanceCounter '
        'QueryPerformanceFrequency QueueUserWorkItem ReadConsoleW '
        'ReadDirectoryChangesExW ReadFile RegisterWaitForSingleObject '
        'ReleaseSRWLockExclusive RemoveDirectoryW ResetEvent RtlFillMemory '
        'RtlMoveMemory SetConsoleCtrlHandler SetConsoleMode '
        'SetCurrentDirectoryW SetEvent SetFileInformationByHandle '
        'SetFilePointerEx SetFileTime SetThreadStackGuarantee '
        'SetWaitableTimer Sleep SleepConditionVariableSRW '
        'SystemTimeToFileTime SystemTimeToTzSpecificLocalTimeEx '
        'TerminateProcess TlsAlloc TlsGetValue TlsSetValue '
        'TryAcquireSRWLockExclusive UnlockFileEx UnregisterWaitEx '
        'UpdateProcThreadAttribute VirtualAlloc VirtualFree VirtualProtect '
        'WaitForMultipleObjects WaitForSingleObject '
        'WakeAllConditionVariable WakeConditionVariable WideCharToMultiByte '
        'WriteConsoleW WriteFile',
    'CRYPT32.dll':
        'CertAddEncodedCertificateToStore CertCloseStore '
        'CertCreateCertificateChainEngine CertFreeCertificateChain '
        'CertFreeCertificateChainEngine CertFreeCertificateContext '
        'CertGetCertificateChain CertOpenStore '
        'CertSetCertificateContextProperty CertVerifyCertificateChainPolicy '
        'CryptAcquireCertificatePrivateKey',
    'ncrypt.dll':
        'NCryptDeleteKey NCryptFreeObject NCryptImportKey '
        'NCryptOpenStorageProvider',
    'SECUR32.dll':
        'AcceptSecurityContext AcquireCredentialsHandleW ApplyControlToken '
        'DecryptMessage DeleteSecurityContext EncryptMessage '
        'FreeContextBuffer FreeCredentialsHandle InitializeSecurityContextW '
        'QueryContextAttributesW',
    // Its functions for text are those of C, in every process already.
    'ntdll.dll': 'RtlGetVersion strcmp strlen',
    'bcrypt.dll':
        'BCryptCloseAlgorithmProvider BCryptDecrypt BCryptDeriveKeyPBKDF2 '
        'BCryptDestroyKey BCryptGenRandom BCryptGenerateSymmetricKey '
        'BCryptOpenAlgorithmProvider BCryptSetProperty',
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
