/// Where `print` sends its lines.
library;

import 'package:dartc_libraries/primitives.dart';

/// Writes a line. A zone that handles printing puts its own function here, so
/// that a program without one holds no zones.
void Function(String line) printLine = writeLine;
