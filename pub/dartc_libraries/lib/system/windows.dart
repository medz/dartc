part of 'system.dart';

// The functions of the Windows API, as their reference pages declare them.
// Addresses are integers, because the memory behind them may belong to the
// collector. The linker binds each to its library.

@Native<Uint32 Function()>(symbol: 'GetLastError', isLeaf: true)
external int _lastError();

@Native<Int32 Function(IntPtr)>(symbol: 'CloseHandle')
external int _closeHandle(int handle);

@Native<IntPtr Function(Uint32)>(symbol: 'GetStdHandle')
external int _standardHandle(int number);

@Native<Int32 Function(Uint32, Uint32, IntPtr, Int32, IntPtr, Int32)>(
  symbol: 'MultiByteToWideChar',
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
>(symbol: 'WideCharToMultiByte')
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
>(symbol: 'FormatMessageW')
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
>(symbol: 'CreateFileW')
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
)
external int _readFile(int file, int to, int count, int done, int overlapped);

/// Writes as `write` of C does, from this package's runtime. A console gets
/// text and no bytes.
@Native<IntPtr Function(IntPtr, IntPtr, IntPtr)>(symbol: 'write')
external int _writeBytes(int file, int from, int count);

/// How many processors the program can use, from this package's runtime.
@Native<IntPtr Function(IntPtr)>(symbol: 'sysconf')
external int _configured(int name);

@Native<Int32 Function(IntPtr, Int64, IntPtr, Uint32)>(
  symbol: 'SetFilePointerEx',
)
external int _setFilePointer(int file, int distance, int result, int from);

@Native<Int32 Function(IntPtr, Int32, IntPtr, Uint32)>(
  symbol: 'SetFileInformationByHandle',
)
external int _setFileInformation(int file, int kind, int from, int size);

@Native<Int32 Function(IntPtr, Int32, IntPtr, Uint32)>(
  symbol: 'GetFileInformationByHandleEx',
)
external int _fileInformation(int file, int kind, int to, int size);

@Native<Int32 Function(IntPtr, IntPtr)>(symbol: 'GetFileInformationByHandle')
external int _fileFacts(int file, int to);

@Native<Uint32 Function(IntPtr)>(symbol: 'GetFileType')
external int _fileType(int file);

@Native<Int32 Function(IntPtr)>(symbol: 'FlushFileBuffers')
external int _flushFile(int file);

@Native<Int32 Function(IntPtr, Uint32, Uint32, Uint32, Uint32, IntPtr)>(
  symbol: 'LockFileEx',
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
)
external int _unlockFile(
  int file,
  int reserved,
  int low,
  int high,
  int overlapped,
);

@Native<Int32 Function(IntPtr, IntPtr, IntPtr, IntPtr)>(symbol: 'SetFileTime')
external int _setFileTime(int file, int created, int accessed, int written);

@Native<Int32 Function(IntPtr)>(symbol: 'DeleteFileW')
external int _deleteFile(int path);

@Native<Int32 Function(IntPtr)>(symbol: 'RemoveDirectoryW')
external int _removeDirectory(int path);

@Native<Int32 Function(IntPtr, IntPtr)>(symbol: 'CreateDirectoryW')
external int _createDirectory(int path, int security);

@Native<Int32 Function(IntPtr, IntPtr, Uint32)>(symbol: 'MoveFileExW')
external int _moveFile(int from, int to, int flags);

@Native<Uint32 Function(IntPtr)>(symbol: 'GetFileAttributesW')
external int _fileAttributes(int path);

@Native<Uint8 Function(IntPtr, IntPtr, Uint32)>(symbol: 'CreateSymbolicLinkW')
external int _createLink(int path, int target, int flags);

@Native<
  Int32 Function(IntPtr, Uint32, IntPtr, Uint32, IntPtr, Uint32, IntPtr, IntPtr)
>(symbol: 'DeviceIoControl')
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
)
external int _finalPath(int file, int to, int size, int flags);

@Native<Uint32 Function(IntPtr, Uint32, IntPtr, IntPtr)>(
  symbol: 'GetFullPathNameW',
)
external int _fullPath(int path, int size, int to, int name);

@Native<Int32 Function(IntPtr)>(symbol: 'SetCurrentDirectoryW')
external int _setCurrentDirectory(int path);

@Native<Uint32 Function(Uint32, IntPtr)>(symbol: 'GetCurrentDirectoryW')
external int _currentDirectory(int size, int to);

