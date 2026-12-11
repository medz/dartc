// Libraries that programs load.
import 'dart:_heap/machine.dart' show load8, store8;
import 'dart:_internal' show programFile;
import 'dart:convert' show utf8;

@Native<Pointer<Void> Function(Pointer<Uint8>, Int32)>(symbol: 'dlopen')
external Pointer<Void> _dlopen(Pointer<Uint8> name, int mode);

@Native<Pointer<Void> Function(Pointer<Void>, Pointer<Uint8>)>(symbol: 'dlsym')
external Pointer<Void> _dlsym(Pointer<Void> library, Pointer<Uint8> name);

@Native<Int32 Function(Pointer<Void>)>(symbol: 'dlclose')
external int _dlclose(Pointer<Void> library);

@Native<Pointer<Uint8> Function()>(symbol: 'dlerror')
external Pointer<Uint8> _dlerror();

@Native<Pointer<Uint8> Function(Pointer<Uint8>, Pointer<Uint8>)>(
  symbol: 'realpath',
)
external Pointer<Uint8> _realPath(Pointer<Uint8> path, Pointer<Uint8> into);

@Native<Pointer<Uint8> Function(Size)>(symbol: 'malloc')
external Pointer<Uint8> _mallocBytes(int count);

@Native<Void Function(Pointer<Void>)>(symbol: 'free')
external void _freeBytes(Pointer<Void> address);

/// What [use] gives for [text] as C has it.
R _withText<R>(String text, R Function(Pointer<Uint8> text) use) {
  final bytes = utf8.encode(text);
  final copy = _mallocBytes(bytes.length + 1);
  final start = copy._address;
  for (var i = 0; i < bytes.length; i++) {
    store8(start + i, bytes[i]);
  }
  store8(start + bytes.length, 0);
  try {
    return use(copy);
  } finally {
    _freeBytes(copy.cast());
  }
}

/// The text at [pointer], which a 0 ends.
String _textAt(Pointer<Uint8> pointer) {
  if (pointer._address == 0) return '';
  final bytes = <int>[];
  for (var at = pointer._address; load8(at) != 0; at++) {
    bytes.add(load8(at));
  }
  return utf8.decode(bytes, allowMalformed: true);
}

DynamicLibrary _load(String? path) {
  // Like the official runtime: as needed, and where others do not see it.
  const isLazy = 1;
  final handle = path == null
      ? _dlopen(nullptr, isLazy)
      : _withText(path, (text) => _dlopen(text, isLazy));
  if (handle._address == 0) {
    throw ArgumentError(
      "Failed to load dynamic library '$path': ${_textAt(_dlerror())}",
    );
  }
  return DynamicLibrary._(handle._address);
}

@patch
DynamicLibrary _open(String path) => _load(path);

@patch
DynamicLibrary _processLibrary() => DynamicLibrary._(_anyLibrary);

@patch
DynamicLibrary _executableLibrary() => _load(null);

@patch
DynamicLibrary _codeAsset(String assetId) {
  final at = _assetIndex(assetId);
  if (at < 0) throw ArgumentError("No asset with id '$assetId' found.");
  // Opened anew, so that closing it leaves what @Native functions use.
  return _openAsset(assetId, _assets[at + 1]);
}

/// The libraries of code assets that were opened, at the index of their
/// IDs in `_assets`.
final _assetLibraries = <DynamicLibrary?>[];

/// The index of [id] in `_assets`, or -1 if nothing supplies it.
int _assetIndex(String id) {
  for (var at = 0; at < _assets.length; at += 2) {
    if (_assets[at] == id) return at;
  }
  return -1;
}

/// The library that supplies the asset [id], or null if nothing does.
DynamicLibrary? _assetLibrary(String id) {
  final at = _assetIndex(id);
  if (at < 0) return null;
  if (_assetLibraries.isEmpty) {
    _assetLibraries.length = _assets.length;
  }
  return _assetLibraries[at] ??= _openAsset(id, _assets[at + 1]);
}

DynamicLibrary _openAsset(String id, String placement) {
  if (placement == 'process') return DynamicLibrary._(_anyLibrary);
  final isSystem = placement.startsWith('system:');
  final name = placement.substring(isSystem ? 7 : 8);
  final path = isSystem ? name : '${_programDirectory(id)}/$name';
  final handle = _withText(path, (text) => _dlopen(text, 1));
  if (handle._address == 0) {
    final where = isSystem ? 'from the system library' : 'placed at';
    throw ArgumentError(
      "Couldn't load asset $id, $where $name ($path): ${_textAt(_dlerror())}",
    );
  }
  return DynamicLibrary._(handle._address);
}

/// The directory of this executable, with links resolved.
String _programDirectory(String id) {
  final path = programFile();
  // As long as any path, PATH_MAX, can be.
  final real = _mallocBytes(4096);
  final isKnown =
      path != null &&
      _withText(path, (text) => _realPath(text, real)._address != 0);
  final resolved = isKnown ? _textAt(real) : null;
  _freeBytes(real.cast());
  if (resolved == null) {
    throw ArgumentError(
      "Couldn't load asset $id: this executable's path is unknown.",
    );
  }
  return resolved.substring(0, resolved.lastIndexOf('/'));
}

@patch
final class DynamicLibrary {
  final int _handle;
  bool _isClosed = false;

  DynamicLibrary._(this._handle);

  void _check() {
    if (_isClosed) throw StateError('Cannot lookup symbols in closed library.');
  }

  Pointer<Void> get _pointer => Pointer<Never>._(_handle);

  @patch
  Pointer<T> lookup<T extends NativeType>(String symbolName) {
    _check();
    final found = _withText(symbolName, (name) => _dlsym(_pointer, name));
    if (found._address == 0) {
      throw ArgumentError(
        "Failed to lookup symbol '$symbolName': ${_textAt(_dlerror())}",
      );
    }
    return Pointer<Never>._(found._address);
  }

  @patch
  bool providesSymbol(String symbolName) {
    _check();
    return _withText(
      symbolName,
      (name) => _dlsym(_pointer, name)._address != 0,
    );
  }

  @patch
  int getHandle() => _handle;

  String toString() => 'DynamicLibrary: handle=${_hex(_handle)}';

  @patch
  void close() {
    if (_isClosed) return;
    _isClosed = true;
    // The process is no library that was opened.
    if (_handle != _anyLibrary) _dlclose(_pointer);
  }
}

/// The address of what is called [symbol] in the library that supplies
/// [asset], else anywhere in the process, as `Native` documents.
int _resolveNative(String symbol, String asset) {
  final library = _assetLibrary(asset);
  if (library != null) {
    final found = _withText(symbol, (name) => _dlsym(library._pointer, name));
    if (found._address != 0) return found._address;
  }
  final process = DynamicLibrary._(_anyLibrary);
  final found = _withText(symbol, (name) => _dlsym(process._pointer, name));
  if (found._address != 0) return found._address;
  if (library != null) {
    throw ArgumentError(
      "Couldn't resolve native function '$symbol' in asset $asset "
      "(${_assets[_assetIndex(asset) + 1]}) or the process: "
      "${_textAt(_dlerror())}",
    );
  }
  throw ArgumentError(
    "Couldn't resolve native function '$symbol' in '$asset' : "
    "No asset with id '$asset' found. No available native assets. "
    "Attempted to fallback to process lookup. ${_textAt(_dlerror())}.",
  );
}
