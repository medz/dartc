import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:dartc/compiler_api.dart';
import 'package:dartc_compiler/emit.dart';
import 'package:dartc_compiler/image.dart';
import 'package:dartc_compiler/source.dart';
import 'package:dartc_compiler/src/driver/tls_asset.dart';
import 'package:dartc_compiler/src/native/call_block.dart';

import 'compiler.dart';
import 'identity.dart';
import 'profile.dart';

@Native<Pointer<Void> Function(Size, Size)>(symbol: 'calloc')
external Pointer<Void> _calloc(int count, int size);
@Native<Void Function(Pointer<Void>)>(symbol: 'free')
external void _free(Pointer<Void> address);

/// Runs each training program against a freshly mapped, unoptimized-for-profile
/// compiler in its normal exported ABI. Counts stay out of release images.
Future<List<PortableProfile>> trainHost(
  CompactCompiler trainingCompiler,
  SdkSources sdk,
  Target target,
  Directory scratch,
  List<File> programs,
) async {
  final layout = trainingCompiler.layout;
  final counted = countBlocks(
    trainingCompiler.module,
    resultOffset: CallBlock.resultWords,
  );
  final code = withTlsAsset(emitCode(counted, target: target), sdk, target);
  final mac = target.system == OperatingSystem.macos;
  final bytes = mac
      ? linkMachoLibrary(
          code,
          name: '@rpath/libprofile.dylib',
          identifier: 'libprofile.dylib',
        )
      : linkElfLibrary(code, name: 'libprofile.so');
  final profiles = <PortableProfile>[];
  for (final (i, program) in programs.indexed) {
    final file = File('${scratch.path}/train-$i.${mac ? 'dylib' : 'so'}');
    await file.writeAsBytes(bytes);
    final library = DynamicLibrary.open(file.absolute.path);
    try {
      final invoke = library
          .lookupFunction<
            Void Function(Pointer<Uint8>, IntPtr, Pointer<UintPtr>),
            void Function(Pointer<Uint8>, int, Pointer<UintPtr>)
          >('dartc_invoke');
      final result = File('${scratch.path}/application-$i');
      final request = utf8.encode(
        jsonEncode({
          'command': 'cli',
          'arguments': [program.absolute.path, '-o', result.path],
        }),
      );
      final block = _calloc(1, 4 * sizeOf<UintPtr>() + request.length);
      if (block == nullptr) throw OutOfMemoryError();
      final out = block.cast<UintPtr>();
      try {
        final input = (out + 4).cast<Uint8>();
        input.asTypedList(request.length).setAll(0, request);
        invoke(input, request.length, out);
        final response = jsonDecode(
          utf8.decode(Pointer<Uint8>.fromAddress(out[0]).asTypedList(out[1])),
        ) as Map;
        if (response['ok'] != true || response['exitCode'] != 0) {
          throw StateError(
            'Training compilation failed: ${response['stderr']}',
          );
        }
      } finally {
        _free(Pointer<Void>.fromAddress(out[0]));
        _free(Pointer<Void>.fromAddress(out[2]));
        _free(block);
      }
      final read = library
          .lookupFunction<
            Pointer<Uint64> Function(),
            Pointer<Uint64> Function()
          >('dartc_native_counts');
      profiles.add(
        PortableProfile.capture(
          layout,
          BlockProfile(read().asTypedList(layout.blocks)),
        ),
      );
    } finally {
      library.close();
    }
  }
  return profiles;
}
