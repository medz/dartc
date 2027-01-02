import 'dart:io';
import 'dart:typed_data';

import 'cache.dart';

/// The libraries that come with dartc, which programs name by `dart:` and
/// `dartc:`.
final class StandardLibraries(
  /// What gives each Dart file, by its path below `lib/`.
  final Map<String, Uint8List Function()> files, {

  /// Where to keep which packages have no errors, if anywhere.
  final Cache? cache,

  /// Names what decides which errors a compiler finds that was built with
  /// these libraries.
  final String? checker,

  /// The code of what the runtime has in Dart, as `packRuntime` gives it, or
  /// null for the libraries of a checkout, which have its source.
  final Uint8List Function()? runtime,
  final String? runtimeSource,
}) {
  /// Reads the libraries in the repository [checkout].
  static StandardLibraries read(Uri checkout) => StandardLibraries({
    ..._filesBelow(checkout.resolve('pub/dartc_libraries/lib/')),
    for (final MapEntry(:key, :value) in _filesBelow(
      checkout.resolve('pub/tls/lib/'),
    ).entries)
      // Its sockets are for programs. `dart:io` has its own.
      if (key != 'io.dart' && key != 'src/socket.dart')
        pathInPackage('tls', key): value,
  }, runtimeSource: checkout.resolve(_runtimeSource).toFilePath());

  static const _runtimeSource = 'pub/dartc_runtime/lib/dart/runtime.dart';

  /// What a program has whose traces only name functions, instead of the files
  /// that find the lines and who waits.
  static const namesOnly = {
    'core/line_trace.dart': 'core/no_lines.dart',
    'async/callers.dart': 'async/no_callers.dart',
  };

  static Map<String, Uint8List Function()> _filesBelow(Uri directory) => {
    for (final path in [
      for (final file in Directory.fromUri(directory).listSync(recursive: true))
        if (file.path.endsWith('.dart'))
          file.uri.path.substring(directory.path.length),
    ]..sort())
      path: File.fromUri(directory.resolve(path)).readAsBytesSync,
  };

  /// The path below `lib/` of the file at [path] in the libraries of [package],
  /// which the libraries of the language use. The package that a program names
  /// can be another version of it.
  static String pathInPackage(String package, String path) =>
      '$_packages$package/$path';
  static const _packages = 'packages/';

  /// What a program can import with `dart:`.
  static const public = [
    'async',
    'collection',
    'convert',
    'core',
    'developer',
    'ffi',
    'io',
    'isolate',
    'math',
    'typed_data',
  ];

  /// What a program can import with `dartc:`, if the files are there. The
  /// collector and snapshots are for the compiler itself.
  static const _own = [
    'collector',
    'ffi',
    'linux',
    'memory',
    'snapshot',
    'thread',
  ];

  /// The libraries that no release has yet, and what only they use.
  static const unreleased = {
    'dartc/linux.dart',
    'dartc/linux/calls.dart',
    'dartc/linux/constants.dart',
    'dartc/linux/structs.dart',
    'dartc/memory.dart',
    'dartc/memory/allocators.dart',
    'dartc/memory/atomics.dart',
    'dartc/memory/pages.dart',
    'dartc/memory/places.dart',
    'dartc/memory/slices.dart',
    'dartc/memory/volatile.dart',
    'dartc/thread.dart',
    'system/epoll_event.dart',
    'system/epoll_event_arm64.dart',
    'system/linux_calls.dart',
    'system/pages.dart',
    'system/threads.dart',
    'system/word_waits.dart',
  };

  /// The version of the language that dartc compiles, which is also that of a
  /// library that names none.
  static const language = '3.14';

  /// What `fromEnvironment` and configurable imports know, with [declared].
  /// [Configurable URIs](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L21049-L21064)
  Map<String, String> environment(Map<String, String> declared) => {
    for (final name in public) 'dart.library.$name': 'true',
    for (final name in _own)
      if (files.containsKey('dartc/$name.dart')) 'dartc.library.$name': 'true',
    // Tools expect the version of a release here.
    ...const {'dart.vm.product': 'true', 'dart.version': '$language.0'},
    ...declared,
  };

  /// The URI of the file at [path] below `lib/`. A main file has the name of
  /// its library, and a part is below that. The others are for the libraries
  /// themselves, like those of packages.
  static Uri nameOf(String path) {
    final slash = path.indexOf('/');
    if (slash < 0 || path.startsWith(_packages)) {
      return Uri.parse('$_package$path');
    }
    final top = path.substring(0, slash), rest = path.substring(slash + 1);
    if (top == 'dartc') {
      final isPart = rest.contains('/');
      return Uri.parse(
        'dartc:${isPart ? rest : rest.replaceFirst('.dart', '')}',
      );
    }
    // Those with a line are what the others share.
    final name = public.contains(top) ? 'dart:$top' : 'dartc:_$top';
    return Uri.parse(rest == '$top.dart' ? name : '$name/$rest');
  }

  /// The path below `lib/` of the file that [uri] names, if it is one of
  /// these.
  static String? pathOf(Uri uri) {
    final text = '$uri';
    if (text.startsWith(_package)) return text.substring(_package.length);
    final [library, ...rest] = uri.path.split('/');
    final String top;
    if (uri.isScheme('dart')) {
      if (!public.contains(library)) return null;
      top = library;
    } else if (uri.isScheme('dartc')) {
      if (_own.contains(library)) {
        return 'dartc/$library${rest.isEmpty ? '.dart' : '/${rest.join('/')}'}';
      }
      if (!library.startsWith('_')) return null;
      top = library.substring(1);
    } else {
      return null;
    }
    return '$top/${rest.isEmpty ? '$top.dart' : rest.join('/')}';
  }

  /// How the libraries, and errors, name the package that they are in.
  static const _package = 'package:dartc_libraries/';
}
