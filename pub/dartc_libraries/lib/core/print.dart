part of 'core.dart';

/// Writes the text of [object] as a line, or gives it to the zone that asked
/// for that.
void print(Object? object) => printLine('$object');
