part of 'core.dart';

// Instead of `line_trace.dart` in a program whose traces only name functions.

StackTrace _traceAt(int record) => _CallTrace(record);