@Native<Uint32 Function(Uint32, IntPtr)>(symbol: 'GetTempPathW')
external int _temporaryPath(int size, int to);

@Native<IntPtr Function(IntPtr, IntPtr)>(symbol: 'FindFirstFileW')
external int _findFirst(int pattern, int to);

@Native<Int32 Function(IntPtr, IntPtr)>(symbol: 'FindNextFileW')
external int _findNext(int search, int to);

@Native<Int32 Function(IntPtr)>(symbol: 'FindClose')
external int _findClose(int search);

@Native<Uint32 Function()>(symbol: 'GetCurrentProcessId', isLeaf: true)
external int _currentProcessId();

@Native<Void Function(Uint32)>(symbol: 'ExitProcess')
external void _exitProcess(int status);

@Native<IntPtr Function()>(symbol: 'GetEnvironmentStringsW')
external int _environmentStrings();

@Native<Int32 Function(IntPtr)>(symbol: 'FreeEnvironmentStringsW')
external int _freeEnvironment(int strings);

@Native<IntPtr Function()>(symbol: 'GetCommandLineW')
external int _commandLine();

@Native<Uint32 Function(IntPtr, IntPtr, Uint32)>(symbol: 'GetModuleFileNameW')
external int _moduleName(int module, int to, int size);

@Native<Int32 Function(Int32, IntPtr, IntPtr)>(symbol: 'GetComputerNameExW')
external int _computerName(int format, int to, int size);

@Native<Int32 Function(IntPtr)>(symbol: 'RtlGetVersion')
external int _version(int to);

@Native<Int32 Function(IntPtr, IntPtr, Uint32)>(
  symbol: 'K32GetProcessMemoryInfo',
)
external int _memoryInfo(int process, int to, int size);

@Native<Int32 Function(IntPtr, IntPtr, Uint32, Uint32)>(
  symbol: 'BCryptGenRandom',
)
external int _generateRandom(int algorithm, int to, int count, int flags);

@Native<Uint32 Function(IntPtr)>(symbol: 'GetDynamicTimeZoneInformation')
external int _dynamicTimeZone(int to);

@Native<Int32 Function(IntPtr, IntPtr, IntPtr)>(
  symbol: 'SystemTimeToTzSpecificLocalTimeEx',
)
external int _localSystemTime(int zone, int from, int to);

@Native<Int32 Function(Uint16, IntPtr, IntPtr)>(
  symbol: 'GetTimeZoneInformationForYear',
)
external int _timeZoneForYear(int year, int zone, int to);

@Native<Int32 Function(IntPtr, IntPtr)>(symbol: 'FileTimeToSystemTime')
external int _fileToSystemTime(int from, int to);

@Native<Int32 Function(IntPtr, IntPtr)>(symbol: 'SystemTimeToFileTime')
external int _systemToFileTime(int from, int to);

@Native<Int32 Function(IntPtr, IntPtr)>(symbol: 'GetConsoleMode')
external int _consoleMode(int console, int to);

@Native<Int32 Function(IntPtr, Uint32)>(symbol: 'SetConsoleMode')
external int _setConsoleMode(int console, int mode);

@Native<Int32 Function(IntPtr, IntPtr)>(symbol: 'GetConsoleScreenBufferInfo')
external int _consoleInfo(int console, int to);

@Native<Int32 Function(IntPtr, IntPtr, Uint32, IntPtr, IntPtr)>(
  symbol: 'ReadConsoleW',
)
external int _readConsole(int console, int to, int count, int done, int input);

@Native<IntPtr Function(IntPtr, IntPtr, Uint32, Uint32)>(
  symbol: 'CreateWaitableTimerExW',
)
external int _createTimer(int security, int name, int flags, int access);

@Native<Int32 Function(IntPtr, IntPtr, Int32, IntPtr, IntPtr, Int32)>(
  symbol: 'SetWaitableTimer',
)
external int _setTimer(
  int timer,
  int due,
  int period,
  int routine,
  int argument,
  int resumes,
);

@Native<Uint32 Function(IntPtr, Uint32)>(symbol: 'WaitForSingleObject')
external int _waitForObject(int object, int milliseconds);

@Native<IntPtr Function(IntPtr, IntPtr, IntPtr, Uint32)>(
  symbol: 'CreateIoCompletionPort',
)
external int _createPort(int file, int port, int key, int threads);

