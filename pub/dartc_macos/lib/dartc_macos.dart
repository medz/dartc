import 'dart:typed_data';

export 'src/executable.dart' show linkMacho, linkMachoLibrary;
export 'src/format/layout.dart' show pageBytes;

/// Darwin arm64 PTHREAD_MUTEX_INITIALIZER in `<pthread.h>`.
Uint8List macosMutex() =>
    Uint8List(64)..buffer.asByteData().setUint32(0, 0x32aaaba7, .little);

/// Darwin arm64 PTHREAD_RECURSIVE_MUTEX_INITIALIZER in `<pthread.h>`.
Uint8List macosRecursiveMutex() =>
    Uint8List(64)..buffer.asByteData().setUint32(0, 0x32aaaba2, .little);
