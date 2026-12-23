part of 'system.dart';

/// The text of [bytes] from [start] to [end]. What is not UTF-8 becomes
/// U+FFFD.
String textOf(Bytes bytes, int start, int end) =>
    utf8Text(bytes, start, end, true, false);

/// The text at [address] up to a zero.
String textAt(int address) {
  var length = 0;
  while (loadUint8(address + length) != 0) {
    length++;
  }
  return textOf(.at(address, length), 0, length);
}

/// The variables of a C library, which an Android app also gets from the system
/// after its process has started.
@Native<IntPtr>(symbol: 'environ')
external int _environment;

/// The variables that the program started with.
Map<String, String> _readEnvironment() {
  final variables = <String, String>{};
  void add(String entry) {
    final split = entry.indexOf('=');
    if (split > 0) {
      final name = entry.substring(0, split);
      variables[isWindows ? name.toUpperCase() : name] = entry.substring(
        split + 1,
      );
    }
  }

  if (isWindows) {
    _readWindowsVariables(add);
  } else if (isDarwin || isMobile) {
    var entries = isDarwin ? loadInt64(_environmentLocation()) : _environment;
    for (var entry = loadInt64(entries); entry != 0; entries += 8) {
      add(textAt(entry));
      entry = loadInt64(entries + 8);
    }
  } else if (readSystemFile('/proc/self/environ') case (
    final bytes,
    final length,
  )) {
    var start = 0;
    for (var i = 0; i < length; i++) {
      if (bytes.getUint8(i) != 0) continue;
      add(textOf(bytes, start, i));
      start = i + 1;
    }
  }
  return variables;
}

final environment = _readEnvironment();

/// The current directory, or null if it is gone or out of reach.
String? readCurrentDirectory() {
  if (isWindows) return _windowsDirectory();
  for (var size = 256; ; size *= 2) {
    final bytes = Bytes(size);
    final int result;
    if (isDarwin) {
      final found = _getcwd(addressOf(bytes), size);
      result = found == 0 ? _checked(-1) : 0;
    } else {
      result = systemCall(_Call.getCurrentDirectory, addressOf(bytes), size);
    }
    if (result == -ErrorCode.outOfRange) continue;
    if (result < 0) return null;
    return _textIn(bytes, 0);
  }
}
