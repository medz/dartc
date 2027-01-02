part of '../dartc_driver.dart';

/// The room that a program has for functions that change, in its code and among
/// its constants with addresses.
final _roomSymbol = _serviceSymbol(featureSpace);
const _objectRoomSymbol = 'dartc.room.objects';
const _room = 1 << 22, _objectRoom = 1 << 16;

FeatureSpace get _roomSpace =>
    FeatureSpace(_roomSymbol, stride: _room, count: 1);
Fragment get _roomCode => Fragment.assembled(
  _roomSymbol,
  TextSection(Uint8List(_room), const {}, const []),
);

/// What a program that can change has among its constants: what tells the code
/// that looks an address up where the room is.
Map<String, Uint8List> get _roomTable => {
  _serviceSymbol(featureTable): Uint32List.fromList([_room.bitLength - 1, 1])
      .buffer
      .asUint8List(),
};

/// Each word names something, so that the image has a place to note whether it
/// does.
DataFragment get _objectRoomData => DataFragment(
  Uint8List(_objectRoom),
  {for (var at = 0; at < _objectRoom; at += 8) at: _objectRoomSymbol},
  writable: false,
  alignment: 16,
);

final class _NeedsLink(final String why) implements Exception;

/// A whole program that is linked, from which each later one is made anew. What
/// is not the same in that gets a place in the room that this has, and all that
/// names it here is led there. Nothing else moves.
final class _LinkedBase(
  final Uint8List _file,
  final LinkedPlaces _places,
  final _Sites _sites,
  final Map<int, HeapLayout> _layouts,
  final Map<String, ConstantData> _constants,
  final _Arguments arguments,
  final _Surroundings surroundings,
  final List<({int bits, String? reference})> _words,
  final Map<Declaration, int> _started,
  final Map<Declaration?, int>? _circles,

  /// What its code finds of libraries of C.
  final AssetDemands _demands,

  /// How many symbols and texts had names.
  final int _symbolCount,
  final int _textCount,
  final _WordPlaces _wordPlaces,
) {
  /// The code here of each function that has been another since, or null for one
  /// that is not here.
  final _before = <Declaration, _KeptCode?>{};

  /// Has [kept] be as it was here.
  void leave(Map<Declaration, _KeptCode> kept) {
    _before.forEach((id, own) {
      own == null ? kept.remove(id) : kept[id] = own;
    });
    _before.clear();
    surroundings.words.goBack(_wordPlaces);
  }

  /// Notes that [id], which had the code [own] so far, has another now.
  void before(Declaration id, _KeptCode? own) =>
      _before.putIfAbsent(id, () => own);

  /// The program that has the code [kept].
  Uint8List patched(
    Map<Declaration, _KeptCode> kept,
    _Codegen code,
    Iterable<String> reserved,
    String Function(Declaration) symbolOf,
    Map<int, InstanceEdges> edges,
    _Bindings bindings,
    _Arguments arguments,
    _Surroundings surroundings,
  ) {
    if (arguments != this.arguments) throw _NeedsLink('arguments');
    if (!identical(surroundings.words, this.surroundings.words) ||
        surroundings != this.surroundings) {
      throw _NeedsLink('surroundings');
    }
    final pool = code._pool;
    final data = [
      for (final symbol in reserved)
        if (_sites.addresses.containsKey(symbol) &&
            pool.constants.containsKey(symbol) &&
            _textOf(pool.constants[symbol]!) != _textOf(_constants[symbol]!))
          symbol,
    ];
    final own = _changed(kept);
    for (final id in own) {
      if (kept[id]!.table case final table?) {
        code._placeTable(id, table, symbolOf);
      }
    }
    final tables = <String, Map<int, String>>{
      for (final id in own)
        if (kept[id]!.table != null)
          code.symbols[id]!: pool.tables[code.symbols[id]!]!,
    };
    final fragments = [for (final id in own) ...kept[id]!.code];
    final module = _module(
      code,
      own,
      data,
      fragments,
      tables,
      _layoutsWith(_before.keys, kept, edges),
    );
    final result = Uint8List.fromList(_file);
    _initialize(ByteData.sublistView(result), bindings);
    try {
      _place(result, module);
    } on ImageError catch (error) {
      throw _NeedsLink(error.message);
    }
    _places.sign(result, _file);
    return result;
  }

  /// Gives the variables what they start with.
  void _initialize(ByteData words, _Bindings bindings) {
    final addresses = _sites.addresses;
    final start = surroundings.isolates
        ? addresses[isolateTemplate]! + templateStart
        : addresses[bindingData];
    for (final (i, word) in bindings._words.indexed) {
      if (word == _words[i]) continue;
      if (start == null ||
          word.reference != null ||
          _words[i].reference != null ||
          !_places.setNumber(words, start + 8 * i, word.bits)) {
        throw _NeedsLink('variables');
      }
    }
  }

  /// The functions of a program with the code [kept] that are not as here, in
  /// the order of their names.
  List<Declaration> _changed(Map<Declaration, _KeptCode> kept) {
    final others = {
      for (final MapEntry(key: id, value: own) in _before.entries)
        if (own == null || !own.hasSameCode(kept[id]!)) id,
    };
    // What only those before this needed stays out.
    final reached = _references(
      (id) => others.contains(id) ? kept[id]!.callees : null,
      [
        for (final id in others)
          if (_before[id] != null) id,
      ],
    );
    return others.where(reached.contains).toList()
      ..sort((a, b) => '$a'.compareTo('$b'));
  }

  static String _textOf(ConstantData c) => '${c.tag} ${c.text} ${c.fields}';

  /// The layouts of all objects if the functions [changed] need others.
  Map<int, HeapLayout>? _layoutsWith(
    Iterable<Declaration> changed,
    Map<Declaration, _KeptCode> kept,
    Map<int, InstanceEdges> edges,
  ) {
    final others = <int, HeapLayout>{};
    void have(int tag, HeapLayout layout) {
      if (_isSameLayout(layout, _layouts[tag])) return;
      others[tag] = layout;
    }

    _layouts.forEach((tag, layout) {
      if (layout.stride != 0) return;
      if (edges[tag] case final own?) {
        have(tag, HeapLayout(layout.fields, own.strong, weak: own.weak));
      }
    });
    late final activations = {
      for (final own in kept.values) ?own.startedAs: ?own.activation,
    };
    for (final id in changed) {
      for (final shape in kept[id]!.shapes) {
        final own = shape.stride == null
            ? edges[shape.tag] ?? activations[shape.tag]
            : null;
        have(shape.tag, _layoutOf(shape, {shape.tag: ?own}));
      }
    }
    // The collector has only what it needs for the objects here.
    if (others.values.any((l) => l.weak != null) ||
        others.isNotEmpty && !_layouts.values.any((l) => l.stride != 0)) {
      throw _NeedsLink('objects');
    }
    return others.isEmpty ? null : {..._layouts, ...others};
  }

  static bool _areSame(List<int> a, List<int> b) =>
      a.length == b.length && sameValues(a, b);

  static bool _isSameLayout(HeapLayout a, HeapLayout? b) =>
      b != null &&
      a.fields == b.fields &&
      a.stride == b.stride &&
      _areSame(a.references, b.references) &&
      _areSame(a.deferred, b.deferred);

  NativeObject _module(
    _Codegen code,
    List<Declaration> own,
    List<String> data,
    List<Fragment> fragments,
    Map<String, Map<int, String>> tables,
    Map<int, HeapLayout>? layouts,
  ) {
    final frames = FrameTable(
      isaOf(code.target).instructionBytes,
      uses: FrameUses.all(),
    );
    final unwinding = _unwindTable(
      code.target,
      _roomSymbol,
      const [],
      isLarge: true,
    );
    final text = TextSection.assemble(
      [
        Fragment.assembled(
          _roomSymbol,
          TextSection(Uint8List(_headerBytes), const {}, const []),
        ),
        ...fragments,
      ],
      frames: (anchor: _roomSymbol, add: frames.add),
      unwinding: unwinding.output,
      quickly: true,
    );
    final pool = code._pool,
        ours = {...text.symbols.keys, ...tables.keys, ...data};
    bool has(String symbol) =>
        ours.contains(symbol) || !_sites.addresses.containsKey(symbol);
    final named = {
      ...data,
      for (final f in fragments)
        for (final r in f.relocations)
          if (has(r.symbol) && !text.symbols.containsKey(r.symbol)) r.symbol,
    };
    final (plain, pointers) = _constantData(
      code.target,
      named,
      (literals: pool.literals, constants: pool.constants, tables: tables),
      {
        _frames: frames.finish(),
        if (!unwinding.isEmpty)
          _handlers: unwinding.finish(text.symbols, text.bytes.length),
        _names: ?code._labelsOf(own)?.of(text, _roomSymbol),
        if (layouts != null) heapLayouts: HeapLayout.encode(layouts),
      },
      has: has,
    );
    return NativeObject(
      text,
      alignment: 8,
      constants: plain,
      tables: tables,
      objects: pointers,
    );
  }

  static const _frames = 'dartc.room.frames';
  static const _handlers = 'dartc.room.handlers';
  static const _names = 'dartc.room.names';

  void _place(Uint8List result, NativeObject module) {
    final addresses = _sites.addresses;
    final start = addresses[_roomSymbol]!;
    final constantsAt = aligned(
      // A throw reads the word behind a call.
      start + module.text.bytes.length + 8,
      max(16, module.constants.alignment),
    );
    final objectsAt = aligned(
      addresses[_objectRoomSymbol]! + 8,
      max(16, module.readOnly.alignment),
    );
    final end = constantsAt + module.constants.bytes.length;
    if (end > start + _room ||
        objectsAt + module.readOnly.bytes.length >
            addresses[_objectRoomSymbol]! + _objectRoom) {
      throw _NeedsLink('no room');
    }
    final own = {
      for (final (offsets, base) in [
        (module.text.symbols, start),
        (module.constants.offsets, constantsAt),
        (module.readOnly.offsets, objectsAt),
      ])
        for (final MapEntry(:key, :value) in offsets.entries) key: base + value,
    };
    final symbols = _Overlaid(addresses, own);
    for (final part in [
      module.text.relocations.map((r) => r.symbol),
      module.readOnly.pointers.values,
      module.constants.differences.map((d) => d.target),
    ]) {
      for (final symbol in part) {
        if (symbols[symbol] == null) throw _NeedsLink('no $symbol');
      }
    }
    final words = ByteData.sublistView(result);
    int text(int address) =>
        address - _places.text.address + _places.text.offset;
    result
      ..setAll(text(start), module.linkedText(symbols, start))
      ..setAll(text(constantsAt), module.linkedConstants(symbols));
    for (final (i, name) in [_frames, _handlers, _names].indexed) {
      if (own[name] case final at?) {
        words.setUint32(text(start) + 4 * i, at - start, .little);
      }
    }
    final objects = _places.objects.offset - _places.objects.address;
    result.setAll(objects + objectsAt, module.readOnly.bytes);
    module.readOnly.pointers.forEach((offset, target) {
      _places.setAddress(words, objectsAt + offset, symbols[target]!);
    });
    _places.markAddresses(words, addresses[_objectRoomSymbol]!, _objectRoom, {
      for (final offset in module.readOnly.pointers.keys) objectsAt + offset,
    });
    own.remove(_roomSymbol);
    _redirect(words, own, symbols);
  }

  /// Leads what names one of [own] in the base to the new place.
  void _redirect(
    ByteData words,
    Map<String, int> own,
    Map<String, int> symbols,
  ) {
    final numbers = {
      for (final symbol in own.keys) ?_sites.addresses.numberOf(symbol): symbol,
    };
    final text = _places.text, constants = _places.constants;
    _sites
      ..inText.forEach(numbers, (offset, symbol, i) {
        bindText(
          words,
          text.offset + offset,
          text.address + offset,
          Relocation(offset, _sites.kindOf(i), symbol, _sites.addends[i]),
          symbols,
          page: _sites.pages[offset] ?? 0,
        );
      })
      ..inConstants.forEach(numbers, (offset, symbol, i) {
        words.setInt32(
          constants.offset + offset,
          symbols[symbol]! - _sites.bases[i],
          .little,
        );
      })
      ..inObjects.forEach(numbers, (address, symbol, _) {
        _places.setAddress(words, address, symbols[symbol]!);
      });
  }
}

/// [_base] where some have other places.
final class _Overlaid(final Map<String, int> _base, final Map<String, int> _own)
    extends UnmodifiableMapBase<String, int> {
  @override
  int? operator [](Object? key) => _own[key] ?? _base[key];

  @override
  Iterable<String> get keys => _base.keys.followedBy(_own.keys);
}
