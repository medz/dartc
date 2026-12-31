part of '../dartc_frontend.dart';

/// What `memory_primitives.dart` declares besides plain loads and stores.
extension on _Builder {
  _Typed? _memoryPrimitive(String name, List<_Typed> args) {
    ValueId word(int i) => _as(args[i], _Value.integer).word;
    return switch (name) {
      'allocateMemory' => _integer(
        _define(StaticCall(nativeAllocate, [word(0)])),
      ),
      'freeMemory' => _command(StaticCall(nativeFree, [word(0)])),
      'freeFunction' => _integer(_define(FunctionReference(nativeFree))),
      'moveBytes' => _command(
        CopySpan(_null.word, word(0), _null.word, word(1), word(2)),
      ),
      'fillBytes' => _command(FillSpan(_null.word, word(0), word(2), word(1))),
      'loadShared' => _integer(_define(ReadShared(word(0)))),
      'storeShared' => _command(WriteShared(word(0), word(1))),
      'compareExchange' => _integer(
        _define(
          StaticCall(compareExchange, [for (var i = 0; i < 3; i++) word(i)]),
        ),
      ),
      _ => null,
    };
  }
}
