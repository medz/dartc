part of '../dartc_frontend.dart';

/// The functions of the runtime take words where those of C do.
const _takesWord = ForeignPrototype([_wordOfC], _wordOfC, 0, leaf: true);

/// What the runtime itself declares without a body.
extension on _Builder {
  _Typed _callRuntime(ExecutableElement target, List<_Typed> args) {
    ValueId word(int i) => _as(args[i], _Value.integer).word;
    final id = Declaration(library: 'dartc:runtime', name: target.name);
    if (target.returnType is NeverType) {
      _stop(
        _define(
          StaticCall(id, [for (var i = 0; i < args.length; i++) word(i)]),
        ),
      );
      throw const _Abrupt();
    }
    return switch (target.name) {
      'payloadOf' => _integer(_define(PayloadOf(args.single.word))),
      'moveBytes' => _command(
        CopySpan(_null.word, word(0), _null.word, word(1), word(2)),
      ),
      'stackWords' => _integer(_define(NewCells(_constantOf(word(0))!))),
      'quotient' => _integer(
        _define(IntQuotient(word(0), word(1), natural: true)),
      ),
      'callWith' => _integer(
        _define(ForeignCall(word(0), _takesWord, [word(1)])),
      ),
      'fillBytes' => _command(FillSpan(_null.word, word(0), word(2), word(1))),
      'heapState' ||
      'heapLayouts' ||
      'threadPool' ||
      'onlineFile' ||
      'workerCode' ||
      'caughtObject' ||
      'isolateState' ||
      'isolateTemplate' ||
      'isolateCode' ||
      'processEnding' ||
      'libraryLock' ||
      'libraryEnd' ||
      'hostEnd' ||
      'imageEnd' => _integer(_define(FunctionReference(id))),
      _ => _calling(id, args, _declared(target.returnType)!),
    };
  }
}
