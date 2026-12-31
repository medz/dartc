/// Memory outside of the heap. This is an experiment: a later version may change
/// it. It is `dartc:memory`, which only dartc knows.
///
/// With another compiler it goes through `dart:ffi`. The operations for several
/// threads throw an [UnsupportedError] there, since that has none.
/// `bool.fromEnvironment('dartc.library.memory')` tells whether they work.
library;

export 'src/memory/address.dart' if (dartc.library.memory) 'dartc:memory';
