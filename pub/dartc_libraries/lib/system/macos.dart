part of 'system.dart';

/// The directory that relative paths start at, for the calls that take one.
const _macCurrentDirectory = -2;

// The functions of libSystem. Addresses are integers, because the memory
// behind them may belong to the collector.

@Native<Pointer<Void> Function()>(symbol: '__error', isLeaf: true)
external Pointer<Void> _errorLocation();

@Native<Int Function(IntPtr, IntPtr)>(symbol: 'nanosleep', isLeaf: true)
external int _nanosleep(int time, int left);

@Native<IntPtr Function(IntPtr, IntPtr)>(symbol: 'getcwd', isLeaf: true)
external int _getcwd(int buffer, int size);

@Native<Int Function(IntPtr, IntPtr)>(symbol: 'getentropy', isLeaf: true)
external int _getentropy(int buffer, int size);

@Native<IntPtr Function()>(symbol: '_NSGetEnviron', isLeaf: true)
external int _environmentLocation();

@Native<Int Function(IntPtr, Int, VarArgs<(Int,)>)>(
  symbol: 'open',
  isLeaf: true,
)
external int _open(int path, int flags, int mode);

@Native<Int Function(Int)>(symbol: 'close', isLeaf: true)
external int _close(int file);

@Native<IntPtr Function(Int, IntPtr, IntPtr)>(symbol: 'read', isLeaf: true)
external int _read(int file, int buffer, int count);

@Native<Void Function()>(symbol: 'tzset', isLeaf: true)
external void _tzset();

@Native<IntPtr Function(IntPtr, IntPtr)>(symbol: 'localtime_r', isLeaf: true)
external int _localtime(int time, int result);

@Native<IntPtr Function(Int)>(symbol: 'strerror', isLeaf: true)
external int _strerror(int code);

@Native<IntPtr Function(Int, IntPtr, IntPtr)>(symbol: 'write', isLeaf: true)
external int _write(int file, int buffer, int count);

@Native<Int64 Function(Int, Int64, Int)>(symbol: 'lseek', isLeaf: true)
external int _lseek(int file, int offset, int origin);

@Native<Int Function(Int, Int64)>(symbol: 'ftruncate', isLeaf: true)
external int _ftruncate(int file, int length);

@Native<Int Function(Int)>(symbol: 'fsync', isLeaf: true)
external int _fsync(int file);

@Native<Int Function(Int, Int, VarArgs<(IntPtr,)>)>(
  symbol: 'fcntl',
  isLeaf: true,
)
external int _fcntl(int file, int command, int argument);

@Native<Int Function(Int, UnsignedLong, VarArgs<(IntPtr,)>)>(
  symbol: 'ioctl',
  isLeaf: true,
)
external int _ioctl(int file, int request, int argument);

@Native<Int Function(Int, IntPtr, IntPtr, Int)>(
  symbol: 'utimensat',
  isLeaf: true,
)
external int _utimensat(int directory, int path, int times, int flags);

@Native<Int Function(IntPtr)>(symbol: 'unlink', isLeaf: true)
external int _unlink(int path);

@Native<Int Function(IntPtr)>(symbol: 'rmdir', isLeaf: true)
external int _rmdir(int path);

@Native<Int Function(IntPtr, UnsignedShort)>(symbol: 'mkdir', isLeaf: true)
external int _mkdir(int path, int mode);

@Native<Int Function(IntPtr, IntPtr)>(symbol: 'rename', isLeaf: true)
external int _rename(int from, int to);

@Native<Int Function(IntPtr, IntPtr)>(symbol: 'symlink', isLeaf: true)
external int _symlink(int target, int path);

@Native<IntPtr Function(IntPtr, IntPtr, IntPtr)>(
  symbol: 'readlink',
  isLeaf: true,
)
external int _readlink(int path, int buffer, int size);

@Native<IntPtr Function(IntPtr, IntPtr)>(symbol: 'realpath', isLeaf: true)
external int _realpath(int path, int result);

@Native<Int Function(IntPtr)>(symbol: 'chdir', isLeaf: true)
external int _chdir(int path);

