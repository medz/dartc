import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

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

/// Profiles each supported output target through the native ABI on the build host.
/// A fresh mapping gives each compilation independent block counts.
Future<List<PortableProfile>> trainHost(
  CompactCompiler trainingCompiler,
  SdkSources sdk,
  Target host,
  Directory scratch,
  List<File> programs,
) async {
  final layout = trainingCompiler.layout;
  final counted = countBlocks(
    trainingCompiler.module,
    resultOffset: CallBlock.resultWords,
  );
  final code = withTlsAsset(emitCode(counted, target: host), sdk, host);
  final mac = host.system == OperatingSystem.macos;
  final bytes = mac
      ? linkMachoLibrary(
          code,
          name: '@rpath/libprofile.dylib',
          identifier: 'libprofile.dylib',
        )
      : linkElfLibrary(code, name: 'libprofile.so');
  final profiles = <PortableProfile>[];
  for (final (i, program) in programs.indexed) {
    final visits = Uint64List(layout.blocks);
    for (final target in Target.values) {
      final file = File(
        '${scratch.path}/train-$i-${target.name}.${mac ? 'dylib' : 'so'}',
      );
      await file.writeAsBytes(bytes);
      final library = DynamicLibrary.open(file.absolute.path);
      try {
        final output = File('${scratch.path}/application');
        _compile(library, [
          program.absolute.path,
          '--target=${target.label}',
          '-o',
          output.path,
        ]);
        final counts = library
            .lookupFunction<
              Pointer<Uint64> Function(),
              Pointer<Uint64> Function()
            >('dartc_native_counts');
        final observed = counts().asTypedList(layout.blocks);
        // The same backend can serve several systems. Charge its work once.
        for (var block = 0; block < visits.length; block++) {
          if (observed[block] > visits[block]) visits[block] = observed[block];
        }
      } finally {
        library.close();
        await file.delete();
      }
    }
    profiles.add(PortableProfile.capture(layout, BlockProfile(visits)));
  }
  return profiles;
}

void _compile(DynamicLibrary library, List<String> arguments) {
  final invoke = library
      .lookupFunction<
        Void Function(Pointer<Uint8>, IntPtr, Pointer<UintPtr>),
        void Function(Pointer<Uint8>, int, Pointer<UintPtr>)
      >('dartc_invoke');
  final request = utf8.encode(
    jsonEncode({'command': 'cli', 'arguments': arguments}),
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
      throw StateError('Training compilation failed: ${response['stderr']}');
    }
  } finally {
    _free(Pointer<Void>.fromAddress(out[0]));
    _free(Pointer<Void>.fromAddress(out[2]));
    _free(block);
  }
}
