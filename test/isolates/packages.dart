import 'dart:isolate';

/// Prints where the package configuration is and what each URI leads to.
Future<void> main(List<String> uris) async {
  void both(Uri? one, Uri? other) {
    if (one != other) throw StateError('$one is not $other');
    print(one);
  }

  both(await Isolate.packageConfig, Isolate.packageConfigSync);
  for (final uri in uris.map(Uri.parse)) {
    both(
      await Isolate.resolvePackageUri(uri),
      Isolate.resolvePackageUriSync(uri),
    );
  }
}
