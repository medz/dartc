part of '../dartc_frontend.dart';

/// Records of any kind. Where a program has few boxes, its code for each of
/// them takes less than functions for all. Their `==` and `hashCode` always
/// have such code, as maps ask for these most.
extension on _Builder {
  bool get _sharesRecords {
    final boxes = sources._madeBoxes;
    return boxes.length > _few &&
        boxes.every((box) => box.kind.fields.length <= 32);
  }

  /// What `recordForm` tells of [record].
  _Typed _anyForm(_Typed record) => _defer(
    const Declaration(library: 'dartc:general', name: 'recordForm'),
    [_toGeneral(record)],
    _Value.managed,
    (f, words) => f._selectByTag(
      [
        for (final box in f.sources._madeBoxes)
          (box.tag, f.sources._formOf(box.kind)),
      ],
      () => f._define(ClassTag(words.single.word)),
      (form, _, _) => f._toGeneral(f._formObject(form)),
    ),
  );

  /// What `recordKinds` tells of [record].
  _Typed _anyKinds(_Typed record) => _defer(
    const Declaration(library: 'dartc:general', name: 'recordKinds'),
    [_toGeneral(record)],
    _Value.integer,
    (f, words) {
      final kinds = {
        for (final box in f.sources._madeBoxes) box.tag: box.kinds,
      };
      final tag = f._define(ClassTag(words.single.word));
      return switch (f._denseRuns(kinds.keys)) {
        [final run] when run.length == kinds.length => f._tellByTag(
          f.model.intType,
          tag,
          kinds.map((tag, bits) => MapEntry(tag, _bits(bits))),
          (_) => f._unreachable(),
        ),
        _ => f._selectByTag(
          [for (final MapEntry(:key, :value) in kinds.entries) (key, value)],
          () => tag,
          (bits, _, _) => f._integer(f._literal(bits)),
        ),
      };
    },
  );
}