@Native<Int Function(IntPtr)>(symbol: 'pipe', isLeaf: true)
external int _pipe(int files);

@Native<Int Function(IntPtr)>(symbol: 'closedir', isLeaf: true)
external int _closedir(int directory);

/// This variant takes descriptors from 1,024 on too.
@Native<Int Function(Int, IntPtr, IntPtr, IntPtr, IntPtr)>(
  symbol: r'select$DARWIN_EXTSN',
  isLeaf: true,
)
external int _select(int end, int reads, int writes, int errors, int time);

@Native<Int Function()>(symbol: 'kqueue', isLeaf: true)
external int _kqueue();

@Native<Int Function(Int, IntPtr, Int, IntPtr, Int, UnsignedInt, IntPtr)>(
  symbol: 'kevent64',
  isLeaf: true,
)
external int _kevent(
  int queue,
  int changes,
  int changeCount,
  int events,
  int eventCount,
  int flags,
  int time,
);

@Native<Int Function(Int, Int, IntPtr, UnsignedInt)>(
  symbol: 'fcopyfile',
  isLeaf: true,
)
external int _fcopyfile(int from, int to, int state, int flags);

@Native<Int Function()>(symbol: 'getpid', isLeaf: true)
external int _getpid();

@Native<Void Function(Int)>(symbol: 'exit')
external void _exit(int status);

@Native<Int Function(Int, Int)>(symbol: 'kill', isLeaf: true)
external int _kill(int process, int signal);

@Native<Int Function(Int, IntPtr, Int)>(symbol: 'waitpid', isLeaf: true)
external int _waitpid(int process, int status, int options);

@Native<Int Function()>(symbol: 'sched_yield', isLeaf: true)
external int _yield();

@Native<IntPtr Function(Int, IntPtr)>(symbol: 'signal', isLeaf: true)
external int _signal(int signal, int handler);

@Native<Long Function(Int)>(symbol: 'sysconf', isLeaf: true)
external int _sysconf(int name);

@Native<Int Function(IntPtr, IntPtr)>(symbol: 'gethostname', isLeaf: true)
external int _gethostname(int name, int size);

@Native<Int Function(IntPtr, IntPtr, IntPtr, IntPtr, IntPtr)>(
  symbol: 'sysctlbyname',
  isLeaf: true,
)
external int _sysctlbyname(
  int name,
  int value,
  int size,
  int newValue,
  int newSize,
);

@Native<Int Function(IntPtr, IntPtr)>(
  symbol: '_NSGetExecutablePath',
  isLeaf: true,
)
external int _executablePath(int path, int size);

@Native<IntPtr Function()>(symbol: '_NSGetArgv', isLeaf: true)
external int _argumentsPointer();

@Native<Int Function(UnsignedInt, Int, IntPtr, IntPtr)>(
  symbol: 'task_info',
  isLeaf: true,
)
external int _taskInfo(int task, int kind, int information, int count);

@Native<Int Function(IntPtr, IntPtr, IntPtr, IntPtr, IntPtr, IntPtr)>(
  symbol: 'posix_spawn',
  isLeaf: true,
)
external int _posixSpawn(
  int process,
  int program,
  int actions,
  int attributes,
  int arguments,
  int environment,
);

@Native<Int Function(IntPtr)>(
  symbol: 'posix_spawn_file_actions_init',
  isLeaf: true,
)
external int _posixSpawnFileActionsInit(int actions);

@Native<Int Function(IntPtr)>(
  symbol: 'posix_spawn_file_actions_destroy',
  isLeaf: true,
)
external int _posixSpawnFileActionsDestroy(int actions);

@Native<Int Function(IntPtr, Int, Int)>(
  symbol: 'posix_spawn_file_actions_adddup2',
  isLeaf: true,
)
external int _posixSpawnFileActionsAdddup2(int actions, int from, int to);

@Native<Int Function(IntPtr, IntPtr)>(
  symbol: 'posix_spawn_file_actions_addchdir_np',
  isLeaf: true,
)
external int _posixSpawnFileActionsAddchdir(int actions, int path);

