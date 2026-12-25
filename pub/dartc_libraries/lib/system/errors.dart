part of 'system.dart';

/// Error codes that the libraries tell apart.
abstract final class ErrorCode() {
  static const noFile = 2;
  static int get notPermitted => isWindows ? noAccess : 1;
  static int get interrupted => isWindows ? 10004 : 4;
  static int get noAccess => isWindows ? 5 : 13;
  static int get exists => isWindows ? 183 : 17;
  static int get noDirectory => isWindows ? 267 : 20;

  /// Windows denies the access to a directory as a file.
  static int get isDirectory => isWindows ? noAccess : 21;

  /// Nobody reads the pipe that is to be written, or the device is missing.
  static const noDevice = 6;
  static const outOfRange = 34;
  static int get again => _choose(35, 11, 10035);

  /// Who wanted a connection is gone before it was taken.
  static int get aborted => _choose(53, 103, 10054);
  static int get inProgress => _choose(36, 115, 10036);

  static int _choose(int darwin, int linux, int windows) => isDarwin
      ? darwin
      : isWindows
      ? windows
      : linux;
}

/// The outcome of a libSystem call that returned [result].
int _checked(int result) =>
    result < 0 ? -loadInt32(_errorLocation().address) : result;

/// The outcome of [call], which starts anew if a signal interrupts it.
int _retried(int Function() call) {
  while (true) {
    final result = call();
    if (result != -ErrorCode.interrupted) return result;
  }
}

/// What the system says about the error [code].
String errorMessage(int code) => isDarwin
    ? textAt(_strerror(code))
    : isWindows
    ? _windowsMessage(code)
    : _linuxErrors[code] ?? 'Unknown error $code';

/// The kernel has no words for its codes.
const _linuxErrors = {
  1: 'Operation not permitted',
  2: 'No such file or directory',
  3: 'No such process',
  4: 'Interrupted system call',
  5: 'Input/output error',
  6: 'No such device or address',
  7: 'Argument list too long',
  8: 'Exec format error',
  9: 'Bad file descriptor',
  10: 'No child processes',
  11: 'Resource temporarily unavailable',
  12: 'Cannot allocate memory',
  13: 'Permission denied',
  14: 'Bad address',
  16: 'Device or resource busy',
  17: 'File exists',
  18: 'Invalid cross-device link',
  19: 'No such device',
  20: 'Not a directory',
  21: 'Is a directory',
  22: 'Invalid argument',
  23: 'Too many open files in system',
  24: 'Too many open files',
  25: 'Inappropriate ioctl for device',
  26: 'Text file busy',
  27: 'File too large',
  28: 'No space left on device',
  29: 'Illegal seek',
  30: 'Read-only file system',
  31: 'Too many links',
  32: 'Broken pipe',
  34: 'Numerical result out of range',
  36: 'File name too long',
  38: 'Function not implemented',
  39: 'Directory not empty',
  40: 'Too many levels of symbolic links',
  88: 'Socket operation on non-socket',
  90: 'Message too long',
  92: 'Protocol not available',
  93: 'Protocol not supported',
  95: 'Operation not supported',
  97: 'Address family not supported by protocol',
  98: 'Address already in use',
  99: 'Cannot assign requested address',
  100: 'Network is down',
  101: 'Network is unreachable',
  103: 'Software caused connection abort',
  104: 'Connection reset by peer',
  105: 'No buffer space available',
  106: 'Transport endpoint is already connected',
  107: 'Transport endpoint is not connected',
  110: 'Connection timed out',
  111: 'Connection refused',
  112: 'Host is down',
  113: 'No route to host',
  114: 'Operation already in progress',
  115: 'Operation now in progress',
};
