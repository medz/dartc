part of '../dartc_runtime.dart';

/// What each of the threads of a collection runs. It finds the memory that they
/// share at its parameter.
///
/// The first mark of an object tells who has it. So the threads may push it
/// before they read its header, and more than once.
final class _SharedTracer(_Features features, final int _places)
    extends _Tracer {
  this : super(features, _traceShare);

  late final ValueId control, base;

  void _lock(WordBlock b) => b.call(_lockTrace, [control]);
  void _unlock(WordBlock b) =>
      b.add(ReleaseWord(b.offset(control, _traceLock), b.number(0)));

  LirFunction build() {
    final entry = f.block(1), take = f.block();
    control = entry.read(entry.parameters.single, _self);
    heap = entry.read(control, _traced);
    start = entry.read(heap, _start);
    low = entry.wordIndex(start, entry.read(heap, _end));
    bottom = entry.offset(start, _work);
    lines = entry.offset(bottom, -8);
    markedHeader = entry.offset(entry.scaled(entry.read(heap, _epoch), 256), 1);
    layouts = entry.add(DataAddress(heapLayouts));
    base = entry.add(StackSpace(_places * 8));
    tally = entry.add(StackSpace(_untraced + 8));
    const counts = [_old, _untraced, _scanned];
    final zero = entry.number(0);
    for (final slot in counts) {
      entry.write(tally, slot, zero);
    }
    _lock(entry);
    entry.end = Jump(take.edge());

    // This thread holds the lock here.
    final grab = f.block(), idle = f.block(), leave = f.block();
    final wait = f.block(), begin = f.block(1), empty = f.block();
    final shared = take.read(heap, _workTop);
    final bytes = take.distance(bottom, shared);
    take.end = Branch(bytes, grab.edge(), idle.edge());
    final cut = grab.distance(
      grab.smaller(bytes, grab.number(_takenPlaces * 8)),
      shared,
    );
    // The two places of an array stay together.
    final odd = grab.add(AndI64(grab.read(cut, 0), grab.number(1)));
    final from = grab.add(SubProductI64(cut, odd, grab.number(8)));
    final size = grab.distance(from, shared);
    grab.call(moveBytes, [base, from, size]);
    grab.write(heap, _workTop, from);
    _change(grab, 1);
    _unlock(grab);
    grab.end = Jump(begin.edge([grab.add(AddI64(base, size))]));

    empty.end = Jump(take.edge());
    _lock(empty);
    _change(empty, -1);

    idle.end = Branch(idle.read(control, _tracing), wait.edge(), leave.edge());
    for (final slot in counts) {
      final sum = leave.add(
        AddI64(leave.read(heap, slot), leave.read(tally, slot)),
      );
      leave.write(heap, slot, sum);
    }
    _unlock(leave);
    leave.end = Return(leave.number(0));

    final look = f.block(1), again = f.block(), ready = f.block();
    _unlock(wait);
    wait.end = Jump(look.edge([wait.number(_looks)]));
    final left = look.parameters.single;
    final above = look.add(AcquireWord(look.offset(heap, _workTop)));
    final others = look.add(AcquireWord(look.offset(control, _tracing)));
    look.end = Branch(
      look.add(SelectI64(others, look.distance(bottom, above), look.number(1))),
      ready.edge(),
      again.edge(),
    );
    again.end = Branch(left, look.edge([again.offset(left, -1)]), ready.edge());
    // Who gives work away looks for more later, so none is ever left.
    _lock(ready);
    ready.end = Branch(left, take.edge(), leave.edge());

    _trace(begin, empty);
    return f.finish();
  }

  void _change(WordBlock b, int change) =>
      b.write(control, _tracing, b.offset(b.read(control, _tracing), change));

  /// Gives the older half of the thread's own stack to the others where it has
  /// no room, or where they would find nothing. The parameter of [next] is the
  /// top of what stays.
  void _divide(WordBlock b, ValueId top, WordBlock next) {
    final give = f.block()..cold = true;
    final size = b.distance(base, top);
    final shared = b.distance(bottom, b.read(heap, _workTop));
    final limit = b.add(
      SelectI64(shared, b.number(_ownPlaces * 8), b.number(16)),
    );
    b.end = Branch(
      b.add(SignedLessI64(limit, size)),
      give.edge(),
      next.edge([top]),
    );
    final half = give.scaled(give.shiftedRight(give.distance(base, top), 4), 8);
    final cut = give.add(AddI64(base, half));
    final to = give.advance(
      cut,
      give.add(AndI64(give.read(cut, 0), give.number(1))),
      8,
    );
    _lock(give);
    final above = give.read(heap, _workTop), given = give.distance(base, to);
    give.call(moveBytes, [above, base, given]);
    give.write(heap, _workTop, give.add(AddI64(above, given)));
    _unlock(give);
    final kept = give.distance(to, top);
    give.call(moveBytes, [base, to, kept]);
    give.end = Jump(next.edge([give.add(AddI64(base, kept))]));
  }

  /// An object that leaves the stack waits in a few places while the cache
  /// fetches it, and only then is its header read.
  void _trace(WordBlock begin, WordBlock empty) {
    final places = begin.add(StackSpace(_ahead * 8));
    final drain = f.block(3), more = f.block(), rest = f.block();
    final pop = f.block(), wait = f.block(2), take = f.block();
    final fresh = f.block(), scan = f.block(1);
    final plain = f.block(), remembered = f.block();
    final zero = begin.number(0);
    begin.end = Jump(drain.edge([begin.parameters.single, zero, zero]));
    final [top, taken, put] = drain.parameters;
    ValueId place(WordBlock b, ValueId count) =>
        b.advance(places, b.add(AndI64(count, b.number(_ahead - 1))), 8);
    drain.end = Branch(
      drain.add(EqualI64(drain.distance(taken, put), drain.number(_ahead))),
      take.edge(),
      more.edge(),
    );
    more.end = Branch(more.distance(base, top), pop.edge(), rest.edge());
    rest.end = Branch(rest.distance(taken, put), take.edge(), empty.edge());

    final popped = pop.offset(top, -8), last = pop.read(popped, 0);
    pop.end = Branch(
      pop.add(AndI64(last, pop.number(1))),
      _elements(wait, popped, last, (t) => drain.edge([t, taken, put])).edge(),
      wait.edge([last, popped]),
    );
    final [found, above] = wait.parameters;
    wait.add(Prefetch(found));
    wait.write(place(wait, put), 0, found);
    wait.end = Jump(drain.edge([above, taken, wait.offset(put, 1)]));

    final object = take.read(place(take, taken), 0);
    final after = take.offset(taken, 1);
    Edge back(ValueId top) => drain.edge([top, after, put]);
    final header = take.add(LoadWord(object, .half, _armed));
    take.end = Branch(
      take.add(EqualI64(header, markedHeader)),
      back(top),
      fresh.edge(),
    );
    _divide(fresh, top, scan);

    final height = scan.parameters.single;
    final layout = scan.plan(object, layouts);
    final count = scan.add(LoadWord(layout, .word32, 4));
    final limit = scan.details(layout, count);
    final stride = scan.add(LoadWord(limit, .word32));
    scan.end = Branch(
      scan.add(EqualI64(header, scan.offset(markedHeader, -1))),
      remembered.edge(),
      plain.edge(),
    );

    final fields = f.block(1);
    final arrays = _postpone(object, stride, fields);
    final onwards = features.weak
        ? _observe(object, limit, arrays.edge([height]))
        : arrays.edge([height]);
    final again = _claimRemembered(remembered, object, back(height));
    final (counted, extent) = _extent(again, object, layout, stride);
    _count(counted, _scanned, extent);
    counted.end = Jump(onwards);
    _claim(plain, object, layout, stride, onwards, back(height));
    _references(fields, object, layout, limit, back);
  }

  /// Leaves all that the fields of an object lead to on the stack. The [layout]
  /// has their places up to [limit].
  void _references(
    WordBlock fields,
    ValueId object,
    ValueId layout,
    ValueId limit,
    Edge Function(ValueId) back,
  ) {
    final field = f.block(2), each = f.block();
    fields.end = Jump(
      field.edge([fields.offset(layout, 8), fields.parameters.single]),
    );
    final [p, room] = field.parameters;
    field.end = Branch(
      field.add(SignedLessI64(p, limit)),
      each.edge(),
      back(room),
    );
    final address = each.add(AddI64(object, each.add(LoadWord(p, .word32))));
    final (reference, inside) = _candidate(each, address);
    each.write(room, 0, reference);
    each.end = Jump(
      field.edge([each.offset(p, 4), each.advance(room, inside, 8)]),
    );
  }

  /// Goes on with an object that the program wrote to, unless another thread
  /// has it. The object has its marks and waits only once, but others can lead
  /// to it too.
  WordBlock _claimRemembered(WordBlock remembered, ValueId object, Edge lost) {
    final word = remembered.read(object, 0);
    final bit = remembered.number(1 << (_armed * 8));
    final done = remembered.add(OrI64(word, bit));
    final expected = remembered.add(SubI64(done, bit));
    final claimed = f.block();
    remembered.end = Branch(
      remembered.add(
        EqualI64(
          remembered.call(compareExchange, [object, expected, done]),
          expected,
        ),
      ),
      claimed.edge(),
      lost,
    );
    return claimed;
  }

  /// Marks what an object covers and counts it, unless another thread did.
  void _claim(
    WordBlock plain,
    ValueId object,
    ValueId layout,
    ValueId stride,
    Edge next,
    Edge lost,
  ) {
    final (b, bytes) = _extent(plain, object, layout, stride);
    final (:from, :to, :head, :foot) = _marks(b, object, bytes);
    final between = b.distance(from, to);
    final at = _place(b, from);
    final bits = b.add(SelectI64(between, head, b.add(AndI64(head, foot))));
    final test = f.block(), swap = f.block(), won = f.block();
    b.end = Jump(test.edge());
    // Nothing else has these marks. A free span has none, and the collector
    // took those of the objects that died.
    final seen = test.read(at, 0);
    test.end = Branch(test.add(AndI64(seen, bits)), lost, swap.edge());
    swap.end = Branch(
      _exchanged(swap, at, seen, bits),
      won.edge(),
      test.edge(),
    );

    won.add(StoreWord(object, markedHeader, moves ? .half : .word32, _armed));
    _count(won, _old, bytes);
    final numbers = won.add(AndI64(stride, won.number(-9)));
    _count(
      won,
      _untraced,
      won.add(
        SelectI64(
          numbers,
          won.offset(bytes, -heapFormat.payload),
          won.number(0),
        ),
      ),
    );
    final end = f.block(), wide = f.block(), inner = f.block();
    won.end = Branch(between, end.edge(), next);
    final far = _place(end, to);
    end.end = Branch(
      _exchanged(end, far, end.read(far, 0), foot),
      wide.edge(),
      end.edge(),
    );
    final whole = wide.offset(between, -1);
    wide.end = Branch(whole, inner.edge(), next);
    inner.add(StoreWord(at, inner.offset(whole, _wideMark), .word, -8));
    inner.end = Jump(next);
  }

  /// Whether the word at [at] was still [seen], and has [bits] too now.
  ValueId _exchanged(WordBlock b, ValueId at, ValueId seen, ValueId bits) =>
      b.add(
        EqualI64(
          b.call(compareExchange, [at, seen, b.add(OrI64(seen, bits))]),
          seen,
        ),
      );

  @override
  WordBlock _keep(WordBlock b, ValueId object) {
    final take = f.block(), store = f.block();
    b.end = Jump(take.edge());
    final place = take.offset(heap, _waiting), seen = take.read(place, 0);
    final slot = take.offset(seen, -8);
    take.end = Branch(
      take.add(EqualI64(take.call(compareExchange, [place, seen, slot]), seen)),
      store.edge(),
      take.edge(),
    );
    store.write(slot, 0, object);
    return store;
  }

  (ValueId, ValueId) _candidate(WordBlock b, ValueId address) {
    final reference = b.read(address, 0);
    final index = b.wordIndex(start, reference);
    return (reference, b.add(UnsignedLessI64(index, low)));
  }

  /// Follows the elements of an array one at a time. Another thread can take
  /// the far half of a long one.
  WordBlock _elements(
    WordBlock wait,
    ValueId popped,
    ValueId last,
    Edge Function(ValueId) drain,
  ) {
    final resume = f.block(), halve = f.block();
    final item = f.block(1), read = f.block(), child = f.block();
    final top = resume.offset(popped, -8);
    final (next, end) = _endOfElements(resume, top);
    final from = next.offset(last, -1);
    final size = next.distance(from, end);
    next.end = Branch(
      next.add(SignedLessI64(next.number(_longArray), size)),
      halve.edge(),
      item.edge([from]),
    );
    final half = halve.scaled(halve.shiftedRight(size, 4), 8);
    final middle = halve.add(AddI64(from, half));
    halve.write(popped, 0, halve.offset(middle, 1));
    halve.write(popped, 8, middle);
    halve.write(popped, 16, last);
    halve.end = Jump(drain(halve.offset(popped, 24)));
    final p = item.parameters.single;
    item.end = Branch(item.add(SignedLessI64(p, end)), read.edge(), drain(top));
    final following = read.offset(p, 8);
    final (reference, inside) = _candidate(read, p);
    read.end = Branch(inside, child.edge(), item.edge([following]));
    child.write(popped, 0, child.offset(following, 1));
    child.end = Jump(wait.edge([reference, child.offset(popped, 8)]));
    return resume;
  }
}