@Native<Int Function(IntPtr)>(symbol: 'posix_spawnattr_init', isLeaf: true)
external int _posixSpawnattrInit(int attributes);

@Native<Int Function(IntPtr)>(symbol: 'posix_spawnattr_destroy', isLeaf: true)
external int _posixSpawnattrDestroy(int attributes);

@Native<Int Function(IntPtr, Short)>(
  symbol: 'posix_spawnattr_setflags',
  isLeaf: true,
)
external int _posixSpawnattrSetflags(int attributes, int flags);

@Native<Int Function(IntPtr, IntPtr)>(
  symbol: 'posix_spawnattr_setsigdefault',
  isLeaf: true,
)
external int _posixSpawnattrSetsigdefault(int attributes, int signals);

@Native<Int Function(IntPtr, IntPtr)>(
  symbol: 'posix_spawnattr_setsigmask',
  isLeaf: true,
)
external int _posixSpawnattrSetsigmask(int attributes, int signals);

@Native<UnsignedInt>(symbol: 'mach_task_self_', isLeaf: true)
external final int _ownTask;

@Native<Int Function(Int, Int, Int)>(symbol: 'socket', isLeaf: true)
external int _socket(int family, int type, int protocol);

@Native<Int Function(Int, IntPtr, UnsignedInt)>(symbol: 'connect', isLeaf: true)
external int _connect(int socket, int address, int size);

@Native<Int Function(Int, IntPtr, UnsignedInt)>(symbol: 'bind', isLeaf: true)
external int _bind(int socket, int address, int size);

@Native<Int Function(Int, Int)>(symbol: 'listen', isLeaf: true)
external int _listen(int socket, int backlog);

@Native<Int Function(Int, IntPtr, IntPtr)>(symbol: 'accept', isLeaf: true)
external int _accept(int socket, int address, int size);

@Native<Int Function(Int, IntPtr, IntPtr)>(symbol: 'getsockname', isLeaf: true)
external int _getsockname(int socket, int address, int size);

@Native<Int Function(Int, IntPtr, IntPtr)>(symbol: 'getpeername', isLeaf: true)
external int _getpeername(int socket, int address, int size);

@Native<Int Function(Int, Int, Int, IntPtr, UnsignedInt)>(
  symbol: 'setsockopt',
  isLeaf: true,
)
external int _setsockopt(
  int socket,
  int level,
  int option,
  int value,
  int size,
);

@Native<Int Function(Int, Int, Int, IntPtr, IntPtr)>(
  symbol: 'getsockopt',
  isLeaf: true,
)
external int _getsockopt(
  int socket,
  int level,
  int option,
  int value,
  int size,
);

@Native<Int Function(Int, Int)>(symbol: 'shutdown', isLeaf: true)
external int _shutdown(int socket, int how);

@Native<IntPtr Function(Int, IntPtr, IntPtr, Int, IntPtr, UnsignedInt)>(
  symbol: 'sendto',
  isLeaf: true,
)
external int _sendto(
  int socket,
  int bytes,
  int count,
  int flags,
  int address,
  int size,
);

@Native<IntPtr Function(Int, IntPtr, IntPtr, Int, IntPtr, IntPtr)>(
  symbol: 'recvfrom',
  isLeaf: true,
)
external int _recvfrom(
  int socket,
  int bytes,
  int count,
  int flags,
  int address,
  int size,
);

@Native<IntPtr Function(Int, IntPtr, Int)>(symbol: 'sendmsg', isLeaf: true)
external int _sendmsg(int socket, int message, int flags);

@Native<IntPtr Function(Int, IntPtr, Int)>(symbol: 'recvmsg', isLeaf: true)
external int _recvmsg(int socket, int message, int flags);

@Native<Int Function(IntPtr)>(symbol: 'getifaddrs', isLeaf: true)
external int _getifaddrs(int first);

@Native<Void Function(IntPtr)>(symbol: 'freeifaddrs', isLeaf: true)
external void _freeifaddrs(int first);

@Native<UnsignedInt Function(IntPtr)>(symbol: 'if_nametoindex', isLeaf: true)
external int _ifNametoindex(int name);

