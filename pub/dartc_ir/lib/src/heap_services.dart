part of '../ssa.dart';

// Functions of the collector that the libraries call.

/// Whether the collector calls a function of C.
const runningFinalizer = (library: 'dartc:runtime', name: 'insideRelease');

/// Keeps a native registration until its target dies.
const registerResource = (library: 'dartc:runtime', name: 'retainRegistration');

/// How often the collector has run.
const countCollections = (library: 'dartc:runtime', name: 'countCollections');
const accountExternal = (library: 'dartc:runtime', name: 'externalBytes');

/// Called after a reference is stored into an object that may be old.
const rememberStore = (library: 'dartc:runtime', name: 'remember');

/// Makes an array longer, where it is or elsewhere.
const growStorage = (library: 'dartc:runtime', name: 'growStorage');

/// Called with an array that nothing reads or writes any more.
const releaseStorage = (library: 'dartc:runtime', name: 'releaseStorage');

/// Whether a word is the address of an object that the collector owns.
const inArena = (library: 'dartc:runtime', name: 'inArena');

/// The bytes of an object, how many references it has and where each is. These
/// also take a copy of an object that lies elsewhere.
const sizeOfInstance = (library: 'dartc:runtime', name: 'size');
const numberOfPointers = (library: 'dartc:runtime', name: 'pointers');
const pointerOffset = (library: 'dartc:runtime', name: 'offset');

/// A new object with the numbers of such a copy, and no references yet.
const copyPayload = (library: 'dartc:runtime', name: 'copyPayload');

/// The address of a reference as a number, and the reference for such a number.
const wordOfReference = (library: 'dartc:runtime', name: 'wordOf');
const referenceOfWord = (library: 'dartc:runtime', name: 'valueOf');

/// Starts a thread for another isolate, and ends the thread of this one.
const startIsolate = (library: 'dartc:runtime', name: 'startIsolate');
const endIsolate = (library: 'dartc:runtime', name: 'endIsolate');
