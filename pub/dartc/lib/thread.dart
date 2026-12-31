/// Waiting for other threads. This is an experiment: a later version may change
/// it. It is `dartc:thread`, which only dartc knows.
///
/// With another compiler all of it throws an [UnsupportedError].
/// `bool.fromEnvironment('dartc.library.thread')` tells whether it works.
library;

export 'src/thread/waiting.dart' if (dartc.library.thread) 'dartc:thread';
