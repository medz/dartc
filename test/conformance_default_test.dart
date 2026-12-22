@Tags(['conformance-default'])
library;

import 'package:test/test.dart' show Tags;

import 'support/co19.dart';

/// Runs co19 as the command builds by default.
void main() => co19(onlySsa: false);
