part of 'formal.dart';

/// Decode the words the runtime will read, including gaps between class tags.
/// The checker also sees the exact sizes and offsets consumed by lowering.
Future<void> _checkHeap(String lean, String bin) async {
  final lines = [
    'import dartc.isa.allocation',
    'import dartc.object.folding',
    'import dartc.isa.encoding',
    'import dartc.optimize.privateBytes',
    'import dartc.runtime.parse',
    'import dartc.runtime.layout',
    'import dartc.runtime.lifetime',
    'import dartc.runtime.collection',
    'import dartc.runtime.frames',
    'import dartc.runtime.descriptors',
    'import dartc.runtime.initial',
    'import dartc.runtime.soleArray',
    'import dartc.runtime.runs',
    'import dartc.optimize.grants',
    'import dartc.optimize.chains',
    'import dartc.optimize.walks',
    'import dartc.lowering.inputs',
    'import dartc.lowering.layers',
    'import dartc.lowering.reuse',
    'import dartc.optimize.tails',
    'import dartc.optimize.scalars',
    'open heap_layout',
  ];
  _rewrote(
    _commandArguments(lines),
    'checked command vector and integer parsing',
  );
  _rewrote(await _foldedBodies(lines), 'private text sharing');
  await _arrayStorage(lines);
  _arrayRequests(lines);
  await _grantRoots(lines);
  await _terminalGrants(lines);
  _rewrote(await _borrowedChains(lines), 'caller-owned chain storage');
  _rewrote(await _layers(lines), 'level construction and traversal');
  final checked = _checkLayouts(lines);
  _rewrote(checked, 'HeapLayout.encode');
  final grants = _grants(lines) + _arrayGrants(lines) + _checkedArrays(lines);
  _rewrote(grants, 'instance, byte and reference grants');
  final sites = _allocationSites(lines);
  _rewrote(sites, 'ProgramAssembly.call and frameLookup');
  final services = _checkHeapFrames(lines);
  _rewrote(services, 'wordServiceFrameBound');
  _rewrote(await _chainInputs(lines), 'CallInputs and single grants');
  final batches = await _chains(lines);
  _rewrote(batches, 'constructInLoops and NewChain lowering');
  await _ownerLoop(lines);
  final walks = _checkWalks(lines);
  _rewrote(walks, 'guarded reference walks');
  final refills = _checkRefills(lines);
  _rewrote(refills, 'HeapPlan.services refills');
  final spans = _spanSearches(lines);
  _rewrote(spans, 'free-run search');
  final rewinds = _rewinds(lines);
  _rewrote(rewinds, 'allocation region exits');
  final runs = _checkRuns(lines);
  _rewrote(runs, 'heap sweep and groups');
  final projections = _descriptorChecks(lines);
  _rewrote(projections, 'FrameTable and native root locations');
  final lookups = _frameIndex(lines);
  _rewrote(lookups, 'FrameTable and frameLookup');
  _rewrote(_operandUses(lines), 'RegisterAllocation.needed');
  final traces = _collections(lines);
  _rewrote(traces, 'heapServices and FrameTable');
  final lifetimes = _lifetimes(lines) + await _registrationTrace(lines);
  _rewrote(lifetimes, 'heapServices weak and native lifetimes');
  final file = File('$lean/.lake/Heap.lean')
    ..writeAsStringSync(lines.join('\n'));
  await _run(['$bin/lake', 'env', '$bin/lean', file.path], lean);
  stdout.writeln(
    'Lean checks $checked layouts, $grants grants, $sites calls, $services native frames, $batches chains, '
    '$walks guarded walks, $refills refills, $spans searches, $rewinds region exits, $runs sweep checks, '
    '$projections frame descriptors, $lookups frame lookups, $traces stack and collection traces, $lifetimes lifetime checks.',
  );
}

/// Force a refill by using the whole grant for a dead array. Only the
/// previous 128-byte array is live. Its end fixes the next free address.
int _grants(List<String> lines) {
  var count = 0;
  for (final cold in [true, false]) {
    for (final clear in [true, false]) {
      final m = _HeapTrace(4, false);
      int state(int k) => m.load(_HeapTrace._symbols[heapState]! + k);
      final root = m.allocate(3, 13);
      final start = root + 128;
      if (cold) {
        m.allocate(3, (state(youngLimit) - start - 24) ~/ 8);
        m.objects[root] = 0;
        m.stack(1, [root, root]);
      }
      const prior = [7, 17, 27];
      // Reused storage can hold a marked header of the same color.
      m.store(start, (m._state(64) << 40) | (1 << 32) | 2);
      for (final (i, word) in prior.indexed) {
        m.store(start + 8 * (i + 1), word);
      }
      final entry = clear ? HeapEntry.reserve : HeapEntry.storage;
      final result = m.call(entry.declaration, [1, 32]);
      final words = [for (var k = 0; k < 32; k += 8) m.load(result + k)];
      final claim = '1 $start $result ${state(youngCursor)} $prior $words';
      lines.add('example : grant $clear $claim = true := by decide +kernel');
      lines.add(
        'example : grant ${!clear} $claim = false := by decide +kernel',
      );
      count++;
    }
  }
  return count;
}

