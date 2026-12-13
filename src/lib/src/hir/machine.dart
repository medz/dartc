import 'package:dartc_compiler/native.dart' show HeapEntry;

import 'value.dart';

/// Operations of the machine, which only the runtime uses.
///
/// Each is named after a function of the runtime's source.
enum HirMachineOp(
  final List<HirType> parameters,
  final HirType? result, [
  final HeapEntry? service,
]) {
  load64([.integer], .integer),
  store64([.integer, .integer], null),
  load32([.integer], .integer),
  load32Signed([.integer], .integer),
  store32([.integer, .integer], null),
  mapMemory([.integer], .integer),
  unmapMemory([.integer, .integer], null),
  zeroMemory([.integer, .integer], null),
  trap([], null),
  load8([.integer], .integer),
  store8([.integer, .integer], null),
  load16([.integer], .integer),
  store16([.integer, .integer], null),

  /// Truncating division by a divisor that is not 0.
  divide([.integer, .integer], .integer),

  /// How many low bits of a word that is not 0 are zero.
  trailingZeros([.integer], .integer),

  /// Numbers of 32 and of 64 bits.
  loadSingle([.integer], .float),
  storeSingle([.integer, .float], null),
  loadDouble([.integer], .float),
  storeDouble([.integer, .float], null),

  /// Where calls of C functions are prepared, and the call of one from there.
  callBlock([], .integer),
  callNative([.integer], null),

  /// Native callback entries and registration of their owning isolate.
  callbacks([], .integer),
  registerCallback([.integer], .integer),
  releaseCallback([.integer], null),

  /// The first call from C to be done later, or 0, and waiting for one.
  takePosted([], .integer),
  waitPosted([.integer], null),

  /// Where the ports that C can post to are kept, and the functions of C for
  /// those ports.
  nativePorts([], .integer),
  canReceiveNativeMessages([], .boolean),

  /// The isolated word that admitted senders set under the inbox lock.
  pollsImmediateKill([], .boolean),
  immediateKillAddress([], .integer),
  immediateKillPending([], .boolean),
  postCObject([], .integer),
  postInteger([], .integer),
  newNativePort([], .integer),
  closeNativePort([], .integer),

  /// Where the functions of the Dart API are, as a table, and their names,
  /// each ending with a 0, with a 0 after the last.
  apiTable([], .integer),
  apiNames([], .integer),

  /// A copy of the data that each isolate has, as it is at the start, in
  /// memory that `malloc` gave, or 0; and the function of C that runs an
  /// isolate, given the address of a word that has where that is.
  newIsolate([], .integer),
  isolateEntry([], .integer),
  lookupEntry([], .integer),

  /// Where the frame of the innermost call of a C function is.
  nativeFrame([], .integer),
  outputBuffer([], .integer),

  /// Where what the process has once is: the number of its arguments, their
  /// address, and the code that it ends with.
  processData([], .integer),
  write([.integer, .integer, .integer], null),
  formatDouble([.float, .integer, .integer], null),
  parseDouble([.integer], .float),
  resume([.integer, .integer, .reference, .reference], null),
  frameAddress([], .integer),
  codeStart([], .integer),
  frameInfo([.integer], .integer, .frameInfo),
  sourcePlaces([], .integer),

  /// Where the 16 bytes that identify the program are, or 0.
  buildIdentity([], .integer),
  handlers([], .integer),
  inlineStart([], .integer),
  clonePayload([.integer, .integer], .reference, .clonePayload),
  rememberOwner([.integer], null, .rememberOwner),
  objectHash([.integer], .integer, .objectHash),
  containsObject([.integer], .boolean, .containsObject),
  instanceBytes([.integer], .integer, .instanceBytes),
  edgeCount([.integer, .boolean], .integer, .edgeCount),
  edgeOffset([.integer, .integer], .integer, .edgeOffset),
  weakOffset([.integer, .integer], .integer, .weakOffset),
  selfContainedMessage([.integer], .boolean, .selfContainedMessage),
  attachment([.integer], .boolean, .attachment),
  watchNative([.integer], null, .watchNative),
  chargeExternal([.integer], null, .chargeExternal),
  takeCollected([], .reference, .takeCollected),
  inFinalizer([], .boolean, .inFinalizer),
  closeResources([], null, .closeResources),
  disposeArena([], null, .disposeArena),
  isSame([.reference, .reference], .boolean),
  classNumber([.reference], .integer),
  addressOf([.reference], .integer),

  /// The object at an address, which has to be one.
  objectAt([.integer], .reference),
  sine([.float], .float),
  cosine([.float], .float),
  tangent([.float], .float),
  arcSine([.float], .float),
  arcCosine([.float], .float),
  arcTangent([.float], .float),
  exponential([.float], .float),
  logarithm([.float], .float),
  arcTangent2([.float, .float], .float),
  power([.float, .float], .float),
  realTime([], .integer),
  steadyTime([], .integer),
  localTime([.integer], null),
  randomBits([], .integer),

  /// Waits for microseconds.
  pause([.integer], null);

  /// Gives access to the entries of the Dart API.
  bool get providesNativeApi => this == .apiTable || this == .apiNames;

  /// Makes an entry that tags and queues C messages available.
  bool get providesNativeMessageEntry =>
      providesNativeApi || this == .postCObject || this == .postInteger;
}
