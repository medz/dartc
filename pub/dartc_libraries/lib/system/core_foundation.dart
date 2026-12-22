/// The objects of macOS, which are integers here, and 0 is none. What a function
/// with "create" or "copy" in its name gives belongs to the caller, as does what
/// the ones with "make" give.
library;

import 'dart:ffi';
import 'dart:typed_data';

import 'package:dartc_libraries/primitives.dart';
import 'package:dartc_libraries/system/c_string.dart';
import 'package:dartc_libraries/system/system.dart' show textAt;

final foundation = DynamicLibrary.open(
  '/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation',
);

final release = foundation
    .lookupFunction<Void Function(IntPtr), void Function(int)>('CFRelease');
final retain = foundation
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>('CFRetain');
final dataCreate = foundation
    .lookupFunction<
      IntPtr Function(IntPtr, IntPtr, IntPtr),
      int Function(int, int, int)
    >('CFDataCreate');
final dataLength = foundation
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
      'CFDataGetLength',
    );
final dataAddress = foundation
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
      'CFDataGetBytePtr',
    );
final arrayCreate = foundation
    .lookupFunction<
      IntPtr Function(IntPtr, IntPtr, IntPtr, IntPtr),
      int Function(int, int, int, int)
    >('CFArrayCreate');
final arrayCount = foundation
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
      'CFArrayGetCount',
    );
final arrayValue = foundation
    .lookupFunction<IntPtr Function(IntPtr, IntPtr), int Function(int, int)>(
      'CFArrayGetValueAtIndex',
    );
final dictionaryCreate = foundation
    .lookupFunction<
      IntPtr Function(IntPtr, IntPtr, IntPtr, IntPtr, IntPtr, IntPtr),
      int Function(int, int, int, int, int, int)
    >('CFDictionaryCreate');
final dictionaryValue = foundation
    .lookupFunction<IntPtr Function(IntPtr, IntPtr), int Function(int, int)>(
      'CFDictionaryGetValue',
    );
final stringCreate = foundation
    .lookupFunction<
      IntPtr Function(IntPtr, IntPtr, Uint32),
      int Function(int, int, int)
    >('CFStringCreateWithCString');
final stringRead = foundation
    .lookupFunction<
      Uint8 Function(IntPtr, IntPtr, IntPtr, Uint32),
      int Function(int, int, int, int)
    >('CFStringGetCString');
final errorCode = foundation
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
      'CFErrorGetCode',
    );
final errorText = foundation
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
      'CFErrorCopyDescription',
    );

const _utf8 = 0x08000100;

/// The object that the variable [name] of a library holds.
int constant(DynamicLibrary library, String name) =>
    loadInt64(library.lookup<IntPtr>(name).address);

int makeData(Uint8List data) => dataCreate(0, startOf(data), data.length);

Uint8List readData(int data) => bytesAt(dataAddress(data), dataLength(data));

int makeString(String text) =>
    stringCreate(0, addressOf(toCString(text)), _utf8);

String readString(int string) {
  final bytes = Bytes(4096);
  return stringRead(string, addressOf(bytes), bytes.length, _utf8) == 0
      ? ''
      : textAt(addressOf(bytes));
}

Bytes pointers(List<int> values) {
  final bytes = Bytes(8 * values.length);
  for (final (i, value) in values.indexed) {
    bytes.set64(8 * i, value);
  }
  return bytes;
}

/// The functions with which a collection keeps its values.
int _calls(String name) => foundation.lookup<Void>(name).address;

/// An array that takes over the [values].
int makeArray(List<int> values) {
  final calls = _calls('kCFTypeArrayCallBacks');
  final array = arrayCreate(
    0,
    addressOf(pointers(values)),
    values.length,
    calls,
  );
  values.forEach(release);
  return array;
}

List<int> readArray(int array) => [
  for (var i = 0; i < arrayCount(array); i++) arrayValue(array, i),
];

int makeDictionary(Map<int, int> entries) {
  final keyCalls = _calls('kCFTypeDictionaryKeyCallBacks');
  final valueCalls = _calls('kCFTypeDictionaryValueCallBacks');
  // One block, since the second allocation could move the first.
  final all = pointers([...entries.keys, ...entries.values]);
  return dictionaryCreate(
    0,
    addressOf(all),
    addressOf(all) + 8 * entries.length,
    entries.length,
    keyCalls,
    valueCalls,
  );
}