// Dirty every word and both neighbours. Derive the expected extent from
// the element type and length, independently of the returned cursor.
int _arrayGrants(List<String> lines) {
  var count = 0;
  for (final (unit, linux) in [(4, false), (4, true), (1, true)]) {
    for (final cold in [false, true]) {
      for (final (tag, stride, known) in [
        (7, 1, false),
        (3, 8, false),
        (3, 8, true),
      ]) {
        for (final length
            in known ? referenceAllocations.keys : [0, 1, 2, 7, 8, 9, 31]) {
          final m = _HeapTrace(unit, linux);
          final root = m.allocate(7, 104);
          final extent = 24 + ((stride * length + 7) ~/ 8) * 8;
          final grouped = known && !cold;
          // On a hit the first element comes from a whole number of
          // objects at the high end of the initial 64 KiB grant.
          final start = grouped
              ? root + 65536 - (4096 ~/ extent) * extent
              : root + 128;
          if (cold) {
            m.allocate(7, m._state(youngLimit) - start - 24);
            m.objects[root] = 1;
            m.stack(1, [root, root]);
          }
          m.store(start - 8, 531);
          for (var i = 0; i < extent; i += 8) {
            // Dirty all eight bytes, including the final word's padding.
            m.store(start + i, 0x4142434445464748 + i);
          }
          m.store(start + extent, 719);
          final result = known
              ? m.call(referenceAllocations[length]!, [tag])
              : m.allocate(tag, length);
          final words = [for (var i = 0; i < extent; i += 8) m.load(start + i)];
          final cursor = grouped
              ? 184 + 16 * ((extent - 16) ~/ 8 * 64 + tag)
              : youngCursor;
          final claim =
              'arrayGrant $tag $stride $length $start $result '
              '${m._state(cursor)}';
          final guards = '${m.load(start - 8)} ${m.load(start + extent)}';
          lines.add(
            'example : $claim $words $guards = true := by decide +kernel',
          );
          if (length == 1) {
            words.last = 1;
            lines.add(
              'example : $claim $words $guards = false := by decide +kernel',
            );
          }
          count++;
        }
      }
    }
  }
  return count;
}

final _attachments = WeakFields.attachment(
  target: 0,
  detach: 1,
  owner: 2,
  callback: 3,
  token: 4,
  charge: 5,
);

int _checkLayouts(List<String> lines) {
  final random = Random(364);
  final m = _HeapTrace(4, false);
  var checked = 0;
  for (var sample = 0; sample < 24; sample++) {
    final classes = <int, HeapLayout>{};
    for (final tag in [0, 1 + random.nextInt(3), 5 + random.nextInt(5)]) {
      final fields = tag == 0 ? sample : random.nextInt(20);
      classes[tag] = HeapLayout(fields, [
        for (var i = 0; i < fields; i++)
          if (random.nextBool()) i,
      ]);
    }
    if (sample.isOdd) {
      classes[11] = HeapLayout(1, [0], stride: sample % 4 == 1 ? 1 : 8);
      classes[13] = HeapLayout(2, [0], weak: WeakFields.reference(1));
      classes[14] = HeapLayout(3, [1], weak: WeakFields.property(0, 2));
      classes[15] = HeapLayout(8, [6, 7], weak: _attachments);
    }
    final data = ByteData.sublistView(HeapLayout.encode(classes));
    final words = [
      for (var i = 0; i < data.lengthInBytes; i += 4)
        data.getUint32(i, Endian.little),
    ];
    for (final MapEntry(key: tag, value: layout) in classes.entries) {
      final n = layout.fields, bytes = layout.bytes;
      final fields = List.generate(n, heapFormat.offsetOf);
      final shape =
          '⟨$tag, $n, ${layout.references}, ${layout.stride}, '
          '${layout.deferred}⟩';
      lines.add(
        'example : accepts $words $shape $bytes $fields = true := by decide +kernel',
      );
      if (sample.isOdd) {
        lines.add(
          'example : extended $words $shape = true := by decide +kernel',
        );
      }
      final length = layout.stride == 0 ? 0 : sample;
      final address = switch (layout.stride) {
        1 => m.call(allocateBytes, [tag, length]),
        8 => m.call(allocateReferences, [tag, length]),
        _ => m.call(allocateObject, [tag, bytes]),
      };
      final aligned =
          m.load(_HeapTrace._symbols[heapState]! + youngCursor) - address;
      final count = layout.stride == 0 ? 0 : m.load(address + heapFormat.count);
      lines.add(
        'example : (aligned $shape $length $aligned && decide ($count = $length)) = true := by decide +kernel',
      );
      if (tag == 0) {
        lines.add(
          'example : aligned $shape $length ${aligned - 1} = false := by decide +kernel',
        );
        lines.add(
          'example : accepts $words $shape ${bytes + 8} $fields = false := by decide +kernel',
        );
      }
      checked++;
    }
  }
  return checked;
}

