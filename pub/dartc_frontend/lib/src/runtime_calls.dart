part of '../dartc_frontend.dart';

/// What the runtime itself declares without a body.
extension on _Builder {
  _Typed _callRuntime(ExecutableElement target, List<_Typed> args) {
    ValueId word(int i) => _as(args[i], _Value.integer).word;
    final id = Declaration(library: 'dartc:runtime', name: target.name);
    return switch (target.name) {
      'payloadOf' => _integer(_define(PayloadOf(args.single.word))),
      'moveBytes' => _command(
        CopySpan(_null.word, word(0), _null.word, word(1), word(2)),
      ),
      'fillBytes' => _command(FillSpan(_null.word, word(0), word(2), word(1))),
      _ when args.isEmpty => _integer(_define(FunctionReference(id))),
      _ => _calling(id, args, _declared(target.returnType)!),
    };
  }
}
