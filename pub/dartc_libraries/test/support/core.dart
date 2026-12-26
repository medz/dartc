/// The parts of our dart:core that do not need its own `int` and `String`, so
/// the Dart VM can run them, with public names for what they are tested by.
library;

import 'dart:collection';
import 'dart:convert' show Encoding, ascii, base64, utf8;
import 'dart:core';
import 'dart:math' show min;
import 'dart:typed_data' show Uint16List, Uint8List;

import 'package:dartc_libraries/bytes.dart' show bytesOf;
import 'package:dartc_libraries/decimal.dart';
import 'package:dartc_libraries/primitives.dart';
import 'package:dartc_libraries/system/system.dart' show readCurrentDirectory;
import 'package:dartc_libraries/utf8.dart';

part 'bigint.dart';
part 'bigint_inverse.dart';
part 'bigint_text.dart';
part 'digits.dart';
part 'double_format.dart';
part 'double_parse.dart';
part 'double_text.dart';
part 'int_parse.dart';
part 'int_text.dart';
part 'powers_of_ten.dart';
part 'regexp.dart';
part 'regexp_compiler.dart';
part 'regexp_escapes.dart';
part 'regexp_matcher.dart';
part 'regexp_parser.dart';
part 'regexp_properties.dart';
part 'regexp_sets.dart';
part 'regexp_steps.dart';
part 'regexp_terms.dart';
part 'runes.dart';
part 'string_buffer.dart';
part 'string_build.dart';
part 'string_case.dart';
part 'string_search.dart';
part 'unicode_case.dart';
part 'unicode_scripts.dart';
part 'unicode_sets.dart';
part 'uri.dart';
part 'uri_data.dart';
part 'uri_escapes.dart';
part 'uri_file.dart';
part 'uri_parser.dart';
part 'uri_parts.dart';
part 'uri_value.dart';
part 'whitespace.dart';
part 'wide.dart';

const intText = _intText;
const intRadixText = _intRadixText;
const parseInt = _parseInt;
const doubleText = _doubleText;
const doubleFixedText = _doubleFixedText;
const doubleExponentialText = _doubleExponentialText;
const doublePrecisionText = _doublePrecisionText;
const parseDouble = _parseDouble;

/// The members of our String as functions, since it is no type on the VM.
const textEquals = _textEquals;
const compareText = _compareText;
const textHash = _textHash;
const indexOfText = _indexOfText;
const lastIndexOfText = _lastIndexOfText;
const lastIndexOfMatch = _lastIndexOfMatch;
const textBetween = _textBetween;
const joinTwo = _joinTwo;
const repeatedText = _repeatedText;
const textOfCodes = _textOfCodes;
const replaceText = _replaceText;
const replaceFirstText = _replaceFirstText;
const replaceMatches = _replaceMatches;
const splitAtText = _splitAtText;
const splitAtMatches = _splitAtMatches;
const splitMapJoin = _splitMapJoin;
String lowerCase(String text) => _withCase(text, _lowerRanges, 0x41);
String upperCase(String text) => _withCase(text, _upperRanges, 0x61);
List<int> codeUnits(String text) => _CodeUnits(text);
Iterable<Match> textMatches(String text, String pattern, int start) =>
    _TextMatches(text, pattern, start);
