part of 'system.dart';

// The functions of the Windows API, as their reference pages declare them.
// Addresses are integers, because the memory behind them may belong to the
// collector. The linker binds each to its library.

@Native<Uint32 Function()>(symbol: 'GetLastError', isLeaf: true)
external int _lastError();

@Native<Int32 Function(IntPtr)>(symbol: 'CloseHandle', isLeaf: true)
external int _closeHandle(int handle);

@Native<IntPtr Function(Uint32)>(symbol: 'GetStdHandle', isLeaf: true)
external int _standardHandle(int number);

@Native<Int32 Function(Uint32, Uint32, IntPtr, Int32, IntPtr, Int32)>(
  symbol: 'MultiByteToWideChar',
  isLeaf: true,
)
external int _multiByteToWide(
  int page,
  int flags,
  int from,
  int count,
  int to,
  int size,
);

@Native<
  Int32 Function(Uint32, Uint32, IntPtr, Int32, IntPtr, Int32, IntPtr, IntPtr)
>(symbol: 'WideCharToMultiByte', isLeaf: true)
external int _wideToMultiByte(
  int page,
  int flags,
  int from,
  int count,
  int to,
  int size,
  int standard,
  int used,
);

@Native<
  Uint32 Function(Uint32, IntPtr, Uint32, Uint32, IntPtr, Uint32, IntPtr)
>(symbol: 'FormatMessageW', isLeaf: true)
external int _formatMessage(
  int flags,
  int source,
  int code,
  int language,
  int to,
  int size,
  int arguments,
);

@Native<
  IntPtr Function(IntPtr, Uint32, Uint32, IntPtr, Uint32, Uint32, IntPtr)
>(symbol: 'CreateFileW', isLeaf: true)
external int _createFile(
  int path,
  int access,
  int sharing,
  int security,
  int disposition,
  int flags,
  int template,
);

@Native<Int32 Function(IntPtr, IntPtr, Uint32, IntPtr, IntPtr)>(
  symbol: 'ReadFile',
  isLeaf: true,
)
external int _readFile(int file, int to, int count, int done, int overlapped);

/// Writes as `write` of C does, from this package's runtime. A console gets
/// text and no bytes.
@Native<IntPtr Function(IntPtr, IntPtr, IntPtr)>(symbol: 'write', isLeaf: true)
external int _writeBytes(int file, int from, int count);

/// How many processors the program can use, from this package's runtime.
@Native<IntPtr Function(IntPtr)>(symbol: 'sysconf', isLeaf: true)
external int _configured(int name);

@Native<Int32 Function(IntPtr, Int64, IntPtr, Uint32)>(
  symbol: 'SetFilePointerEx',
  isLeaf: true,
)
external int _setFilePointer(int file, int distance, int result, int from);

@Native<Int32 Function(IntPtr, Int32, IntPtr, Uint32)>(
  symbol: 'SetFileInformationByHandle',
  isLeaf: true,
)
external int _setFileInformation(int file, int kind, int from, int size);

@Native<Int32 Function(IntPtr, Int32, IntPtr, Uint32)>(
  symbol: 'GetFileInformationByHandleEx',
  isLeaf: true,
)
external int _fileInformation(int file, int kind, int to, int size);

@Native<Int32 Function(IntPtr, IntPtr)>(
  symbol: 'GetFileInformationByHandle',
  isLeaf: true,
)
external int _fileFacts(int file, int to);

@Native<Uint32 Function(IntPtr)>(symbol: 'GetFileType', isLeaf: true)
external int _fileType(int file);

@Native<Int32 Function(IntPtr)>(symbol: 'FlushFileBuffers', isLeaf: true)
external int _flushFile(int file);

@Native<Int32 Function(IntPtr, Uint32, Uint32, Uint32, Uint32, IntPtr)>(
  symbol: 'LockFileEx',
  isLeaf: true,
)
external int _lockFile(
  int file,
  int flags,
  int reserved,
  int low,
  int high,
  int overlapped,
);

@Native<Int32 Function(IntPtr, Uint32, Uint32, Uint32, IntPtr)>(
  symbol: 'UnlockFileEx',
  isLeaf: true,
)
external int _unlockFile(
  int file,
  int reserved,
  int low,
  int high,
  int overlapped,
);

@Native<Int32 Function(IntPtr, IntPtr, IntPtr, IntPtr)>(
  symbol: 'SetFileTime',
  isLeaf: true,
)
external int _setFileTime(int file, int created, int accessed, int written);

@Native<Int32 Function(IntPtr)>(symbol: 'DeleteFileW', isLeaf: true)
external int _deleteFile(int path);

@Native<Int32 Function(IntPtr)>(symbol: 'RemoveDirectoryW', isLeaf: true)
external int _removeDirectory(int path);

