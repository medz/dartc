part of '../dartc_windows.dart';

/// Where Windows has the function that code of C calls [name], as the name and
/// the library there, or null if nothing here tells. A wrong guess would keep
/// the program from starting.
String? _placeInWindows(String name, CoffMachine machine) {
  final other = _otherNames[name] ?? name;
  // Code for ARM64 calls `_setjmpex`, and its library has no other.
  if (machine == .arm64 && other == '__intrinsic_setjmp') return null;
  if (_ofC.contains(other)) return '$other@ucrtbase.dll';
  if (_ofPosix.contains(other)) return '_$other@ucrtbase.dll';
  final library = _ofCode[other] ?? _providers[other];
  return library == null ? null : '$other@$library';
}

/// All that [_placeInWindows] can give.
Iterable<String> placesInWindows(CoffMachine machine) => {
  ..._otherNames.keys,
  ..._ofC,
  ..._ofPosix,
  ..._ofCode.keys,
}.map((name) => _placeInWindows(name, machine)).nonNulls;

/// What compilers call by other names than the system does.
const _otherNames = {
  '_setjmp': '__intrinsic_setjmp',
  '_setjmpex': '__intrinsic_setjmpex',
  '___chkstk_ms': '__chkstk',
  // It checks the cookie of a frame first, and then does the same.
  '__GSHandlerCheck_SEH': '__C_specific_handler',
};

