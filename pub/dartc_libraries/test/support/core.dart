/// The parts of our dart:core that do not need its own `int` and `String`, so
/// the Dart VM can run them, with public names for what they are tested by.
library;

import 'dart:core';

import 'package:dartc_libraries/primitives.dart';

part 'bigint.dart';
part 'bigint_text.dart';
part 'digits.dart';
part 'double_format.dart';
part 'double_parse.dart';
part 'double_text.dart';
part 'int_parse.dart';
part 'int_text.dart';
part 'powers_of_ten.dart';
part 'whitespace.dart';

const intText = _intText;
const intRadixText = _intRadixText;
const parseInt = _parseInt;
const doubleText = _doubleText;
const doubleFixedText = _doubleFixedText;
const doubleExponentialText = _doubleExponentialText;
const doublePrecisionText = _doublePrecisionText;
const parseDouble = _parseDouble;