@Native<
  Int32 Function(IntPtr, Uint32, Uint32, IntPtr, Uint16, Uint16, IntPtr, IntPtr)
>(symbol: 'DNSServiceQueryRecord', isLeaf: true)
external int _dnsServiceQueryRecord(
  int reference,
  int flags,
  int interface,
  int name,
  int type,
  int kind,
  int callback,
  int context,
);

@Native<Int Function(IntPtr)>(symbol: 'DNSServiceRefSockFD', isLeaf: true)
external int _dnsServiceRefSockFD(int reference);

@Native<Int32 Function(IntPtr)>(symbol: 'DNSServiceProcessResult')
external int _dnsServiceProcessResult(int reference);

@Native<Void Function(IntPtr)>(symbol: 'DNSServiceRefDeallocate', isLeaf: true)
external void _dnsServiceRefDeallocate(int reference);

@Native<IntPtr Function(IntPtr, IntPtr, Int, Int, Int, Int64)>(
  symbol: 'mmap',
  isLeaf: true,
)
external int _mmap(
  int address,
  int size,
  int protection,
  int flags,
  int file,
  int offset,
);

@Native<Int Function(IntPtr, IntPtr)>(symbol: 'munmap', isLeaf: true)
external int _munmap(int address, int size);

@Native<UnsignedInt>(symbol: 'mach_task_self_', isLeaf: true)
external int _task;

@Native<
  Int Function(
    UnsignedInt,
    IntPtr,
    Uint64,
    Uint64,
    Int,
    UnsignedInt,
    Uint64,
    Int,
    IntPtr,
    IntPtr,
    UnsignedInt,
  )
>(symbol: 'vm_remap', isLeaf: true)
external int _vmRemap(
  int targetTask,
  int target,
  int size,
  int mask,
  int flags,
  int sourceTask,
  int source,
  int isCopy,
  int rights,
  int mostRights,
  int inheritance,
);

@Native<Void Function()>(symbol: 'abort', isLeaf: true)
external void _abortProcess();

// The x64 names without a suffix give and take records with 32-bit inode
// numbers, which ARM64 never had.

int _fstat(int file, int result) =>
    isArm64 ? _armFstat(file, result) : _x64Fstat(file, result);

@Native<Int Function(Int, IntPtr)>(symbol: 'fstat', isLeaf: true)
external int _armFstat(int file, int result);

@Native<Int Function(Int, IntPtr)>(symbol: r'fstat$INODE64', isLeaf: true)
external int _x64Fstat(int file, int result);

int _stat(int path, int result) =>
    isArm64 ? _armStat(path, result) : _x64Stat(path, result);

@Native<Int Function(IntPtr, IntPtr)>(symbol: 'stat', isLeaf: true)
external int _armStat(int path, int result);

@Native<Int Function(IntPtr, IntPtr)>(symbol: r'stat$INODE64', isLeaf: true)
external int _x64Stat(int path, int result);

int _lstat(int path, int result) =>
    isArm64 ? _armLstat(path, result) : _x64Lstat(path, result);

@Native<Int Function(IntPtr, IntPtr)>(symbol: 'lstat', isLeaf: true)
external int _armLstat(int path, int result);

@Native<Int Function(IntPtr, IntPtr)>(symbol: r'lstat$INODE64', isLeaf: true)
external int _x64Lstat(int path, int result);

int _opendir(int path) => isArm64 ? _armOpendir(path) : _x64Opendir(path);

@Native<IntPtr Function(IntPtr)>(symbol: 'opendir', isLeaf: true)
external int _armOpendir(int path);

@Native<IntPtr Function(IntPtr)>(symbol: r'opendir$INODE64', isLeaf: true)
external int _x64Opendir(int path);

int _readdir(int directory) =>
    isArm64 ? _armReaddir(directory) : _x64Readdir(directory);

@Native<IntPtr Function(IntPtr)>(symbol: 'readdir', isLeaf: true)
external int _armReaddir(int directory);

@Native<IntPtr Function(IntPtr)>(symbol: r'readdir$INODE64', isLeaf: true)
external int _x64Readdir(int directory);
