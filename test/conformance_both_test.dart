@Tags(['conformance-both'])
library;

import 'package:test/test.dart' show Tags;

import 'support/co19.dart';

/// Resolves each program once for the two independent builds.
void main() => co19(Mode.values);
