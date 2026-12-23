part of 'internal.dart';

/// Names the package configuration of a program that wants to find the files of
/// its packages. A program does not know where it was compiled.
const _configName = 'DARTC_PACKAGE_CONFIG';

/// The package configuration, which stays the same as long as the isolate runs.
final Uri? _packageConfig = switch (environment[_configName]) {
  final path? => Uri.base.resolveUri(Uri.file(path)),
  null => null,
};

/// Where the libraries of each package in the configuration are.
final Map<String, Uri> _libraries = _readPackages();

Map<String, Uri> _readPackages() {
  final places = <String, Uri>{};
  final config = _packageConfig;
  if (config == null) return places;
  final contents = readSystemFile(config.toFilePath());
  if (contents == null) return places;
  final (bytes, length) = contents;
  final text = utf8.decode(bufferOf(bytes).asUint8List(0, length));
  if (jsonDecode(text) case {'packages': final List<Object?> packages}) {
    for (final package in packages) {
      if (package case {'name': final String name, 'rootUri': final String root}
          when !places.containsKey(name)) {
        Uri directory(Uri base, String path) =>
            base.resolve(path.endsWith('/') ? path : '$path/');
        final base = directory(config, root);
        final library = package['packageUri'];
        places[name] = library is String ? directory(base, library) : base;
      }
    }
  }
  return places;
}

/// Where the file or directory of [uri] is, as the package configuration says.
Uri? _resolvePackageUri(Uri uri) {
  if (!uri.isScheme('package')) return uri;
  // Most programs run without a configuration.
  final libraries = _libraries;
  if (libraries.isEmpty) return null;
  // The name of the package comes right after the scheme.
  const start = 'package:'.length;
  final text = '$uri', slash = text.indexOf('/', start);
  if (slash <= start) return null;
  final library = libraries[text.substring(start, slash)];
  if (library == null) return null;
  return Uri.parse('$library${uri.path.substring(slash + 1 - start)}');
}
