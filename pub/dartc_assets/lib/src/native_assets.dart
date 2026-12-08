import 'package:yaml/yaml.dart';

/// What programs ask `fromEnvironment` for to find their native assets.
const nativeAssetsKey = 'dart.dartc.native-assets';

const _paths = {'absolute', 'relative', 'system'};
const _places = {'process', 'executable'};

/// Reads [text], a `native_assets.yaml` as the Dart SDK writes it, for
/// [target] such as `linux_x64`. Gives a line for each asset with its id, kind
/// and path, which tabs part, as programs read it.
///
/// Only executables find assets relative to themselves, so [isProgram] tells
/// whether `relative` paths may be there.
///
/// Throws [FormatException] if [text] is not such a mapping.
String readNativeAssets(String text, String target, {required bool isProgram}) {
  final Object? root;
  try {
    root = loadYaml(text);
  } on YamlException catch (error) {
    throw FormatException(error.message);
  }
  final targets = switch (root) {
    {'format-version': [1, ...]} => root['native-assets'] ?? const {},
    _ => throw const FormatException('Expected format-version 1.'),
  };
  if (targets is! Map) throw const FormatException('Expected native-assets.');
  final assets = targets[target] ?? const {};
  if (assets is! Map) throw FormatException('Expected assets for $target.');
  return [
    for (final MapEntry(:key, :value) in assets.entries)
      _line(key, value, isProgram: isProgram),
  ].join('\n');
}

String _line(Object? id, Object? place, {required bool isProgram}) {
  final (kind, path) = switch (place) {
    [final String kind, final String path] when _paths.contains(kind) => (
      kind,
      path,
    ),
    [final String kind] when _places.contains(kind) => (kind, ''),
    _ => throw FormatException('Unknown place of asset $id: $place'),
  };
  if (id is! String || id.isEmpty) {
    throw FormatException('Expected the id of an asset: $id');
  }
  for (final part in [id, path]) {
    if (part.contains('\t') || part.contains('\n')) {
      throw FormatException('Tabs and line breaks are not supported: $part');
    }
  }
  if (kind == 'relative' && !isProgram) {
    throw FormatException('Only executables find $id relative to themselves.');
  }
  return '$id\t$kind\t$path';
}
