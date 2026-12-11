/// Builds dartc using an existing native compiler, without running the SDK.
library;

import 'build.dart' show build;

Future<void> main(List<String> arguments) => build(arguments);
