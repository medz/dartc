part of '../dartc_frontend.dart';

/// What the functions of these names call, which gives a word for words.
const _answers = {
  'monotonicNanoseconds': monotonicTime,
  'allocateMemory': nativeAllocate,
  'compareExchange': compareExchange,
  'collections': countCollections,
  'findSymbol': findSymbol,
  'closeLibrary': closeLibrary,
  'holdObjects': holdObjects,
  'objectSize': sizeOfInstance,
  'objectLayouts': layoutTable,
};

/// As [_answers], where nothing is given.
const _commands = {
  'freeMemory': nativeFree,
  'setThreadValue': setThreadValue,
  'claimThread': claimCallbacks,
  'returnFromC': returnFromC,
  'addExternalBytes': accountExternal,
};

/// What the functions of these names give the address of.
const _places = {
  'freeFunction': nativeFree,
  'trampolines': trampolines,
  'sharedWord': sharedWord,
};

/// As [_places], of what only a program in parts has.
const _ofParts = {
  'featureSpace': featureSpace,
  'featureTable': featureTable,
  'featureLock': featureLock,
  'programId': programId,
};

extension on _Builder {
  /// What the function that the runtime has for [name] gives, or where it is.
  _Typed? _ofRuntime(String name, List<_Typed> args) {
    StaticCall call(Declaration id) =>
        StaticCall(id, [for (final arg in args) _as(arg, _Value.integer).word]);
    if (_answers[name] case final id?) return _integer(_define(call(id)));
    if (_commands[name] case final id?) return _command(call(id));
    if (_places[name] case final id?) {
      return _integer(_define(FunctionReference(id)));
    }
    if (_ofParts[name] case final id?) {
      // A program that is one whole has none.
      return _integer(
        sources._features == null
            ? _literal(0)
            : _define(FunctionReference(id)),
      );
    }
    return null;
  }
}
