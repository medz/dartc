/// The types and functions that every Dart program sees. A member that is
/// `external` without a call to a primitive is one that the compiler knows, or
/// one that is not written yet. The compiler refuses the latter at its call.
library dart.core;

import 'dart:async' show Future, Zone;
import 'dart:collection';
import 'dart:convert' show Encoding, ascii, base64, utf8;
import 'dart:math' show Random, min;
import 'dart:typed_data'
    show Float32x4, Float64x2, Int32x4, TypedData, Uint16List, Uint8List;

import 'package:dartc_libraries/bytes.dart' show bytesOf;
import 'package:dartc_libraries/decimal.dart';
import 'package:dartc_libraries/event_loop.dart';
import 'package:dartc_libraries/iterables/iterables.dart';
import 'package:dartc_libraries/primitives.dart';
import 'package:dartc_libraries/system/system.dart' show readCurrentDirectory;
import 'package:dartc_libraries/printing.dart';
import 'package:dartc_libraries/resumed_body.dart';
import 'package:dartc_libraries/system/calendar.dart';
import 'package:dartc_libraries/system/system.dart';
import 'package:dartc_libraries/utf8.dart';

export 'dart:async'
    show
        Future,
        FutureExtensions,
        FutureIterable,
        FutureRecord2,
        FutureRecord3,
        FutureRecord4,
        FutureRecord5,
        FutureRecord6,
        FutureRecord7,
        FutureRecord8,
        FutureRecord9,
        ParallelWaitError,
        Stream;
export 'dart:collection' show IterableExtensions, NullableIterableExtensions;

part 'annotations.dart';
part 'arguments.dart';
part 'bigint.dart';
part 'bigint_inverse.dart';
part 'bigint_text.dart';
part 'bool.dart';
part 'comparable.dart';
part 'date_time.dart';
part 'digits.dart';
part 'double.dart';
part 'double_format.dart';
part 'double_parse.dart';
part 'double_text.dart';
part 'duration.dart';
part 'enum.dart';
part 'errors.dart';
part 'exceptions.dart';
part 'function.dart';
part 'identical.dart';
part 'int.dart';
part 'int_parse.dart';
part 'int_text.dart';
part 'invocation.dart';
part 'iterable.dart';
part 'iterator.dart';
part 'list.dart';
part 'map.dart';
part 'null.dart';
part 'num.dart';
part 'object.dart';
part 'pattern.dart';
part 'powers_of_ten.dart';
part 'print.dart';
part 'record.dart';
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
part 'set.dart';
part 'sink.dart';
part 'stacktrace.dart';
part 'line_trace.dart';
part 'stopwatch.dart';
part 'string.dart';
part 'string_buffer.dart';
part 'string_build.dart';
part 'string_case.dart';
part 'string_search.dart';
part 'string_sink.dart';
part 'symbol.dart';
part 'type.dart';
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
part 'weak.dart';
part 'whitespace.dart';
part 'wide.dart';