@Native<Int32 Function(IntPtr, IntPtr)>(
  symbol: 'CreateDirectoryW',
  isLeaf: true,
)
external int _createDirectory(int path, int security);

@Native<Int32 Function(IntPtr, IntPtr, Uint32)>(
  symbol: 'MoveFileExW',
  isLeaf: true,
)
external int _moveFile(int from, int to, int flags);

@Native<Uint32 Function(IntPtr)>(symbol: 'GetFileAttributesW', isLeaf: true)
external int _fileAttributes(int path);

@Native<Int32 Function(IntPtr, Uint32)>(
  symbol: 'SetFileAttributesW',
  isLeaf: true,
)
external int _setFileAttributes(int path, int attributes);

@Native<Uint8 Function(IntPtr, IntPtr, Uint32)>(
  symbol: 'CreateSymbolicLinkW',
  isLeaf: true,
)
external int _createLink(int path, int target, int flags);

@Native<
  Int32 Function(IntPtr, Uint32, IntPtr, Uint32, IntPtr, Uint32, IntPtr, IntPtr)
>(symbol: 'DeviceIoControl', isLeaf: true)
external int _controlDevice(
  int file,
  int code,
  int input,
  int inputSize,
  int output,
  int outputSize,
  int done,
  int overlapped,
);

@Native<Uint32 Function(IntPtr, IntPtr, Uint32, Uint32)>(
  symbol: 'GetFinalPathNameByHandleW',
  isLeaf: true,
)
external int _finalPath(int file, int to, int size, int flags);

@Native<Uint32 Function(IntPtr, Uint32, IntPtr, IntPtr)>(
  symbol: 'GetFullPathNameW',
  isLeaf: true,
)
external int _fullPath(int path, int size, int to, int name);

@Native<Int32 Function(IntPtr)>(symbol: 'SetCurrentDirectoryW', isLeaf: true)
external int _setCurrentDirectory(int path);

@Native<Uint32 Function(Uint32, IntPtr)>(
  symbol: 'GetCurrentDirectoryW',
  isLeaf: true,
)
external int _currentDirectory(int size, int to);

@Native<Uint32 Function(Uint32, IntPtr)>(symbol: 'GetTempPathW', isLeaf: true)
external int _temporaryPath(int size, int to);

@Native<IntPtr Function(IntPtr, IntPtr)>(symbol: 'FindFirstFileW', isLeaf: true)
external int _findFirst(int pattern, int to);

@Native<Int32 Function(IntPtr, IntPtr)>(symbol: 'FindNextFileW', isLeaf: true)
external int _findNext(int search, int to);

@Native<Int32 Function(IntPtr)>(symbol: 'FindClose', isLeaf: true)
external int _findClose(int search);

@Native<Uint32 Function()>(symbol: 'GetCurrentProcessId', isLeaf: true)
external int _currentProcessId();

@Native<Void Function(Uint32)>(symbol: 'ExitProcess')
external void _exitProcess(int status);

/// The same from any thread, also one that belongs to no isolate.
@Native<Void Function(Uint32)>(symbol: 'ExitProcess', isLeaf: true)
external void _exitAtOnce(int status);

@Native<IntPtr Function()>(symbol: 'GetEnvironmentStringsW', isLeaf: true)
external int _environmentStrings();

@Native<Int32 Function(IntPtr)>(symbol: 'FreeEnvironmentStringsW', isLeaf: true)
external int _freeEnvironment(int strings);

@Native<IntPtr Function()>(symbol: 'GetCommandLineW', isLeaf: true)
external int _commandLine();

@Native<Uint32 Function(IntPtr, IntPtr, Uint32)>(
  symbol: 'GetModuleFileNameW',
  isLeaf: true,
)
external int _moduleName(int module, int to, int size);

@Native<Int32 Function(Int32, IntPtr, IntPtr)>(
  symbol: 'GetComputerNameExW',
  isLeaf: true,
)
external int _computerName(int format, int to, int size);

@Native<Int32 Function(IntPtr)>(symbol: 'RtlGetVersion', isLeaf: true)
external int _version(int to);

@Native<Int32 Function(IntPtr, IntPtr, Uint32)>(
  symbol: 'K32GetProcessMemoryInfo',
  isLeaf: true,
)
external int _memoryInfo(int process, int to, int size);

@Native<Int32 Function(IntPtr, IntPtr, Uint32, Uint32)>(
  symbol: 'BCryptGenRandom',
  isLeaf: true,
)
external int _generateRandom(int algorithm, int to, int count, int flags);

@Native<Uint32 Function(IntPtr)>(
  symbol: 'GetDynamicTimeZoneInformation',
  isLeaf: true,
)
external int _dynamicTimeZone(int to);