/// What the C library of Windows 10 exports that code can use without the part
/// of it that other linkers add to a program. GCC gives a `long double` more
/// bytes than the library does, so no function with one is here.
final _ofC =
    ('abort abs acos acosf acosh acoshf asctime asctime_s asin asinf '
            'asinh asinhf atan atan2 atan2f atanf atanh atanhf atof atoi '
            'atol atoll strtoll strtoull wcstoll wcstoull '
            'bsearch bsearch_s btowc c16rtomb c32rtomb cabs cabsf '
            'cacos cacosf cacosh cacoshf calloc carg cargf casin casinf '
            'casinh casinhf catan catanf catanh catanhf cbrt cbrtf ccos '
            'ccosf ccosh ccoshf ceil ceilf cexp cexpf cimag cimagf clearerr '
            'clearerr_s clock clog clog10 clog10f clogf conj conjf copysign '
            'copysignf cos cosf cosh coshf cpow cpowf cproj cprojf creal '
            'crealf csin csinf csinh csinhf csqrt csqrtf ctan ctanf ctanh '
            'ctanhf div erf erfc erfcf erff exit exp exp2 exp2f expf expm1 '
            'expm1f fabs fclose fdim fdimf feclearexcept fegetenv '
            'fegetexceptflag fegetround feholdexcept feof ferror fesetenv '
            'fesetexceptflag fesetround fetestexcept fflush fgetc fgetpos '
            'fgets fgetwc fgetws floor floorf fma fmaf fmax fmaxf fmin '
            'fminf fmod fmodf fopen fopen_s fputc fputs fputwc fputws fread '
            'fread_s free freopen freopen_s frexp fseek fsetpos ftell '
            'fwrite getc getchar getenv getenv_s gets gets_s getwc getwchar '
            'hypot ilogb ilogbf imaxabs imaxdiv isalnum isalpha isblank '
            'iscntrl isdigit isgraph isleadbyte islower isprint ispunct '
            'isspace isupper iswalnum iswalpha iswascii iswblank iswcntrl '
            'iswctype iswdigit iswgraph iswlower iswprint iswpunct iswspace '
            'iswupper iswxdigit isxdigit labs ldexp ldiv lgamma lgammaf '
            'llabs lldiv llrint llrintf llround llroundf localeconv log '
            'log10 log10f log1p log1pf log2 log2f logb logbf logf longjmp '
            'lrint lrintf lround lroundf malloc mblen mbrlen mbrtoc16 '
            'mbrtoc32 mbrtowc mbsrtowcs mbsrtowcs_s mbstowcs mbstowcs_s '
            'mbtowc memchr memcmp memcpy memcpy_s memmove memmove_s memset '
            'modf modff nan nanf nearbyint nearbyintf nextafter nextafterf '
            'norm normf perror pow powf putc putchar puts putwc putwchar '
            'qsort qsort_s quick_exit raise rand rand_s realloc remainder '
            'remainderf remove remquo remquof rename rewind rint rintf '
            'round roundf scalbln scalblnf scalbn scalbnf setbuf setlocale '
            'setvbuf signal sin sinf sinh sinhf sqrt sqrtf srand strcat '
            'strcat_s strchr strcmp strcoll strcpy strcpy_s strcspn '
            'strerror strerror_s strftime strlen strncat strncat_s strncmp '
            'strncpy strncpy_s strnlen strpbrk strrchr strspn strstr strtod '
            'strtof strtoimax strtok strtok_s strtol strtoul strtoumax '
            'strxfrm system tan tanf tanh tanhf tgamma tgammaf tmpfile '
            'tmpfile_s tmpnam tmpnam_s tolower toupper towctrans towlower '
            'towupper trunc truncf ungetc ungetwc wcrtomb wcrtomb_s wcscat '
            'wcscat_s wcschr wcscmp wcscoll wcscpy wcscpy_s wcscspn '
            'wcsftime wcslen wcsncat wcsncat_s wcsncmp wcsncpy wcsncpy_s '
            'wcsnlen wcspbrk wcsrchr wcsrtombs wcsrtombs_s wcsspn wcsstr '
            'wcstod wcstof wcstoimax wcstok wcstok_s wcstol wcstombs '
            'wcstombs_s wcstoul wcstoumax wcsxfrm wctob wctomb wctomb_s '
            'wctrans wctype wmemcpy_s wmemmove_s _Exit _abs64 _access '
            '_access_s _aligned_free _aligned_malloc _aligned_msize '
            '_aligned_realloc _assert _atodbl _atoflt _atoi64 _beginthread '
            '_beginthreadex _byteswap_uint64 _byteswap_ulong '
            '_byteswap_ushort _cabs _cgetws _cgetws_s _chdir _chdrive '
            '_chgsign _chgsignf _chmod _chsize _chsize_s _clearfp _close '
            '_commit _configthreadlocale _control87 _controlfp _controlfp_s '
            '_copysign _copysignf _cputws _creat _create_locale _ctime64 '
            '_cwait _dclass _difftime64 _dtest _dup _dup2 _dupenv_s _ecvt '
            '_ecvt_s _endthread _endthreadex _eof _errno _exit _expand '
            '_fclose_nolock _fcloseall _fcvt _fcvt_s _fdclass _fdopen '
            '_fdtest _fflush_nolock _fgetc_nolock _fgetchar _fgetwc_nolock '
            '_fgetwchar _filelength _filelengthi64 _fileno _findclose '
            '_findfirst64 _findnext64 _finite _finitef _flushall _fpclass '
            '_fpreset _fputc_nolock _fputchar _fputwc_nolock '
            '_fputwchar _fread_nolock _fread_nolock_s _free_locale '
            '_fseek_nolock _fseeki64 _fseeki64_nolock _fsopen _fstat64 '
            '_ftell_nolock _ftelli64 _ftelli64_nolock _ftime64 _ftime64_s '
            '_fullpath _futime64 _fwrite_nolock _gcvt _gcvt_s '
            '_get_current_locale _get_daylight _get_doserrno _get_dstbias '
            '_get_errno _get_fmode _get_invalid_parameter_handler '
            '_get_osfhandle _get_pgmptr _get_stream_buffer_pointers '
            '_get_thread_local_invalid_parameter_handler _get_timezone '
            '_get_tzname _get_wpgmptr _getc_nolock _getch _getch_nolock '
            '_getche _getche_nolock _getcwd _getdcwd _getdiskfree '
            '_getmaxstdio _getmbcp _getpid _getw _getwc_nolock _getwch '
            '_getwch_nolock _getwche _getwche_nolock _getws _getws_s '
            '_gmtime64 _gmtime64_s _heapchk _heapmin _hypot _hypotf _i64toa '
            '_i64toa_s _i64tow _i64tow_s _initterm '
            '_invalid_parameter_noinfo _invalid_parameter_noinfo_noreturn '
            '_isatty _isctype _isnan _itoa _itoa_s _itow _itow_s '
            '_j0 _j1 _jn _kbhit _ldclass _ldexp _ldtest _lfind _lfind_s '
            '_localtime64 _localtime64_s _lock_file _locking _logb _logbf '
            '_lrotl _lrotr _lsearch _lsearch_s _lseek _lseeki64 _ltoa '
            '_ltoa_s _ltow _ltow_s _makepath _makepath_s _memccpy _memicmp '
            '_mkdir _mkgmtime64 _mktemp _mktemp_s _mktime64 _msize '
            '_nextafter _open _open_osfhandle _pclose _pipe '
            '_popen _putc_nolock _putch _putch_nolock _putenv _putenv_s '
            '_putw _putwc_nolock _putwch _putwch_nolock _putws _read '
            '_recalloc _rmdir _rmtmp _rotl _rotl64 _rotr _rotr64 _scalb '
            '_searchenv _searchenv_s _seh_filter_exe '
            '_set_abort_behavior _set_controlfp _set_doserrno _set_errno '
            '_set_fmode _set_invalid_parameter_handler '
            '_set_thread_local_invalid_parameter_handler _setmaxstdio '
            '_setmbcp _setmode _sopen _sopen_s _splitpath _splitpath_s '
            '_stat64 _stat64i32 _fstat64i32 _findfirst64i32 _findnext64i32 '
            '_wstat64i32 _wfindfirst64i32 _wfindnext64i32 _resetstkoflw '
            '_statusfp _strdup _strerror _strerror_s _stricmp _stricoll '
            '_strlwr _strlwr_s _strnicmp _strnicoll _strnset _strnset_s '
            '_strrev _strset _strset_s _strtoi64 _strtoui64 _strupr '
            '_strupr_s _swab _tell _telli64 _tempnam _time64 '
            '_timespec32_get _timespec64_get _tolower _toupper _tzset '
            '_ui64toa _ui64toa_s _ui64tow _ui64tow_s _ultoa _ultoa_s _ultow '
            '_ultow_s _umask _umask_s _ungetc_nolock _ungetch '
            '_ungetch_nolock _ungetwc_nolock _ungetwch _ungetwch_nolock '
            '_unlink _unlock_file _utime64 _waccess _waccess_s _wassert '
            '_wchdir _wchmod _wcreat _wcreate_locale _wcsdup _wcserror '
            '_wcserror_s _wcsicmp _wcsicoll _wcslwr _wcslwr_s _wcsnicmp '
            '_wcsnicoll _wcsnset _wcsnset_s _wcsrev _wcsset _wcsset_s '
            '_wcstoi64 _wcstoui64 _wcsupr _wcsupr_s _wctype _wdupenv_s '
            '_wfdopen _wfindfirst64 _wfindnext64 _wfopen _wfopen_s '
            '_wfreopen _wfreopen_s _wfsopen _wfullpath _wgetcwd _wgetdcwd '
            '_wgetenv _wgetenv_s _wmakepath _wmakepath_s _wmkdir _wmktemp '
            '_wmktemp_s _wopen _wperror _wpopen _wputenv _wputenv_s '
            '_wremove _wrename _write _wrmdir _wsearchenv _wsearchenv_s '
            '_wsetlocale _wsopen _wsopen_s _wsplitpath _wsplitpath_s '
            '_wstat64 _wsystem _wtof _wtoi _wtoi64 _wtol _wtoll _wunlink '
            '_wutime64 _y0 _y1 _yn __C_specific_handler __acrt_iob_func '
            '__daylight __doserrno __dstbias __fpe_flt_rounds '
            '__intrinsic_setjmp __intrinsic_setjmpex __isascii __p___argc '
            '__p___argv __p___wargv __p__commode __p__environ __p__fmode '
            '__p__pgmptr __p__wenviron __pctype_func __pwctype_func '
            '__stdio_common_vfprintf __stdio_common_vfprintf_s '
            '__stdio_common_vfscanf __stdio_common_vfwprintf '
            '__stdio_common_vfwprintf_s __stdio_common_vfwscanf '
            '__stdio_common_vsnprintf_s __stdio_common_vsnwprintf_s '
            '__stdio_common_vsprintf __stdio_common_vsprintf_s '
            '__stdio_common_vsscanf __stdio_common_vswprintf '
            '__stdio_common_vswprintf_s __stdio_common_vswscanf __strncnt '
            '__sys_errlist __sys_nerr __threadhandle __threadid __timezone '
            '__toascii __tzname __wcserror __wcsncnt ___lc_codepage_func '
            '___lc_locale_name_func ___mb_cur_max_func __report_gsfailure')
        .split(' ')
        .toSet();

