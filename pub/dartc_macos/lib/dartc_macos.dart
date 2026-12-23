/// Links and signs Mach-O images.
library;

import 'dart:typed_data';

export 'src/executable.dart' show linkMacho, linkMachoLibrary, signCode;
export 'src/format/code_signature.dart' show codeSignatureSize;

/// Darwin's PTHREAD_MUTEX_INITIALIZER in `<pthread.h>`.
Uint8List macosMutex() =>
    Uint8List(64)..buffer.asByteData().setUint32(0, 0x32aaaba7, .little);

/// Darwin's PTHREAD_RECURSIVE_MUTEX_INITIALIZER in `<pthread.h>`.
Uint8List macosRecursiveMutex() =>
    Uint8List(64)..buffer.asByteData().setUint32(0, 0x32aaaba2, .little);
