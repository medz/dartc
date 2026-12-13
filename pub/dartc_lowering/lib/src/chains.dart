part of '../dartc_lowering.dart';

extension on _Lowering {
  /// A batch contains only complete objects. Its fields cannot be observed
  /// until construction finishes. Only the head crosses a collecting call.
  Null _chain(ValueId result, NewChain chain) {
    BlockId block() => BlockId(_nextBlock++);
    ValueId fresh() => ValueId(_next++);
    final miss = block();
    final loop = block(), more = block(), done = block();
    final size = heapFormat.allocationSize(chain.values.length);
    final n = chain.length, zero = _add(ConstI64(0));
    final width = _add(ConstI64(size));
    final i = fresh(), tail = fresh();
    _split(Branch(n, Edge(miss, [zero, zero]), Edge(done, [zero])), miss, [
      i,
      tail,
    ]);
    final count = everyAllocation ? 1 : heapFormat.batchLength(size);
    final through = _add(AddI64(i, _add(ConstI64(count))));
    final sooner = _add(SelectI64(_add(SignedLessI64(n, through)), n, through));
    final end = _add(SelectI64(_add(SignedLessI64(n, zero)), through, sooner));
    final bytes = _add(MulI64(_add(SubI64(end, i)), width));
    final base = fresh();
    _reserve(base, chain.classTag, bytes, batch: true);
    final j = fresh(), previous = fresh(), at = fresh();
    _split(Jump(Edge(loop, [i, tail, base])), loop, [j, previous, at]);

    final value = _add(AddI64(j, _add(ConstI64(1))));
    final words = _wordsOf(chain, previous, value);
    final head = fresh();
    var last = value;
    // Where a link occupies an odd number of words, its last write
    // and the header of the next link share a pair store.
    if (words.length.isOdd) {
      final one = block(), two = block();
      _split(Branch(_add(EqualI64(value, end)), Edge(one), Edge(two)), one, []);
      _storeLinks(at, words);
      _split(Jump(Edge(more, [at])), two, [], cold: true);
      last = _add(AddI64(j, _add(ConstI64(2))));
      _storeLinks(at, [...words, ..._wordsOf(chain, at, last)]);
    } else {
      _storeLinks(at, words);
    }
    final paired = words.length.isOdd;
    final link = _add(paired ? AddI64(at, width) : CopyI64(at));
    final after = _add(AddI64(at, paired ? _add(ConstI64(2 * size)) : width));
    _split(
      Branch(
        _add(EqualI64(last, end)),
        Edge(more, [link]),
        Edge(loop, [last, link, after]),
      ),
      more,
      [head],
    );
    _split(
      Branch(
        _add(EqualI64(end, n)),
        Edge(done, [head]),
        Edge(miss, [end, head]),
      ),
      done,
      [result],
    );
    _young = {result};
    _allocation = null;
  }

  List<ValueId> _wordsOf(NewChain chain, ValueId previous, ValueId value) => [
    _add(ConstI64(chain.classTag)),
    for (final (field, word) in chain.values.indexed)
      if (field == chain.link)
        previous
      else if (word == null)
        value
      else
        _add(ConstI64(word)),
  ];

  void _storeLinks(ValueId at, List<ValueId> words) {
    for (final (i, word) in words.indexed) {
      _add(StoreWord(at, word, .word, i * 8));
    }
  }
}