@Native<Int32 Function(IntPtr, IntPtr, IntPtr)>(
  symbol: 'SystemTimeToTzSpecificLocalTimeEx',
  isLeaf: true,
)
external int _localSystemTime(int zone, int from, int to);

@Native<Int32 Function(Uint16, IntPtr, IntPtr)>(
  symbol: 'GetTimeZoneInformationForYear',
  isLeaf: true,
)
external int _timeZoneForYear(int year, int zone, int to);

@Native<Int32 Function(IntPtr, IntPtr)>(
  symbol: 'FileTimeToSystemTime',
  isLeaf: true,
)
external int _fileToSystemTime(int from, int to);

@Native<Int32 Function(IntPtr, IntPtr)>(
  symbol: 'SystemTimeToFileTime',
  isLeaf: true,
)
external int _systemToFileTime(int from, int to);

@Native<Int32 Function(IntPtr, IntPtr)>(symbol: 'GetConsoleMode', isLeaf: true)
external int _consoleMode(int console, int to);

@Native<Int32 Function(IntPtr, Uint32)>(symbol: 'SetConsoleMode', isLeaf: true)
external int _setConsoleMode(int console, int mode);

@Native<Int32 Function(IntPtr, IntPtr)>(
  symbol: 'GetConsoleScreenBufferInfo',
  isLeaf: true,
)
external int _consoleInfo(int console, int to);

@Native<Int32 Function(IntPtr, IntPtr, Uint32, IntPtr, IntPtr)>(
  symbol: 'ReadConsoleW',
  isLeaf: true,
)
external int _readConsole(int console, int to, int count, int done, int input);

@Native<IntPtr Function(IntPtr, IntPtr, Uint32, Uint32)>(
  symbol: 'CreateWaitableTimerExW',
  isLeaf: true,
)
external int _createTimer(int security, int name, int flags, int access);

@Native<Int32 Function(IntPtr, IntPtr, Int32, IntPtr, IntPtr, Int32)>(
  symbol: 'SetWaitableTimer',
  isLeaf: true,
)
external int _setTimer(
  int timer,
  int due,
  int period,
  int routine,
  int argument,
  int resumes,
);

@Native<Uint32 Function(IntPtr, Uint32)>(
  symbol: 'WaitForSingleObject',
  isLeaf: true,
)
external int _waitForObject(int object, int milliseconds);

@Native<IntPtr Function(IntPtr, IntPtr, IntPtr, Uint32)>(
  symbol: 'CreateIoCompletionPort',
  isLeaf: true,
)
external int _createPort(int file, int port, int key, int threads);

@Native<Int32 Function(IntPtr, Uint32, IntPtr, IntPtr)>(
  symbol: 'PostQueuedCompletionStatus',
  isLeaf: true,
)
external int _postEvent(int port, int count, int key, int overlapped);

@Native<Int32 Function(IntPtr, IntPtr, Uint32, IntPtr, Uint32, Int32)>(
  symbol: 'GetQueuedCompletionStatusEx',
  isLeaf: true,
)
external int _takeEvents(
  int port,
  int to,
  int most,
  int count,
  int milliseconds,
  int alertable,
);

@Native<IntPtr Function(IntPtr, Int32, Int32, IntPtr)>(
  symbol: 'CreateEventW',
  isLeaf: true,
)
external int _createEvent(int security, int staysSet, int isSet, int name);

@Native<Int32 Function(IntPtr)>(symbol: 'SetEvent', isLeaf: true)
external int _setEvent(int event);

@Native<Int32 Function(IntPtr)>(symbol: 'ResetEvent', isLeaf: true)
external int _resetEvent(int event);

@Native<Int32 Function(IntPtr, IntPtr, IntPtr, IntPtr, Uint32, Uint32)>(
  symbol: 'RegisterWaitForSingleObject',
  isLeaf: true,
)
external int _registerWait(
  int to,
  int object,
  int code,
  int argument,
  int milliseconds,
  int flags,
);

@Native<Int32 Function(IntPtr, IntPtr)>(
  symbol: 'UnregisterWaitEx',
  isLeaf: true,
)
external int _unregisterWait(int wait, int event);

@Native<Uint32 Function(Uint32, IntPtr, Int32, Uint32)>(
  symbol: 'WaitForMultipleObjects',
  isLeaf: true,
)
external int _waitForObjects(int count, int objects, int all, int milliseconds);

@Native<
  IntPtr Function(
    IntPtr,
    Uint32,
    Uint32,
    Uint32,
    Uint32,
    Uint32,
    Uint32,
    IntPtr,
  )
>(symbol: 'CreateNamedPipeW', isLeaf: true)
external int _createNamedPipe(
  int name,
  int access,
  int mode,
  int instances,
  int output,
  int input,
  int milliseconds,
  int security,
);

