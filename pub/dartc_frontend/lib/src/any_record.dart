part of '../dartc_frontend.dart';

/// Records of any kind. Where a program has few boxes, its code for each of
/// them takes less than functions for all. Their `==` and `hashCode` always
/// have such code, as maps ask for these most.
extension on _Builder {
  /// One constant per record tag.
  ValueId _byBox(ValueId record, List<_RecordBox> boxes, List<String> refs) {
    if (refs.every((s) => s == refs.first)) {
      return _define(ConstantReference(refs.first));
    }
    final table = sources._tableOf(
      ConstantTable(boxes.map((b) => b.tag), refs),
    );
    return _define(SelectedConstant(_define(ClassTag(record)), table));
  }

  /// With one layout the tag need only select the text before each field.
  _Typed _boxedText(ValueId word) {
    final boxes = sources._madeBoxes;
    if (!boxes._sharesRecords) {
      return _selectByTag(boxes._shapesByTag, () => _define(ClassTag(word)), (
        own,
        _,
        _,
      ) {
        final record = own.length == 1
            ? _fieldsIn(word, own.single)
            : _unboxed(word, own.first.kind.general);
        _exit(_stringOf(record));
        throw const _Abrupt();
      });
    }
    final layout = boxes.first;
    if (boxes.any((box) => box.kinds != layout.kinds)) {
      return _callOwn('_recordText', const [], [.of(_Value.managed, word)]);
    }
    return _recordText(
      _fieldsIn(word, layout),
      (i) => .of(
        _Value.string,
        _byBox(word, boxes, [
          for (final box in boxes)
            sources._string(_fieldPrefix(box.kind, i)).symbol,
        ]),
      ),
    );
  }

  /// What `recordForm` tells of [record].
  _Typed _anyForm(_Typed record) => _defer(
    const Declaration(library: 'dartc:general', name: 'recordForm'),
    [_toGeneral(record)],
    _Value.managed,
    (f, words) {
      final boxes = f.sources._madeBoxes;
      final form = f._byBox(words.single.word, boxes, [
        for (final box in boxes) f.sources._formOf(box.kind).reference!,
      ]);
      return f._toGeneral(.of(f.sources._typeForm.kind, form));
    },
  );

  /// What `recordKinds` tells of [record].
  _Typed _anyKinds(_Typed record) => _defer(
    const Declaration(library: 'dartc:general', name: 'recordKinds'),
    [_toGeneral(record)],
    _Value.integer,
    (f, words) {
      final layouts = f.sources._madeBoxes._layoutsByTag;
      final tag = f._define(ClassTag(words.single.word));
      final runs = f._denseRuns([for (final (t, _) in layouts) t]);
      if (runs case [final run]
          when run.length == layouts.length && layouts._hasSeveralLayouts) {
        return f._readTagRun(f._slotsOf(f.model.intType), tag, run, {
          for (final (t, box) in layouts) t: _bits(box.kinds),
        });
      }
      return f._selectByTag(
        layouts,
        () => tag,
        (box, _, _) => f._integer(f._literal(box.kinds)),
      );
    },
  );
}
