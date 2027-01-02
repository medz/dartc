part of '../ssa.dart';

// Functions of the collector that the libraries call.

/// Whether the collector calls a function of C.
const runningFinalizer = Declaration(
  library: 'dartc:runtime',
  name: 'insideRelease',
);

/// Keeps a native registration until its target dies.
const registerResource = Declaration(
  library: 'dartc:runtime',
  name: 'retainRegistration',
);

/// How often the collector has run.
const countCollections = Declaration(
  library: 'dartc:runtime',
  name: 'countCollections',
);
const accountExternal = Declaration(
  library: 'dartc:runtime',
  name: 'externalBytes',
);

/// Called after a reference is stored into an object that may be old.
const rememberStore = Declaration(library: 'dartc:runtime', name: 'remember');

/// As [rememberStore] after one element of an array was stored. The second
/// word is the index of the element.
const rememberElement = Declaration(
  library: 'dartc:runtime',
  name: 'rememberElement',
);

/// The address from which the identity hash of an object is made. It stays the
/// same when the object moves.
const hashAddress = Declaration(library: 'dartc:runtime', name: 'hashAddress');

/// Lets no object move until the same number is taken away again.
const holdObjects = Declaration(library: 'dartc:runtime', name: 'holdObjects');

/// Makes an array longer, where it is or elsewhere.
const growStorage = Declaration(library: 'dartc:runtime', name: 'growStorage');

/// Called with an array that nothing reads or writes any more.
const releaseStorage = Declaration(
  library: 'dartc:runtime',
  name: 'releaseStorage',
);

/// Whether a word is the address of an object that the collector owns.
const inArena = Declaration(library: 'dartc:runtime', name: 'inArena');

/// The bytes of an object.
const sizeOfInstance = Declaration(library: 'dartc:runtime', name: 'size');

/// Allocates a shallow copy of a heap object with the same class tag and size.
const cloneObject = Declaration(library: 'dartc:runtime', name: 'clone');

/// The address of the layouts of all classes.
const layoutTable = Declaration(library: 'dartc:runtime', name: 'layoutTable');

/// The address of a reference as a number, and the reference for such a number.
const wordOfReference = Declaration(library: 'dartc:runtime', name: 'wordOf');
const referenceOfWord = Declaration(library: 'dartc:runtime', name: 'valueOf');

/// Starts a thread for another isolate, and ends the thread of this one.
/// What has another isolate end while it runs, what this one calls then, and the
/// method of `Isolate` that needs both unless its priority is 1.
const interruptIsolate = Declaration(
  library: 'package:dartc_libraries/mailbox.dart',
  name: 'interruptIsolate',
);
const endInterrupted = Declaration(
  library: 'dart:isolate/internal.dart',
  name: '_obeyNow',
);
const killIsolate = Declaration(
  library: 'dart:isolate/internal.dart',
  name: 'Isolate.kill<object>',
);

const startIsolate = Declaration(
  library: 'dartc:runtime',
  name: 'startIsolate',
);
const endIsolate = Declaration(library: 'dartc:runtime', name: 'endIsolate');