/// What it exports with an underscore in front.
final _ofPosix =
    ('access chdir chgsign chmod chsize close creat cwait dup dup2 '
            'ecvt eof execl execle execlp execlpe execv execve execvp execvpe '
            'fcvt fdopen fgetchar fgetwchar filelength fileno finite fpclass '
            'fputchar fputwchar gcvt getch getche getcwd getpid getw heapwalk '
            'isatty itoa j0 j1 jn kbhit lfind lsearch lseek ltoa memccpy '
            'memicmp mkdir mktemp open pclose popen putch putenv putw read '
            'rmdir rmtmp searchenv setmode sopen spawnl spawnle spawnlp '
            'spawnlpe spawnv spawnve spawnvp spawnvpe strdup stricmp stricoll '
            'strlwr strnicmp strnset strrev strset strupr swab tell tempnam '
            'tzset umask ungetch unlink wcsdup wcsicmp wcsicoll wcslwr '
            'wcsnicmp wcsnset wcsrev wcsset wcsupr wpopen write y0 y1 yn')
        .split(' ')
        .toSet();

/// Other functions of the system.
final _ofCode = {
  for (final MapEntry(key: library, value: functions) in const {
    'KERNEL32.dll':
        'AcquireSRWLockShared AddDllDirectory AllocConsole AreFileApisANSI '
        'AssignProcessToJobObject AttachConsole CancelIo CloseThreadpoolTimer '
        'CompareFileTime CompareStringOrdinal CompareStringW ConnectNamedPipe '
        'ConvertFiberToThread ConvertThreadToFiberEx CopyFileA CopyFileW '
        'CreateDirectoryA CreateEventA CreateFiberEx CreateFileA '
        'CreateFileMappingA CreateFileMappingW CreateHardLinkW '
        'CreateJobObjectW CreateMutexA CreateMutexW CreateNamedPipeA '
        'CreateProcessA CreateSemaphoreA CreateSemaphoreW '
        'CreateThreadpoolTimer CreateTimerQueueTimer CreateToolhelp32Snapshot '
        'CreateWaitableTimerW DebugBreak DeleteCriticalSection DeleteFiber '
        'DeleteFileA DeleteTimerQueueTimer DisableThreadLibraryCalls '
        'DisconnectNamedPipe EnterCriticalSection ExpandEnvironmentStringsA '
        'ExpandEnvironmentStringsW FileTimeToLocalFileTime '
        'FillConsoleOutputAttribute FillConsoleOutputCharacterA '
        'FillConsoleOutputCharacterW FindFirstFileA FindFirstFileExW '
        'FindNextFileA FindResourceW FlushConsoleInputBuffer FlushViewOfFile '
        'FormatMessageA FreeConsole GetActiveProcessorGroupCount '
        'GetCommandLineA GetComputerNameA GetComputerNameW GetConsoleCP '
        'GetConsoleCursorInfo GetConsoleOutputCP GetConsoleTitleW '
        'GetConsoleWindow GetCurrentDirectoryA GetCurrentProcess '
        'GetCurrentProcessorNumber GetCurrentThread GetDiskFreeSpaceA '
        'GetDiskFreeSpaceExW GetDiskFreeSpaceW GetDriveTypeA GetDriveTypeW '
        'GetEnvironmentVariableA GetEnvironmentVariableW GetExitCodeThread '
        'GetFileAttributesA GetFileAttributesExA GetFileAttributesExW '
        'GetFileSize GetFileSizeEx GetFileTime GetFullPathNameA '
        'GetHandleInformation GetLocalTime GetLocaleInfoA GetLocaleInfoEx '
        'GetLocaleInfoW GetLogicalDrives GetLogicalProcessorInformation '
        'GetLogicalProcessorInformationEx GetLongPathNameW GetModuleFileNameA '
        'GetModuleHandleA GetModuleHandleExA GetNativeSystemInfo '
        'GetNumberOfConsoleInputEvents GetOEMCP GetPriorityClass '
        'GetProcessHandleCount GetProcessHeaps GetProcessId '
        'GetProcessIoCounters GetProcessTimes GetProductInfo '
        'GetQueuedCompletionStatus GetShortPathNameW GetStartupInfoA '
        'GetStartupInfoW GetStringTypeW GetSystemDirectoryA '
        'GetSystemDirectoryW GetSystemInfo GetSystemTime '
        'GetSystemTimeAdjustment GetSystemTimeAsFileTime GetTempFileNameA '
        'GetTempFileNameW GetTempPathA GetThreadContext GetThreadId '
        'GetThreadLocale GetThreadPriority GetThreadTimes GetTickCount '
        'GetTickCount64 GetTimeZoneInformation GetUserDefaultLCID '
        'GetUserDefaultLangID GetUserDefaultLocaleName '
        'GetUserDefaultUILanguage GetVersion GetVersionExA GetVersionExW '
        'GetVolumeInformationA GetVolumeInformationW GetVolumePathNameW '
        'GetWindowsDirectoryA GetWindowsDirectoryW GlobalAlloc GlobalFree '
        'GlobalLock GlobalMemoryStatus GlobalMemoryStatusEx GlobalUnlock '
        'HeapCompact HeapCreate HeapDestroy HeapQueryInformation HeapReAlloc '
        'HeapSetInformation HeapSize HeapValidate InitOnceBeginInitialize '
        'InitOnceComplete InitOnceExecuteOnce InitializeConditionVariable '
        'InitializeCriticalSection InitializeCriticalSectionAndSpinCount '
        'InitializeCriticalSectionEx InitializeSListHead InitializeSRWLock '
        'InterlockedFlushSList InterlockedPopEntrySList '
        'InterlockedPushEntrySList IsDebuggerPresent '
        'IsProcessorFeaturePresent IsValidCodePage IsWow64Process '
        'K32EnumProcesses K32GetMappedFileNameW K32GetModuleBaseNameW '
        'K32GetModuleFileNameExW K32GetModuleInformation LCMapStringEx '
        'LCMapStringW LeaveCriticalSection LoadLibraryA LoadLibraryExA '
        'LoadLibraryW LoadResource LocalAlloc LocalFileTimeToFileTime '
        'LocalFree LockFile LockResource MapViewOfFile MapViewOfFileEx '
        'Module32FirstW Module32NextW MoveFileA MoveFileExA MoveFileW '
        'OpenEventA OpenFileMappingA OpenFileMappingW OpenMutexA '
        'OpenSemaphoreA OpenThread OutputDebugStringA OutputDebugStringW '
        'PeekConsoleInputW PrefetchVirtualMemory Process32First '
        'Process32FirstW Process32Next Process32NextW QueryDepthSList '
        'QueryFullProcessImageNameW QueryInformationJobObject '
        'QueryThreadCycleTime QueryUnbiasedInterruptTime QueueUserAPC '
        'RaiseException ReOpenFile ReadConsoleA ReadConsoleInputW '
        'ReadDirectoryChangesW ReadFileEx ReadFileScatter ReadProcessMemory '
        'ReleaseMutex ReleaseSRWLockShared ReleaseSemaphore RemoveDirectoryA '
        'RemoveVectoredExceptionHandler ReplaceFileW ResumeThread '
        'RtlAddFunctionTable RtlCaptureContext RtlCaptureStackBackTrace '
        'RtlDeleteFunctionTable RtlLookupFunctionEntry RtlUnwind RtlUnwindEx '
        'RtlVirtualUnwind ScrollConsoleScreenBufferW SearchPathA SearchPathW '
        'SetConsoleCP SetConsoleCursorInfo SetConsoleCursorPosition '
        'SetConsoleOutputCP SetConsoleTextAttribute SetConsoleTitleW '
        'SetCurrentDirectoryA SetDefaultDllDirectories SetDllDirectoryW '
        'SetEndOfFile SetEnvironmentVariableA SetEnvironmentVariableW '
        'SetErrorMode SetFileAttributesA SetFileCompletionNotificationModes '
        'SetFilePointer SetFileValidData SetHandleInformation '
        'SetInformationJobObject SetLastError SetNamedPipeHandleState '
        'SetPriorityClass SetProcessAffinityMask SetSystemFileCacheSize '
        'SetThreadAffinityMask SetThreadDescription SetThreadExecutionState '
        'SetThreadGroupAffinity SetThreadIdealProcessor SetThreadPriority '
        'SetThreadpoolTimer SetUnhandledExceptionFilter SetWaitableTimerEx '
        'SignalObjectAndWait SizeofResource SleepConditionVariableCS SleepEx '
        'SuspendThread SwitchToFiber SwitchToThread TerminateJobObject '
        'TerminateThread Thread32First Thread32Next TlsFree '
        'TryAcquireSRWLockShared TryEnterCriticalSection '
        'UnhandledExceptionFilter UnlockFile UnmapViewOfFile UnregisterWait '
        'VerSetConditionMask VerifyVersionInfoA VerifyVersionInfoW '
        'VirtualAllocEx VirtualLock VirtualProtectEx VirtualQueryEx '
        'VirtualUnlock WaitForMultipleObjectsEx WaitForSingleObjectEx '
        'WaitForThreadpoolTimerCallbacks WaitNamedPipeA WaitNamedPipeW '
        'Wow64DisableWow64FsRedirection Wow64RevertWow64FsRedirection '
        'WriteConsoleA WriteConsoleInputW WriteConsoleOutputW WriteFileEx '
        'WriteFileGather WriteProcessMemory lstrcatA lstrcmpA lstrcmpW '
        'lstrcmpiA lstrcmpiW lstrcpyA lstrcpyW lstrcpynA lstrcpynW lstrlenA '
        'lstrlenW',
    'ADVAPI32.dll':
        'AdjustTokenPrivileges AllocateAndInitializeSid CheckTokenMembership '
        'ConvertSidToStringSidW CopySid CryptAcquireContextA '
        'CryptAcquireContextW CryptCreateHash CryptDecrypt CryptDestroyHash '
        'CryptDestroyKey CryptEncrypt CryptGenRandom CryptGetHashParam '
        'CryptHashData CryptImportKey CryptReleaseContext '
        'DeregisterEventSource EqualSid FreeSid GetLengthSid '
        'GetTokenInformation GetUserNameA GetUserNameW '
        'ImpersonateLoggedOnUser InitializeSecurityDescriptor '
        'LookupAccountSidW LookupPrivilegeValueA LookupPrivilegeValueW '
        'OpenProcessToken OpenThreadToken RegCloseKey RegCreateKeyExA '
        'RegCreateKeyExW RegDeleteKeyW RegDeleteValueW RegEnumKeyExA '
        'RegEnumKeyExW RegEnumValueW RegGetValueW RegNotifyChangeKeyValue '
        'RegOpenKeyExA RegOpenKeyExW RegQueryInfoKeyW RegQueryValueExA '
        'RegQueryValueExW RegSetValueExA RegSetValueExW RegisterEventSourceA '
        'RegisterEventSourceW ReportEventA ReportEventW RevertToSelf '
        'SetSecurityDescriptorDacl SystemFunction036',
    'WS2_32.dll':
        'FreeAddrInfoW GetAddrInfoW GetNameInfoW InetNtopW InetPtonW '
        'WSAAddressToStringA WSAAddressToStringW WSAAsyncSelect WSACleanup '
        'WSACloseEvent WSACreateEvent WSADuplicateSocketA '
        'WSAEnumNetworkEvents WSAEnumProtocolsW WSAEventSelect '
        'WSAGetLastError WSAGetOverlappedResult WSARecv WSARecvFrom '
        'WSAResetEvent WSASend WSASendTo WSASetEvent WSASetLastError '
        'WSASocketA WSAStringToAddressA WSAStringToAddressW '
        'WSAWaitForMultipleEvents __WSAFDIsSet freeaddrinfo getaddrinfo '
        'gethostbyaddr gethostbyname gethostname getnameinfo getprotobyname '
        'getprotobynumber getservbyname getservbyport htonl htons inet_addr '
        'inet_ntoa inet_ntop inet_pton ntohl ntohs recv select send',
    'bcrypt.dll':
        'BCryptCloseAlgorithmProvider BCryptCreateHash BCryptDecrypt '
        'BCryptDestroyHash BCryptDestroyKey BCryptEncrypt BCryptFinishHash '
        'BCryptGenerateSymmetricKey BCryptGetProperty BCryptHashData '
        'BCryptImportKeyPair BCryptOpenAlgorithmProvider BCryptSetProperty '
        'BCryptVerifySignature',
    'CRYPT32.dll':
        'CertAddCertificateContextToStore CertCloseStore '
        'CertCreateCertificateContext CertDuplicateCertificateContext '
        'CertEnumCertificatesInStore CertFindCertificateInStore '
        'CertFindExtension CertFreeCertificateChain '
        'CertFreeCertificateChainEngine CertFreeCertificateContext '
        'CertGetCertificateChain CertGetCertificateContextProperty '
        'CertGetEnhancedKeyUsage CertGetIntendedKeyUsage CertGetNameStringA '
        'CertGetNameStringW CertOpenStore CertOpenSystemStoreA '
        'CertOpenSystemStoreW CertVerifyCertificateChainPolicy '
        'CryptDecodeObjectEx CryptQueryObject CryptStringToBinaryA '
        'CryptStringToBinaryW',
    'USER32.dll':
        'CharLowerBuffW CharUpperBuffW CloseClipboard DefWindowProcW '
        'DestroyWindow DispatchMessageA DispatchMessageW GetClipboardData '
        'GetDesktopWindow GetMessageA GetMessageW GetProcessWindowStation '
        'GetSystemMetrics GetUserObjectInformationW MapVirtualKeyW '
        'MessageBoxA MessageBoxW OpenClipboard PeekMessageA PeekMessageW '
        'PostMessageW PostThreadMessageW SendMessageW TranslateMessage',
    'SHELL32.dll':
        'CommandLineToArgvW SHGetFolderPathA SHGetFolderPathW '
        'SHGetKnownFolderPath ShellExecuteA ShellExecuteExW ShellExecuteW',
    'ole32.dll':
        'CoCreateGuid CoCreateInstance CoInitialize CoInitializeEx '
        'CoTaskMemAlloc CoTaskMemFree CoUninitialize StringFromGUID2',
    'WINMM.dll': 'timeBeginPeriod timeEndPeriod timeGetTime',
    'IPHLPAPI.DLL':
        'CancelMibChangeNotify2 ConvertInterfaceIndexToLuid '
        'ConvertInterfaceLuidToNameA ConvertInterfaceLuidToNameW FreeMibTable '
        'GetAdaptersInfo GetBestRoute2 GetIpForwardTable2 GetNetworkParams '
        'NotifyIpInterfaceChange if_indextoname if_nametoindex',
    'USERENV.dll': 'GetUserProfileDirectoryW',
    'VERSION.dll': 'GetFileVersionInfoSizeW GetFileVersionInfoW VerQueryValueW',
    'ntdll.dll':
        'NtClose NtCreateFile NtDeviceIoControlFile NtQueryDirectoryFile '
        'NtQueryInformationFile NtQueryInformationProcess '
        'NtQueryInformationThread NtQueryObject NtQuerySystemInformation '
        'NtQueryVolumeInformationFile NtReadFile NtSetInformationFile '
        'NtWriteFile RtlGetLastNtStatus RtlNtStatusToDosError __chkstk',
  }.entries)
    for (final function in functions.split(' ')) function: library,
};
