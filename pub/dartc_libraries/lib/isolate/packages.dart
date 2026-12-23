part of 'internal.dart';

/// Names the package configuration of a program that wants to find the files of
/// its packages. A program does not know where it was compiled.
const _configName = 'DARTC_PACKAGE_CONFIG';

Uri? _packageConfig() {
  final path = readEnvironment()[_configName];
  return path == null ? null : Uri.base.resolveUri(Uri.file(path));
}

/// Where the file or directory of [uri] is, as the package configuration says.
Uri? _resolvePackageUri(Uri uri) {
  if (!uri.isScheme('package')) return uri;
  // The name of the package comes right after the scheme.
  if (uri.hasAuthority || uri.hasAbsolutePath) return null;
  final config = _packageConfig();
  final segments = uri.pathSegments;
  if (config == null || segments.length < 2 || segments.first.isEmpty) {
    return null;
  }
  final contents = readSystemFile(config.toFilePath());
  if (contents == null) return null;
  final (bytes, length) = contents;
  final text = utf8.decode(bufferOf(bytes).asUint8List(0, length));
  return switch (jsonDecode(text)) {
    {'packages': final List<Object?> packages} => _placeOf(
      packages,
      segments,
      config,
    ),
    _ => null,
  };
}

/// The file of the package among [packages] that the first segment names.
Uri? _placeOf(List<Object?> packages, List<String> segments, Uri config) {
  for (final package in packages) {
    if (package case {'name': final String name, 'rootUri': final String root}
        when name == segments.first) {
      Uri directory(Uri base, String path) =>
          base.resolve(path.endsWith('/') ? path : '$path/');
      final library = package['packageUri'];
      final base = directory(config, root);
      return (library is String ? directory(base, library) : base).resolve(
        segments.skip(1).map(Uri.encodeComponent).join('/'),
      );
    }
  }
  return null;
}
