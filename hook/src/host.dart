import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'lzma2.dart';
import 'memory.dart';

typedef Decoder = int Function(int, int, int, int, int);
typedef _Decode = Int64 Function(Int64, Int64, Int64, Int64, Int64);
typedef _Verify = Int64 Function(Int64, Int64, Int64, Int64);
typedef _Raw = Uint32 Function(
  Pointer<Uint8>,
  Pointer<Void>,
  Pointer<Uint8>,
  Pointer<Size>,
  Size,
  Pointer<Uint8>,
  Pointer<Size>,
  Size,
);
typedef _RawDart = int Function(
  Pointer<Uint8>,
  Pointer<Void>,
  Pointer<Uint8>,
  Pointer<Size>,
  int,
  Pointer<Uint8>,
  Pointer<Size>,
  int,
);
typedef _Properties = Uint32 Function(
  Pointer<Uint8>,
  Pointer<Void>,
  Pointer<Uint8>,
  Size,
);
typedef _FreeFilters = Void Function(Pointer<Uint8>, Pointer<Void>);
typedef _Sha = Pointer<Uint8> Function(Pointer<Uint8>, Uint32, Pointer<Uint8>);

/// Uses the decoder in the build process, then liblzma on Linux ARM64 and x64.
/// The packaged host library and the Dart implementation also work for cross builds.
final class InstallHost(final String? libraryPath) {
  static String? libraryAt(Uri native) => switch (Abi.current()) {
    .macosArm64 => native.resolve('macos_arm64/libdartc.dylib').toFilePath(),
    .linuxArm64 => native.resolve('linux_arm64/libdartc.so').toFilePath(),
    .linuxX64 => native.resolve('linux_x64/libdartc.so').toFilePath(),
    _ => null,
  };

  static final _process = DynamicLibrary.process();
  static bool _hasDecoder(DynamicLibrary library) =>
      library.providesSymbol('lzma_raw_buffer_decode') &&
      library.providesSymbol('lzma_properties_decode') &&
      library.providesSymbol('lzma_filters_free');

  DynamicLibrary? _openedLzma;
  DynamicLibrary? _findDecoder() {
    if (sizeOf<IntPtr>() != 8) return null;
    if (_hasDecoder(_process)) return _process;
    if (Abi.current() != Abi.linuxArm64 && Abi.current() != Abi.linuxX64) {
      return null;
    }
    final DynamicLibrary library;
    try {
      library = DynamicLibrary.open('liblzma.so.5');
    } on ArgumentError {
      return null;
    }
    if (_hasDecoder(library)) return _openedLzma = library;
    library.close();
    return null;
  }

  late final _provider = _findDecoder();
  late final _raw = _provider!.lookupFunction<_Raw, _RawDart>(
    'lzma_raw_buffer_decode',
  );
  late final _properties = _provider!
      .lookupFunction<
        _Properties,
        int Function(Pointer<Uint8>, Pointer<Void>, Pointer<Uint8>, int)
      >('lzma_properties_decode');
  late final _freeFilters = _provider!
      .lookupFunction<
        _FreeFilters,
        void Function(Pointer<Uint8>, Pointer<Void>)
      >('lzma_filters_free');
  static final _sha = _process
      .lookupFunction<
        _Sha,
        Pointer<Uint8> Function(Pointer<Uint8>, int, Pointer<Uint8>)
      >('CC_SHA256');

  DynamicLibrary? _opened;
  DynamicLibrary? _compiler(String symbol) {
    final path = libraryPath;
    if (path == null) return null;
    try {
      final library = _opened ??= DynamicLibrary.open(path);
      return library.providesSymbol(symbol) ? library : null;
    } on ArgumentError {
      // Cross builds can run on a host incompatible with its packaged library.
      return null;
    }
  }

  late final Decoder decode = _provider != null
      ? _systemDecode
      : _compiler('dartc_install_decode')
                ?.lookupFunction<_Decode, Decoder>('dartc_install_decode') ??
            lzDecode;

  int _systemDecode(int src, int end, int dst, int limit, int work) {
    final p = Pointer<Uint8>.fromAddress(work), filter = p.cast<Uint64>();
    // One LZMA2 filter and the end marker. liblzma owns its decoded options.
    filter[0] = 0x21;
    filter[1] = 0;
    filter[2] = -1;
    filter[3] = 0;
    (p + 32).value = 28; // A 64 MiB dictionary.
    if (_properties(p, nullptr, p + 32, 1) != 0) return 0;
    final used = (p + 40).cast<Size>()..value = 0;
    final written = (p + 48).cast<Size>()..value = 0;
    try {
      final status = _raw(
        p,
        nullptr,
        Pointer.fromAddress(src),
        used,
        end - src,
        Pointer.fromAddress(dst),
        written,
        limit - dst,
      );
      return status == 0 &&
              used.value == end - src &&
              written.value == limit - dst
          ? 1
          : 0;
    } finally {
      _freeFilters(p, nullptr);
    }
  }

  /// Restores and verifies the file in one zeroed allocation. The file view
  /// excludes SHA padding and scratch so dart:io can write it directly.
  void writeVerified(
    File target,
    int size,
    Digest digest,
    void Function(Uint8List) fill,
  ) {
    final padded = (size + 9 + 63) & ~63;
    final p = allocateZeroBytes(1, padded + 288);
    if (p == nullptr) throw OutOfMemoryError();
    try {
      final file = p.asTypedList(size);
      fill(file);
      if (!_verifies(p, file, padded, digest)) {
        throw const FormatException(
          'The linked dartc library has the wrong digest.',
        );
      }
      target.writeAsBytesSync(file);
    } finally {
      freeBytes(p);
    }
  }

  bool _verifies(Pointer<Uint8> p, Uint8List file, int padded, Digest digest) {
    if (file.length <= 0xffffffff && _process.providesSymbol('CC_SHA256')) {
      return Digest(_sha(p, file.length, p + padded).asTypedList(32)) == digest;
    }
    final library = _compiler('dartc_install_verify');
    if (library == null) return sha256.convert(file) == digest;
    final bytes = p.asTypedList(padded);
    bytes[file.length] = 0x80;
    ByteData.sublistView(bytes).setUint64(padded - 8, file.length * 8);
    final expected = (p + padded + 256).asTypedList(32);
    for (var i = 0; i < 32; i++) {
      expected[i] = digest.bytes[(i & ~3) + 3 - i % 4];
    }
    final verify = library
        .lookupFunction<_Verify, int Function(int, int, int, int)>(
          'dartc_install_verify',
        );
    return verify(
          p.address,
          p.address + padded,
          p.address + padded,
          p.address + padded + 256,
        ) ==
        1;
  }

  void close() {
    _openedLzma?.close();
    _opened?.close();
  }
}
