import 'package:tls/src/cipher_instructions.dart';

/// Whether the Dart VM runs this program, and no compiler built it ahead of
/// time.
const isInVm = bool.fromEnvironment('dart.library.mirrors');

/// Whether this program can run what is written for instructions of AES. The
/// Dart VM runs the bodies of those functions instead, which are too slow for
/// anything else. A program of dartc has only the instructions.
final runsLanes = hasCipherInstructions() || isInVm;
