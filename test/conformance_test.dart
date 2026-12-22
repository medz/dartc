@Tags(['conformance'])
library;

import 'package:test/test.dart' show Tags;

import 'support/co19.dart';

/// Runs co19 through `pub/` alone.
void main() => co19(onlySsa: true);
