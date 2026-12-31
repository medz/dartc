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

  /// A block outside of the loop over objects. The calls there save what that
  /// loop keeps in registers, so it need not keep it in memory.
  WordBlock _rare() => f.block()..cold = true;

  LirFunction build() {
    final entry = f.block(1), lock = _rare(), take = _rare();
    control = entry.read(entry.parameters.single, _self);
    heap = entry.read(control, _traced);
    start = entry.read(heap, _start);
    low = entry.wordIndex(start, entry.read(heap, _end));
    bottom = entry.offset(start, space.workStart);
    lines = entry.offset(bottom, -8);
    markedHeader = entry.offset(entry.scaled(entry.read(heap, _epoch), 256), 1);
    layouts = entry.data(heapLayouts);
    base = entry.add(StackSpace(_places * 8));
    tally = entry.add(StackSpace(_untraced + 8));
    const counts = [_old, _untraced, _scanned];
    final zero = entry.number(0);
    for (final slot in counts) {
      entry.write(tally, slot, zero);
    }
    entry.jump(lock);
    _lock(lock);
    lock.jump(take);

    // This thread holds the lock here.
    final grab = _rare(), idle = _rare(), leave = _rare();
    final wait = _rare(), begin = f.block(1), empty = _rare();
    final shared = take.read(heap, _workTop);
    final bytes = take.distance(bottom, shared);
    take.branch(bytes, grab, idle);
    final cut = grab.distance(
      grab.smaller(bytes, grab.number(_takenPlaces * 8)),
      shared,
    );
    // The two places of an array stay together.
    final odd = grab.both(grab.read(cut, 0), grab.number(1));
    final from = grab.minusProduct(cut, odd, grab.number(8));
    final size = grab.distance(from, shared);
    grab.call(moveBytes, [base, from, size]);
    grab.write(heap, _workTop, from);
    _change(grab, 1);
    _unlock(grab);
    grab.jump(begin, [grab.sum(base, size)]);

    empty.jump(take);
    _lock(empty);
    _change(empty, -1);

    idle.branch(idle.read(control, _tracing), wait, leave);
    for (final slot in counts) {
      final sum = leave.sum(leave.read(heap, slot), leave.read(tally, slot));
      leave.write(heap, slot, sum);
    }
    _unlock(leave);
    leave.end = Return(leave.number(0));

    final look = f.block(1)..cold = true;
    final again = _rare(), ready = _rare();
    _unlock(wait);
    wait.jump(look, [wait.number(_looks)]);
    final left = look.parameters.single;
    final above = look.add(AcquireWord(look.offset(heap, _workTop)));
    final others = look.add(AcquireWord(look.offset(control, _tracing)));
    look.branch(
      look.choose(others, look.distance(bottom, above), look.number(1)),
      ready,
      again,
    );
    again.fork(left, look.edge([again.offset(left, -1)]), ready.edge());
    // Who gives work away looks for more later, so none is ever left.
    _lock(ready);
    ready.branch(left, take, leave);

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
    final limit = b.choose(shared, b.number(_ownPlaces * 8), b.number(16));
    b.fork(b.less(limit, size), give.edge(), next.edge([top]));
    final half = give.scaled(give.shiftedRight(give.distance(base, top), 4), 8);
    final cut = give.sum(base, half);
    final to = give.advance(
      cut,
      give.both(give.read(cut, 0), give.number(1)),
      8,
    );
    _lock(give);
    final above = give.read(heap, _workTop), given = give.distance(base, to);
    give.call(moveBytes, [above, base, given]);
    give.write(heap, _workTop, give.sum(above, given));
    _unlock(give);
    final kept = give.distance(to, top);
    give.call(moveBytes, [base, to, kept]);
    give.jump(next, [give.sum(base, kept)]);
  }

  /// An object that leaves the stack waits in a few places while the cache
  /// fetches it and its marks, and only then is its header read.
  void _trace(WordBlock begin, WordBlock empty) {
    final places = begin.add(StackSpace(_ahead * 8));
    final drain = f.block(3), more = f.block(), rest = f.block();
    final pop = f.block(), wait = f.block(2), take = f.block();
    final fresh = f.block(), scan = f.block(1);
    final plain = f.block(), remembered = f.block();
    final zero = begin.number(0);
    begin.jump(drain, [begin.parameters.single, zero, zero]);
    final [top, taken, put] = drain.parameters;
    ValueId place(WordBlock b, ValueId count) =>
        b.advance(places, b.both(count, b.number(_ahead - 1)), 8);
    drain.branch(
      drain.equal(drain.distance(taken, put), drain.number(_ahead)),
      take,
      more,
    );
    more.branch(more.distance(base, top), pop, rest);
    rest.branch(rest.distance(taken, put), take, empty);

    final popped = pop.offset(top, -8), last = pop.read(popped, 0);
    pop.fork(
      pop.both(last, pop.number(1)),
      _elements(wait, popped, last, (t) => drain.edge([t, taken, put])).edge(),
      wait.edge([last, popped]),
    );
    final [found, above] = wait.parameters;
    wait.add(Prefetch(found));
    // Many an object goes on in the next line.
    wait.add(Prefetch(wait.offset(found, 64)));
    final word = wait.shiftedRight(wait.distance(start, found), 9);
    wait.add(Prefetch(_place(wait, word)));
    wait.write(place(wait, put), 0, found);
    wait.jump(drain, [above, taken, wait.offset(put, 1)]);

    final object = take.read(place(take, taken), 0);
    final after = take.offset(taken, 1);
    Edge back(ValueId top) => drain.edge([top, after, put]);
    final header = take.load(object, .half, _armed);
    take.fork(take.equal(header, markedHeader), back(top), fresh.edge());
    _divide(fresh, top, scan);

    final height = scan.parameters.single;
    final layout = scan.plan(object, layouts);
    final count = scan.load(layout, .word32, 4);
    final limit = scan.details(layout, count);
    final stride = scan.load(limit, .word32);
    scan.branch(
      scan.equal(header, scan.offset(markedHeader, -1)),
      remembered,
      plain,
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
    fields.jump(field, [fields.offset(layout, 8), fields.parameters.single]);
    final [p, room] = field.parameters;
    field.fork(field.less(p, limit), each.edge(), back(room));
    final address = each.sum(object, each.load(p, .word32));
    final (reference, inside) = _candidate(each, address);
    each.write(room, 0, reference);
    each.jump(field, [each.offset(p, 4), each.advance(room, inside, 8)]);
  }

  /// Goes on with an object that the program wrote to, unless another thread
  /// has it. The object has its marks and waits only once, but others can lead
  /// to it too.
  WordBlock _claimRemembered(WordBlock remembered, ValueId object, Edge lost) {
    final word = remembered.read(object, 0);
    final bit = remembered.number(1 << (_armed * 8));
    final done = remembered.either(word, bit);
    final expected = remembered.minus(done, bit);
    final claimed = f.block();
    remembered.fork(
      remembered.equal(
        remembered.call(compareExchange, [object, expected, done]),
        expected,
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
    final bits = b.choose(between, head, b.both(head, foot));
    final test = f.block(), swap = f.block(), won = f.block();
    b.jump(test);
    // Nothing else has these marks. A free span has none, and the collector
    // took those of the objects that died.
    final seen = test.read(at, 0);
    test.fork(test.both(seen, bits), lost, swap.edge());
    swap.branch(_exchanged(swap, at, seen, bits), won, test);

    won.store(object, markedHeader, moves ? .half : .word32, _armed);
    _count(won, _old, bytes);
    final numbers = won.both(stride, won.number(-9));
    _count(
      won,
      _untraced,
      won.choose(
        numbers,
        won.offset(bytes, -heapFormat.payload),
        won.number(0),
      ),
    );
    final end = f.block(), wide = f.block(), inner = f.block();
    won.fork(between, end.edge(), next);
    final far = _place(end, to);
    end.branch(_exchanged(end, far, end.read(far, 0), foot), wide, end);
    final whole = wide.offset(between, -1);
    wide.fork(whole, inner.edge(), next);
    inner.write(at, -8, inner.offset(whole, _wideMark));
    inner.end = Jump(next);
  }

  /// Whether the word at [at] was still [seen], and has [bits] too now.
  ValueId _exchanged(WordBlock b, ValueId at, ValueId seen, ValueId bits) =>
      b.equal(b.call(compareExchange, [at, seen, b.either(seen, bits)]), seen);

  @override
  WordBlock _keep(WordBlock b, ValueId object) {
    final take = f.block(), store = f.block();
    b.jump(take);
    final place = take.offset(heap, _waiting), seen = take.read(place, 0);
    final slot = take.offset(seen, -8);
    take.branch(
      take.equal(take.call(compareExchange, [place, seen, slot]), seen),
      store,
      take,
    );
    store.write(slot, 0, object);
    return store;
  }

  (ValueId, ValueId) _candidate(WordBlock b, ValueId address) {
    final reference = b.read(address, 0);
    final index = b.wordIndex(start, reference);
    return (reference, b.below(index, low));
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
    next.fork(
      next.less(next.number(_longArray), size),
      halve.edge(),
      item.edge([from]),
    );
    final half = halve.scaled(halve.shiftedRight(size, 4), 8);
    final middle = halve.sum(from, half);
    halve.write(popped, 0, halve.offset(middle, 1));
    halve.write(popped, 8, middle);
    halve.write(popped, 16, last);
    halve.end = Jump(drain(halve.offset(popped, 24)));
    final p = item.parameters.single;
    item.fork(item.less(p, end), read.edge(), drain(top));
    final following = read.offset(p, 8);
    final (reference, inside) = _candidate(read, p);
    read.fork(inside, child.edge(), item.edge([following]));
    child.write(popped, 0, child.offset(following, 1));
    child.jump(wait, [reference, child.offset(popped, 8)]);
    return resume;
  }
}
