import 'dart:isolate';

/// Prints what each URI of a package leads to.
Future<void> main() async {
  print(await Isolate.packageConfig);
  for (final uri in [
    'package:near/a b/c.dart',
    'package:far/d.dart',
    'package:other/e.dart',
    'package:near',
    'file:///f.dart',
  ]) {
    print(await Isolate.resolvePackageUri(Uri.parse(uri)));
  }
}