@Native<Int32 Function(IntPtr, Uint32, IntPtr, IntPtr)>(
  symbol: 'PostQueuedCompletionStatus',
)
external int _postEvent(int port, int count, int key, int overlapped);

@Native<Int32 Function(IntPtr, IntPtr, Uint32, IntPtr, Uint32, Int32)>(
  symbol: 'GetQueuedCompletionStatusEx',
)
external int _takeEvents(
  int port,
  int to,
  int most,
  int count,
  int milliseconds,
  int alertable,
);

@Native<IntPtr Function(IntPtr, Int32, Int32, IntPtr)>(symbol: 'CreateEventW')
external int _createEvent(int security, int staysSet, int isSet, int name);

@Native<Int32 Function(IntPtr)>(symbol: 'SetEvent')
external int _setEvent(int event);

@Native<Int32 Function(IntPtr)>(symbol: 'ResetEvent')
external int _resetEvent(int event);

@Native<Int32 Function(IntPtr, IntPtr, IntPtr, IntPtr, Uint32, Uint32)>(
  symbol: 'RegisterWaitForSingleObject',
)
external int _registerWait(
  int to,
  int object,
  int code,
  int argument,
  int milliseconds,
  int flags,
);

@Native<Int32 Function(IntPtr, IntPtr)>(symbol: 'UnregisterWaitEx')
external int _unregisterWait(int wait, int event);

@Native<Uint32 Function(Uint32, IntPtr, Int32, Uint32)>(
  symbol: 'WaitForMultipleObjects',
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
>(symbol: 'CreateNamedPipeW')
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
)
external int _overlappedResult(int file, int overlapped, int done, int waits);

@Native<Int32 Function(IntPtr, IntPtr)>(symbol: 'CancelIoEx')
external int _cancelOperation(int file, int overlapped);

@Native<IntPtr Function(IntPtr, IntPtr, Uint32, Uint32)>(symbol: 'VirtualAlloc')
external int _allocatePages(int address, int bytes, int kind, int protection);

@Native<Int32 Function(IntPtr, IntPtr, Uint32)>(symbol: 'VirtualFree')
external int _freePages(int address, int bytes, int kind);

@Native<Int32 Function(IntPtr, IntPtr, Uint32, IntPtr, IntPtr)>(
  symbol: 'WriteFile',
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
>(symbol: 'CreateProcessW')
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
)
external int _makeList(int list, int count, int flags, int size);

@Native<Int32 Function(IntPtr, Uint32, IntPtr, IntPtr, IntPtr, IntPtr, IntPtr)>(
  symbol: 'UpdateProcThreadAttribute',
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

@Native<Void Function(IntPtr)>(symbol: 'DeleteProcThreadAttributeList')
external void _deleteList(int list);

@Native<Int32 Function(IntPtr, IntPtr, IntPtr, IntPtr, Uint32, Int32, Uint32)>(
  symbol: 'DuplicateHandle',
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

@Native<IntPtr Function(Uint32, Int32, Uint32)>(symbol: 'OpenProcess')
external int _openProcess(int access, int inherits, int process);

@Native<Int32 Function(IntPtr, Uint32)>(symbol: 'TerminateProcess')
external int _terminateProcess(int process, int status);

@Native<Int32 Function(IntPtr, IntPtr)>(symbol: 'GetExitCodeProcess')
external int _exitCode(int process, int to);

@Native<Int32 Function(IntPtr, Int32)>(symbol: 'SetConsoleCtrlHandler')
external int _setConsoleHandler(int handler, int adds);

@Native<Void Function(Uint32)>(symbol: 'Sleep')
external void _pause(int milliseconds);

@Native<Int32 Function(IntPtr, IntPtr, Uint32)>(symbol: 'QueueUserWorkItem')
external int _queueWork(int code, int argument, int flags);

@Native<Int32 Function(IntPtr, IntPtr, Uint32, IntPtr)>(
  symbol: 'VirtualProtect',
)
external int _protectPages(int address, int size, int access, int before);

@Native<Int32 Function(IntPtr, IntPtr, IntPtr)>(symbol: 'FlushInstructionCache')
external int _flushCode(int process, int address, int size);

@Native<Uint32 Function()>(symbol: 'GetACP')
external int _codePage();

@Native<Int32 Function(Uint8)>(symbol: 'IsDBCSLeadByte')
external int _isLead(int byte);
