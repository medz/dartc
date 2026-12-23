part of 'system.dart';

// The words of 32 bits in front of each module. The compiler writes them.
const _moduleNumber = 12;
const _moduleId = 16;
const _codeBytes = 32;
const _dataBytes = 36;
const _pointerCount = 40;
const _signature = 44;
const _fileBytes = 48;
const _headerBytes = 64;

/// Puts the modules of the feature with this [number] at their places, unless
/// they are there. Gives what is wrong with one of them, or null.
///
/// One isolate at a time does this, for all of them.
String? loadFeature(int number) {
  while (compareExchange(featureLock(), 0, 1) != 0) {
    sleep(1000000);
  }
  final table = featureTable();
  final modules = loadInt32(table + 4);
  final list = table + loadInt32(table + 8 + 4 * (modules + number));
  String? fault;
  for (var i = loadInt32(list); i > 0 && fault == null; i--) {
    fault = _loadModule(loadInt32(list + 4 * i));
  }
  compareExchange(featureLock(), 1, 0);
  return fault;
}

/// The first bytes of a module are only there once all of it is.
String? _loadModule(int number) {
  final table = featureTable();
  final place = featureSpace() + (number << loadInt32(table));
  if (loadInt32(place + _codeBytes) != 0) return null;
  final name = textAt(table + loadInt32(table + 8 + 4 * number));
  final path = '${programPath()}.features/$name';
  final file = openFile(toCString(path), OpenFlags.read);
  if (file < 0) return '$path: ${errorMessage(-file)}';
  final header = Bytes(_headerBytes);
  final isWhole =
      readFile(file, header, 0, _headerBytes) == _headerBytes &&
      _belongs(header, number) &&
      seekFile(file, 0, .end) == header.getInt32(_fileBytes) &&
      _fill(file, header, place);
  final isMapped = isWhole && _enter(file, header, place);
  closeFile(file);
  return isMapped
      ? null
      : isWhole
      ? '$path cannot be mapped as code'
      : '$path is no module of this program';
}

/// Whether [header] is that of the module with this [number] from the build
/// that made the program, whose code has all the addresses in the other.
bool _belongs(Bytes header, int number) {
  for (var i = 0; i < 16; i++) {
    if (header.getUint8(_moduleId + i) != loadUint8(programId() + i)) {
      return false;
    }
  }
  return header.getInt32(_moduleNumber) == number;
}

/// Reads the constants with addresses to their place, and where these are. The
/// addresses count from the first module.
bool _fill(int file, Bytes header, int place) {
  final start = header.getInt32(_codeBytes);
  final data = Bytes.at(place + start, header.getInt32(_dataBytes));
  final pointers = Bytes(4 * header.getInt32(_pointerCount));
  seekFile(file, start, .start);
  if (!_readAll(file, data) || !_readAll(file, pointers)) return false;
  for (var at = 0; at < pointers.length; at += 4) {
    final pointer = place + pointers.getInt32(at);
    store64(pointer, loadInt64(pointer) + featureSpace());
  }
  return true;
}

bool _readAll(int file, Bytes bytes) {
  for (var done = 0; done < bytes.length;) {
    final count = readFile(file, bytes, done, bytes.length - done);
    if (count <= 0) return false;
    done += count;
  }
  return true;
}

/// Maps the code. macOS runs only what it knows the signature of.
bool _enter(int file, Bytes header, int place) {
  if (isWindows) return _enterWindows(file, header, place);
  if (isDarwin) {
    const addSignatures = 61;
    final start = header.getInt32(_signature);
    final signature = Bytes(24)
      ..set64(0, 0)
      ..set64(8, start)
      ..set64(16, header.getInt32(_fileBytes) - start);
    if (_fcntl(file, addSignatures, addressOf(signature)) != 0) return false;
  }
  return _tryMap(
        place,
        header.getInt32(_codeBytes),
        _readable | _executable,
        _private | _fixed,
        file,
      ) ==
      place;
}

/// Reads the code to its place, which is part of the image of the program.
/// Windows maps no file over that.
bool _enterWindows(int file, Bytes header, int place) {
  final length = header.getInt32(_codeBytes);
  seekFile(file, 0, .start);
  if (_readAll(file, Bytes.at(place, length)) && _makeCode(place, length)) {
    return true;
  }
  store32(place + _codeBytes, 0);
  return false;
}
