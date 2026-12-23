/// What a program can tell the tools of a developer.
///
/// No tool can attach to a compiled program, so nothing here records or sends
/// anything. The callbacks of the program run as ever.
library dart.developer;

import 'dart:async';

import 'package:dartc_libraries/isolate/isolate.dart' show Isolate;
import 'package:dartc_libraries/primitives.dart';

part 'creation_tracking.dart';
part 'extension.dart';
part 'http_profiling.dart';
part 'native_runtime.dart';
part 'profiler.dart';
part 'service.dart';
part 'timeline.dart';

/// Would stop the program for a debugger. None can continue it, so it goes on.
bool debugger({bool when = true, String? message}) => when;

Object? inspect(Object? object) => object;

void log(
  String message, {
  DateTime? time,
  int? sequenceNumber,
  int level = 0,
  String name = '',
  Zone? zone,
  Object? error,
  StackTrace? stackTrace,
}) {}

/// The barrier makes no progress, as its contract allows.
int get reachabilityBarrier => 0;