/// Bind the same call-depth proof as the scheduler to the allocator, trace
/// and native resource paths. Charge a frame record even for leaf transfers.
int _checkHeapFrames(List<String> lines) {
  var count = 0;
  for (final (unit, linux) in [(4, false), (4, true), (1, true)]) {
    for (final mixed in [false, true]) {
      for (final stress in [false, true]) {
        final services =
            HeapPlan(
              [
                HeapLayout(3, [0, 2]),
                HeapLayout(0, [], stride: 1),
                if (mixed) ...[
                  HeapLayout(1, [0], stride: 8),
                  HeapLayout(3, [1], weak: WeakFields.property(0, 2)),
                  HeapLayout(8, [6, 7], weak: _attachments),
                ],
              ],
              everyAllocation: stress,
              roots: mixed
                  ? const HeapRoots(
                      globals: 'globals',
                      first: 8,
                      count: 2,
                      suspended: 'saved',
                    )
                  : const HeapRoots(),
            ).services(
              (
                map: _HeapTrace._map,
                abort: (library: 'libc', name: 'abort'),
                anonymous: linux ? 32 : 4096,
              ),
              anchor: 'anchor',
              instructionBytes: unit,
              entries: mixed
                  ? {
                      rememberStore,
                      ...fixedAllocations.values,
                      allocateBytes,
                      allocateReferences,
                      ..._lifetimeEntries,
                      copyPayload,
                    }
                  : const {rememberStore, allocateBytes},
            );
        final bounds = callFrameBounds(
          services,
          indirectBytes: 0,
          frameBytes: wordServiceFrameBound,
        );
        if (mixed) _ownerFrames(lines, linux, bounds);
        final ids = {
          for (final (i, b) in services.indexed) b.declaration: i + 1,
        };
        String point(Declaration id) => '⟨${bounds[id]}, ${ids[id]}⟩';
        final symbols = {for (final id in ids.keys) _frameSymbol(id): id};
        final arcs = <String>[];
        for (final body in services) {
          final (frame, calls) = _emittedFrame(body, unit, mixed);
          final caller = point(body.declaration);
          final local = wordServiceFrameBound(body);
          arcs.add('.call ⟨$local,0⟩ ⟨0,0⟩ $frame');
          // Take the targets from the final call and tail-call relocations,
          // independently of the depth calculation over LIR.
          final depths = <int>[];
          for (final r in calls) {
            if (!r.kind.isCall) continue;
            final target = symbols[r.symbol];
            final to = target == null ? '⟨0,0⟩' : point(target);
            arcs.add('.call $caller $to $frame');
            depths.add(target == null ? 0 : bounds[target]!);
          }
          final peak = bounds[body.declaration]! - local;
          final check = 'scalars.callPeak $depths';
          lines.add('example : $check $peak = true := by decide +kernel');
          if (peak > 0) {
            for (final wrong in [peak - 1, peak + 1]) {
              lines.add('example : $check $wrong = false := by decide +kernel');
            }
          }
          count++;
        }
        lines.add(
          'example : ([${arcs.join(', ')}] : List scalars.Arc).all '
          'scalars.valid = true := by decide +kernel',
        );
      }
    }
  }
  return count;
}

String _frameSymbol(Declaration id) => '${id.library}.${id.name}';

(int, List<Relocation>) _emittedFrame(LirFunction body, int unit, bool mixed) {
  final isolated = <String, int>{if (mixed) heapState: 128};
  final sym = _frameSymbol(body.declaration);
  if (unit == 4) {
    final emitter = FunctionEmitter(
      body,
      sym,
      _frameSymbol,
      isolated: isolated,
    );
    final fragment = emitter.emit();
    if (fragment == null) throw StateError('Branch out of range in $sym');
    return (emitter.recordOffset + 16, fragment.relocations);
  }
  final fragment = compileFunction(body, sym, _frameSymbol, isolated: isolated);
  final code = fragment.code;
  final bytes = code.first == 0x55
      ? _xFrame(ByteData.sublistView(code), 0).size + 16
      : 16;
  return (bytes, fragment.relocations);
}

