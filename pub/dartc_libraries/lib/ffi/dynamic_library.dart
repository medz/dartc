part of 'ffi.dart';

/// A library that the system loaded. The system gives one handle for all that
/// open the same.
@pragma('vm:isolate-unsendable')
final class DynamicLibrary._(final int _handle) {
  factory process() => ._(openLibrary(0));
  factory executable() => ._(openLibrary(0));

  factory open(String path) {
    final name = toCString(path);
    final handle = openLibrary(addressOf(name));
    if (handle == 0) throw ArgumentError.value(path, 'path', 'Cannot load');
    return ._(handle);
  }

  factory codeAsset(String assetId) {
    final handle = openAsset(assetId);
    if (handle == 0) {
      throw ArgumentError.value(assetId, 'assetId', 'Cannot load');
    }
    return ._(handle);
  }

  var _isClosed = false;

  int _find(String name) {
    if (_isClosed) throw StateError('The library is closed');
    // C ends a name at the first of these.
    if (name.contains('\u0000')) return 0;
    final text = toCString(name);
    return findSymbol(_handle, addressOf(text));
  }

  Pointer<T> lookup<T extends NativeType>(String symbolName) {
    final address = _find(symbolName);
    if (address == 0) {
      throw ArgumentError.value(symbolName, 'symbolName', 'Not found');
    }
    return ._(address);
  }

  bool providesSymbol(String symbolName) => _find(symbolName) != 0;

  void close() {
    if (_isClosed) throw StateError('The library is closed');
    _isClosed = true;
    closeLibrary(_handle);
  }

  @override
  bool operator ==(Object other) =>
      other is DynamicLibrary && _handle == other._handle;

  @override
  int get hashCode => _handle.hashCode;

  Pointer<Void> get handle => ._(_handle);
}

extension DynamicLibraryExtension on DynamicLibrary {
  F lookupFunction<T extends Function, F extends Function>(
    String symbolName, {
    bool isLeaf = false,
  }) => _function<T, F>(lookup<NativeFunction<T>>(symbolName).address, isLeaf);
}
