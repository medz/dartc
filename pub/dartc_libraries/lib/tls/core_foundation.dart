part of 'tls.dart';

// The objects of CoreFoundation are integers, and 0 is none. What a function
// with "Create" or "Copy" in its name gives belongs to the caller.

final _foundation = DynamicLibrary.open(
  '/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation',
);

final _release = _foundation
    .lookupFunction<Void Function(IntPtr), void Function(int)>('CFRelease');
final _retain = _foundation
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>('CFRetain');
final _dataCreate = _foundation
    .lookupFunction<
      IntPtr Function(IntPtr, IntPtr, IntPtr),
      int Function(int, int, int)
    >('CFDataCreate');
final _dataLength = _foundation
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
      'CFDataGetLength',
    );
final _dataAddress = _foundation
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
      'CFDataGetBytePtr',
    );
final _arrayCreate = _foundation
    .lookupFunction<
      IntPtr Function(IntPtr, IntPtr, IntPtr, IntPtr),
      int Function(int, int, int, int)
    >('CFArrayCreate');
final _arrayCount = _foundation
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
      'CFArrayGetCount',
    );
final _arrayValue = _foundation
    .lookupFunction<IntPtr Function(IntPtr, IntPtr), int Function(int, int)>(
      'CFArrayGetValueAtIndex',
    );
final _dictionaryCreate = _foundation
    .lookupFunction<
      IntPtr Function(IntPtr, IntPtr, IntPtr, IntPtr, IntPtr, IntPtr),
      int Function(int, int, int, int, int, int)
    >('CFDictionaryCreate');
final _dictionaryValue = _foundation
    .lookupFunction<IntPtr Function(IntPtr, IntPtr), int Function(int, int)>(
      'CFDictionaryGetValue',
    );
final _stringCreate = _foundation
    .lookupFunction<
      IntPtr Function(IntPtr, IntPtr, Uint32),
      int Function(int, int, int)
    >('CFStringCreateWithCString');
final _stringRead = _foundation
    .lookupFunction<
      Uint8 Function(IntPtr, IntPtr, IntPtr, Uint32),
      int Function(int, int, int, int)
    >('CFStringGetCString');
final _errorCode = _foundation
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
      'CFErrorGetCode',
    );
final _errorText = _foundation
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
      'CFErrorCopyDescription',
    );

const _utf8 = 0x08000100;

/// The object that the variable [name] of a library holds.
int _constant(DynamicLibrary library, String name) =>
    loadInt64(library.lookup<IntPtr>(name).address);

int _makeData(Uint8List data) =>
    _withBytes(data, (address, length) => _dataCreate(0, address, length));

Uint8List _readData(int data) =>
    _bytesAt(_dataAddress(data), _dataLength(data));

int _makeString(String text) =>
    _stringCreate(0, addressOf(toCString(text)), _utf8);

String _readString(int string) {
  final bytes = Bytes(4096);
  final address = addressOf(bytes);
  return _stringRead(string, address, bytes.length, _utf8) == 0
      ? ''
      : textAt(addressOf(bytes));
}

Bytes _pointers(List<int> values) {
  final bytes = Bytes(8 * values.length);
  for (final (i, value) in values.indexed) {
    bytes.set64(8 * i, value);
  }
  return bytes;
}

/// An array that takes over the [values].
int _makeArray(List<int> values) {
  final array = _arrayCreate(
    0,
    addressOf(_pointers(values)),
    values.length,
    _foundation.lookup<Void>('kCFTypeArrayCallBacks').address,
  );
  values.forEach(_release);
  return array;
}

List<int> _readArray(int array) => [
  for (var i = 0; i < _arrayCount(array); i++) _arrayValue(array, i),
];

int _makeDictionary(Map<int, int> entries) {
  // One block, since the second allocation could move the first.
  final all = _pointers([...entries.keys, ...entries.values]);
  final address = addressOf(all);
  return _dictionaryCreate(
    0,
    address,
    address + 8 * entries.length,
    entries.length,
    _foundation.lookup<Void>('kCFTypeDictionaryKeyCallBacks').address,
    _foundation.lookup<Void>('kCFTypeDictionaryValueCallBacks').address,
  );
}
