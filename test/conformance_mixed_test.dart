@Tags(['conformance-mixed'])
library;

import 'package:test/test.dart' show Tags;

import 'support/co19.dart';

/// Runs co19 as the command builds by default, with both compilers.
void main() => co19(const [.mixed]);