/// Read both service depths from the emitted call graphs. Include a path
/// where the barrier is smaller than dispatch and one with a full trace.
void _ownerFrames(List<String> lines, bool linux, Map<Declaration, int> heap) {
  final trace = _ThreadTrace(linux: linux, persistent: true).._build(2);
  final indirect =
      integerFrameBound(trace._code[_ThreadTrace._whole]!) + sumRangeValues * 8;
  final dispatch = callFrameBounds(
    trace._services,
    indirectBytes: indirect,
  )[runRanges]!;
  final bodies = [_squareBody(0), _counted(StringBuffer(), _a, 2, 0, 0, false)];
  final work = scalarWork(bodies, scalars: {_square, _a}, frameBytes: _frame);
  final workers = [work[_a]!.stackBytes, work[_square]!.stackBytes];
  for (final service in [allocateObject, rememberStore]) {
    final depth = heap[service]!;
    final peak = ownerCallBound(depth, dispatch, workers);
    final check = 'scalars.ownerPeak $depth $dispatch $workers';
    lines.add('example : $check $peak = true := by decide +kernel');
    lines.add('example : $check ${peak - 1} = false := by decide +kernel');
  }
}

int _checkedArrays(List<String> lines) {
  const id = (library: 'check', name: 'indexed');
  const v = ValueId.new;
  final f = MirFunction(id, [
    BasicBlock(
      BlockId(0),
      [v(0), v(1), v(2)],
      [
        (v(3), NewByteList(7, v(0))),
        (v(4), WriteByte(v(3), v(1), v(2))),
        (v(5), ReadByte(v(3), v(1))),
      ],
      Return(v(5)),
    ),
  ]);
  final body = f.lower(everyAllocation: true);
  verifyLir(body, {allocateBytes: 2});
  var count = 0;
  final rng = Random(364);
  for (final (unit, linux) in [(4, false), (4, true), (1, true)]) {
    final m = _HeapTrace(unit, linux);
    m.code[id] = body;
    for (final (key, stride, tag) in [
      (allocateBytes, 1, 7),
      (allocateReferences, 8, 3),
    ]) {
      _capacity(lines, m, key, stride, tag);
      count++;
    }
    for (final value in [
      0,
      -1,
      128,
      256,
      511,
      0x7fffffffffffffff,
      -0x8000000000000000,
    ]) {
      final size = 1 + rng.nextInt(48), index = rng.nextInt(size);
      final base = m._state(youngCursor),
          end = base + 24 + ((size + 7) ~/ 8) * 8;
      for (var p = base; p < end; p += 8) {
        m.store(p, -1);
      }
      m.store(base - 8, 211);
      m.store(end, 137);
      final reads = <(int, int)>[];
      m.observeBytes = (owner, address, width) {
        if (owner == id) reads.add((address - base, width));
      };
      final result = m.call(id, [size, index, value]);
      final bytes = [for (var i = 0; i < size; i++) m.load(base + 24 + i, 1)];
      final x = BigInt.from(value).toUnsigned(64);
      final claim = 'access $size $index $x $result $reads';
      final observed =
          '${m.load(base)} ${m.load(base + 16)} ${m.load(base - 8)} ${m.load(end)}';
      lines.add(
        'example : $claim $bytes $observed = true := by decide +kernel',
      );
      if (value == -1) {
        bytes[index] ^= 1;
        lines.add(
          'example : $claim $bytes $observed = false := by decide +kernel',
        );
      }
      count++;
    }
  }
  return count;
}

void _capacity(
  List<String> lines,
  _HeapTrace m,
  Declaration id,
  int stride,
  int tag,
) {
  final f = m.code[id]!, b = f.blocks.first;
  final [(limit, constant), (test, condition)] = b.definitions;
  final bits = (constant as ConstI64).bits;
  final cmp = condition as SignedLessI64;
  final branch = b.end as Branch;
  final failure = f.blocks.singleWhere((b) => b.id == branch.yes.block);
  if (cmp.left != limit ||
      cmp.right != b.parameters.last ||
      branch.condition != test ||
      (failure.definitions.first.$2 as CallDirect).target !=
          _HeapTrace._abort) {
    throw StateError('Array length guard changed.');
  }
  const max = 0x7fffffffffffffff;
  final failed = <int>[];
  for (final n in [((1 << 33) - 24) ~/ stride + 1, max]) {
    try {
      m.call(id, [tag, n]);
    } on Declaration catch (e) {
      if (e != _HeapTrace._abort) rethrow;
      failed.add(n);
    }
  }
  final check = 'capacity $stride $bits';
  lines.add('example : $check $failed = true := by decide +kernel');
  lines.add(
    'example : capacity $stride ${bits + 1} $failed = false := by decide +kernel',
  );
}