@Native<Int32 Function(IntPtr, IntPtr, Uint32, IntPtr, IntPtr, IntPtr)>(
  symbol: 'PeekNamedPipe',
  isLeaf: true,
)
external int _peekPipe(
  int pipe,
  int to,
  int size,
  int count,
  int available,
  int left,
);

@Native<Int32 Function(IntPtr, IntPtr, IntPtr, Int32)>(
  symbol: 'GetOverlappedResult',
  isLeaf: true,
)
external int _overlappedResult(int file, int overlapped, int done, int waits);

@Native<Int32 Function(IntPtr, IntPtr)>(symbol: 'CancelIoEx', isLeaf: true)
external int _cancelOperation(int file, int overlapped);

@Native<IntPtr Function(IntPtr, IntPtr, Uint32, Uint32)>(
  symbol: 'VirtualAlloc',
  isLeaf: true,
)
external int _allocatePages(int address, int bytes, int kind, int protection);

@Native<Int32 Function(IntPtr, IntPtr, Uint32)>(
  symbol: 'VirtualFree',
  isLeaf: true,
)
external int _freePages(int address, int bytes, int kind);

@Native<Int32 Function(IntPtr, IntPtr, Uint32, IntPtr, IntPtr)>(
  symbol: 'WriteFile',
  isLeaf: true,
)
external int _writeFile(
  int file,
  int from,
  int count,
  int done,
  int overlapped,
);

@Native<
  Int32 Function(
    IntPtr,
    IntPtr,
    IntPtr,
    IntPtr,
    Int32,
    Uint32,
    IntPtr,
    IntPtr,
    IntPtr,
    IntPtr,
  )
>(symbol: 'CreateProcessW', isLeaf: true)
external int _createProcess(
  int program,
  int command,
  int security,
  int threadSecurity,
  int inherits,
  int flags,
  int variables,
  int directory,
  int start,
  int made,
);

@Native<Int32 Function(IntPtr, Uint32, Uint32, IntPtr)>(
  symbol: 'InitializeProcThreadAttributeList',
  isLeaf: true,
)
external int _makeList(int list, int count, int flags, int size);

@Native<Int32 Function(IntPtr, Uint32, IntPtr, IntPtr, IntPtr, IntPtr, IntPtr)>(
  symbol: 'UpdateProcThreadAttribute',
  isLeaf: true,
)
external int _updateList(
  int list,
  int flags,
  int attribute,
  int value,
  int size,
  int before,
  int beforeSize,
);

@Native<Void Function(IntPtr)>(
  symbol: 'DeleteProcThreadAttributeList',
  isLeaf: true,
)
external void _deleteList(int list);

@Native<Int32 Function(IntPtr, IntPtr, IntPtr, IntPtr, Uint32, Int32, Uint32)>(
  symbol: 'DuplicateHandle',
  isLeaf: true,
)
external int _duplicateHandle(
  int process,
  int handle,
  int target,
  int made,
  int access,
  int inherits,
  int options,
);

@Native<IntPtr Function(Uint32, Int32, Uint32)>(
  symbol: 'OpenProcess',
  isLeaf: true,
)
external int _openProcess(int access, int inherits, int process);

@Native<Int32 Function(IntPtr, Uint32)>(
  symbol: 'TerminateProcess',
  isLeaf: true,
)
external int _terminateProcess(int process, int status);

@Native<Int32 Function(IntPtr, IntPtr)>(
  symbol: 'GetExitCodeProcess',
  isLeaf: true,
)
external int _exitCode(int process, int to);

@Native<Int32 Function(IntPtr, Int32)>(
  symbol: 'SetConsoleCtrlHandler',
  isLeaf: true,
)
external int _setConsoleHandler(int handler, int adds);

@Native<Void Function(Uint32)>(symbol: 'Sleep', isLeaf: true)
external void _pause(int milliseconds);

@Native<Int32 Function(IntPtr, IntPtr, Uint32)>(
  symbol: 'QueueUserWorkItem',
  isLeaf: true,
)
external int _queueWork(int code, int argument, int flags);

@Native<Int32 Function(IntPtr, IntPtr, Uint32, IntPtr)>(
  symbol: 'VirtualProtect',
  isLeaf: true,
)
external int _protectPages(int address, int size, int access, int before);

@Native<Int32 Function(IntPtr, IntPtr, IntPtr)>(
  symbol: 'FlushInstructionCache',
  isLeaf: true,
)
external int _flushCode(int process, int address, int size);

@Native<Uint32 Function()>(symbol: 'GetACP', isLeaf: true)
external int _codePage();

@Native<Int32 Function(Uint8)>(symbol: 'IsDBCSLeadByte', isLeaf: true)
external int _isLead(int byte);
