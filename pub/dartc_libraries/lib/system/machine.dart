part of 'system.dart';

/// How many processors the program can use.
int processorCount() {
  const online = 58;
  if (isDarwin) return _sysconf(online);
  if (isWindows) return _configured(online);
  // One bit for each processor that the program may run on.
  final set = Bytes(1024);
  final length = systemCall(_Call.processors, 0, set.length, addressOf(set));
  var count = 0;
  for (var i = 0; i < length; i += 8) {
    count += oneBits(set.getInt64(i));
  }
  return count;
}

/// Whether the processor has the instructions for a round of AES, for a product
/// without carries, and for taking bytes in any order. All of Apple for ARM64
/// do.
bool hasCipherInstructions() => isDarwin && isArm64 || _cipherInstructions;

final bool _cipherInstructions = _findCipherInstructions();

bool _findCipherInstructions() {
  if (!isArm64) {
    const needed = 1 << 25 | 1 << 1 | 1 << 9;
    return processorFeatures() & needed == needed;
  }
  if (isWindows) {
    const armCrypto = 30;
    return _processorHas(armCrypto) != 0;
  }
  // The kernel tells each program in pairs of a number and a word. The word
  // for this number has a bit for each kind of instruction.
  const instructions = 16, aes = 1 << 3, products = 1 << 4;
  final (facts, length) = readSystemFile('/proc/self/auxv') ?? (Bytes(0), 0);
  for (var at = 0; at < length; at += 16) {
    if (facts.getInt64(at) == instructions) {
      return ~facts.getInt64(at + 8) & (aes | products) == 0;
    }
  }
  return false;
}

/// The name of the machine in its network.
String hostName() {
  if (isWindows) return _windowsHostName();
  if (!isDarwin) return _unameField(1);
  final name = Bytes(256);
  _gethostname(addressOf(name), name.length);
  return _textIn(name, 0);
}

/// The system with its version.
String systemVersion() {
  if (isWindows) return _windowsVersion();
  if (!isDarwin) {
    return [
      for (final field in const [0, 2, 3]) _unameField(field),
    ].join(' ');
  }
  return 'Version ${_systemValue('kern.osproductversion')} '
      '(Build ${_systemValue('kern.osversion')})';
}

/// The kernel gives six texts of 65 bytes each about itself.
String _unameField(int index) {
  final fields = Bytes(6 * 65);
  systemCall(_Call.systemName, addressOf(fields));
  return _textIn(fields, index * 65);
}

String _systemValue(String name) {
  final value = Bytes(256);
  final size = Bytes(8)..set64(0, value.length);
  final encoded = toCString(name);
  _sysctlbyname(addressOf(encoded), addressOf(value), addressOf(size), 0, 0);
  return _textIn(value, 0);
}

/// The text from [start] to the next zero.
String _textIn(Bytes bytes, int start) {
  var end = start;
  while (bytes.getUint8(end) != 0) {
    end++;
  }
  return textOf(bytes, start, end);
}

/// The path of the running program without links.
String programPath() {
  if (isWindows) return _windowsProgram();
  if (!isDarwin) {
    final (path, length) = readLink(toCString('/proc/self/exe'));
    return textOf(path, 0, length);
  }
  final size = Bytes(4)..set32(0, 0);
  _executablePath(0, addressOf(size));
  final path = Bytes(size.getInt32(0));
  _executablePath(addressOf(path), addressOf(size));
  final (resolved, length) = resolvePath(path);
  return textOf(resolved, 0, length);
}

/// The name that the program was started with, or null if it got none.
String? programName() {
  if (isWindows) return _windowsProgramName();
  if (isDarwin) {
    final arguments = loadInt64(_argumentsPointer());
    final first = loadInt64(arguments);
    return first == 0 ? null : textAt(first);
  }
  final (line, length) = readSystemFile('/proc/self/cmdline')!;
  return length == 0 ? null : _textIn(line, 0);
}
