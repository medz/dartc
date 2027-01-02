import 'dart:io';

/// The `dart` of the Dart SDK: what runs these tests, or if `dartc test`
/// compiled them, the first on the path.
final officialDart =
    Uri.file(Platform.resolvedExecutable).pathSegments.last
        .startsWith(RegExp(r'dart(vm)?(\.exe)?$'))
    ? Platform.resolvedExecutable
    : 'dart';
