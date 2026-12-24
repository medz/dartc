part of '../dartc_driver.dart';

/// The code of a program that loads some of it while it runs.
///
/// A function in the library of a feature is only called behind a check that
/// the feature is loaded, or through an object that its code made. So all that
/// the start of the program reaches without such functions is there from the
/// start. Anything else is in a module with what the same features use, which
/// each of them loads.
final class _Split(
  final Target _target,
  final Features _features,
  Map<Declaration, String> symbols,
  final _Pool _pool,
  final _FunctionLabels? _labels,
) {
  /// The features with the library of each function, by its symbol.
  final _owners = {
    for (final MapEntry(key: id, value: symbol) in symbols.entries)
      symbol: ?_features[id],
  };

  /// The features that use each module, by number.
  final _users = <List<int>>[];

  /// The module of each function and constant that is not there from the start.
  final _places = <String, int>{};
  final _functions = <List<Fragment>>[];
  final overlays = <Overlay>[];
  late final FeatureSpace space;

  Iterable<Fragment> get functions => _functions.expand((module) => module);

  late final Set<String> _addressed;

  /// Which of the [private] functions only calls use, also in other parts.
  Set<String> onlyCalled(Set<String> private) => private.difference(_addressed);

  /// Takes the functions of the modules out of [fragments]. The start of the
  /// program has at least the [roots] and what is not of the [program] itself.
  void divide(
    List<Fragment> fragments,
    Set<String> program,
    Iterable<String> roots,
  ) {
    final nodes = {for (final f in fragments) f.symbol: f};
    final literals = _pool.literals.values.toSet();
    _addressed = {
      for (final f in fragments)
        for (final r in f.relocations)
          if (!r.kind.isCall || r.addend != 0) r.symbol,
    };
    Iterable<String> uses(String symbol) =>
        [
          ...?nodes[symbol]?.relocations.map((r) => r.symbol),
          for (final field
              in _pool.constants[symbol]?.fields ?? const <Never>[])
            ?field.reference,
          ...?_pool.tables[symbol]?.values,
        ].where(
          (s) =>
              !_owners.containsKey(s) &&
              (nodes.containsKey(s) ||
                  _pool.constants.containsKey(s) ||
                  _pool.tables.containsKey(s) ||
                  literals.contains(s)),
        );

    final start = <String>{},
        next = [
          ...roots,
          ...nodes.keys.where((symbol) => !program.contains(symbol)),
        ];
    while (next.isNotEmpty) {
      final symbol = next.removeLast();
      if (start.add(symbol)) next.addAll(uses(symbol));
    }
    final users = {
      for (final symbol in nodes.keys)
        if (!start.contains(symbol)) symbol: ?_owners[symbol],
    };
    next.addAll(users.keys);
    while (next.isNotEmpty) {
      final symbol = next.removeLast(), all = users[symbol]!;
      for (final used in uses(symbol)) {
        if (start.contains(used)) continue;
        final known = users[used] ?? const {};
        if (known.containsAll(all)) continue;
        users[used] = {...known, ...all};
        next.add(used);
      }
    }
    _place(users);
    for (final f in fragments) {
      if (_places[f.symbol] case final module?) _functions[module].add(f);
    }
    fragments.removeWhere((f) => _places.containsKey(f.symbol));
  }

  void _place(Map<String, Set<int>> users) {
    final modules = <String, int>{};
    users.forEach((symbol, features) {
      final all = features.toList()..sort();
      _places[symbol] = modules.putIfAbsent(all.join(' '), () {
        _users.add(all);
        _functions.add([]);
        return _users.length - 1;
      });
    });
  }

  /// Lays out the modules, whose frames are described as [uses] tells if a
  /// collector reads them, and where they catch what is thrown, in
  /// the [layout], if the program has handlers.
  void assemble(Set<String> private, FrameUses? uses, UnwindLayout? layout) {
    final modules = [
      for (var i = 0; i < _users.length; i++) _module(i, private, uses, layout),
    ];
    final page = _pageBytes;
    var stride = page;
    for (final module in modules) {
      final bytes = Overlay('', 0, module, pageBytes: page).bytes;
      while (stride < bytes) {
        stride *= 2;
      }
    }
    space = FeatureSpace(
      _serviceSymbol(featureSpace),
      stride: stride,
      count: modules.length,
    );
    for (final (i, module) in modules.indexed) {
      overlays.add(Overlay(space.symbol, i * stride, module, pageBytes: page));
    }
  }

  /// The largest page that a processor of the target can have.
  int get _pageBytes => _target.kernel == .darwin
      ? dataPageBytes(_target)
      : _target.kernel == .linux && _target.architecture == .arm64
      ? 1 << 16
      : 1 << 12;

  static String _start(int module) => 'dartc.module.$module';
  static String _table(int module, FeatureTable table) =>
      '${_start(module)}.${table.name}';

  NativeObject _module(
    int module,
    Set<String> private,
    FrameUses? uses,
    UnwindLayout? layout,
  ) {
    final start = _start(module);
    final unwinding = layout == null ? null : UnwindTable(start, layout);
    final frames = uses == null
        ? null
        : FrameTable(isaOf(_target).instructionBytes, uses: uses);
    final text = TextSection.assemble(
      [
        Fragment.assembled(
          start,
          TextSection(Uint8List(_headerBytes), const {}, const []),
        ),
        ..._functions[module],
      ],
      frames: frames == null ? null : (anchor: start, add: frames.add),
      unwinding: unwinding?.output,
      privateFunctions: private,
    );
    final (plain, pointers) = _constantData(
      _target,
      {
        for (final MapEntry(key: symbol, value: place) in _places.entries)
          if (place == module) symbol,
      },
      _pool.constants,
      _pool.literals,
      {
        _table(module, .frames): ?frames?.finish(),
        if (unwinding != null && !unwinding.isEmpty)
          _table(module, .handlers): unwinding.finish(
            text.symbols,
            text.bytes.length,
          ),
        _table(module, .names): ?_labels?.of(text, start),
      },
      has: (symbol) => _places[symbol] == module,
    );
    return NativeObject(
      text,
      alignment: 8,
      constants: plain,
      tables: tablesIn(module),
      objects: pointers,
    );
  }

  /// The function tables in [module], or those there from the start.
  Map<String, Map<int, String>> tablesIn(int? module) => {
    for (final MapEntry(key: symbol, value: table) in _pool.tables.entries)
      if (_places[symbol] == module) symbol: table,
  };

  bool isThereFromTheStart(String symbol) => !_places.containsKey(symbol);

  /// The storage and constants with which the program finds its modules.
  Map<String, int> get storage => {
    space.symbol: space.bytes,
    _serviceSymbol(featureLock): 8,
  };

  Map<String, Uint8List> get tables {
    final names = _names,
        lists = [
          for (var f = 0; f < _features.names.length; f++)
            [
              for (final (i, users) in _users.indexed)
                if (users.contains(f)) i,
            ],
        ];
    final words = [space.stride.bitLength - 1, names.length];
    final rest = BytesBuilder(copy: false);
    final first = 4 * (2 + names.length + lists.length);
    for (final list in lists) {
      words.add(first + rest.length);
      rest.add(
        Uint32List.fromList([list.length, ...list]).buffer.asUint8List(),
      );
    }
    final places = <int>[];
    for (final name in names) {
      places.add(first + rest.length);
      rest.add(utf8.encode('$name\x00'));
    }
    words.insertAll(2, places);
    return {
      _serviceSymbol(featureTable):
          (BytesBuilder(copy: false)
                ..add(Uint32List.fromList(words).buffer.asUint8List())
                ..add(rest.takeBytes()))
              .takeBytes(),
    };
  }

  /// A module that several features use has a name that no prefix can have.
  List<String> get _names {
    var shared = 0;
    return [
      for (final users in _users)
        users.length == 1
            ? _features.names[users.single]
            : 'shared.${++shared}',
    ];
  }

  /// The files of the modules of [image], which are [linked].
  ProgramModules files(NativeObject image, List<LinkedOverlay> linked) {
    final names = _names;
    final files = {
      for (final (i, overlay) in image.overlays.indexed)
        names[i]: _file(i, names[i], image, overlay, linked[i]),
    };
    return ProgramModules(
      files,
      const JsonEncoder.withIndent('  ').convert({
        'target': _target.label.replaceAll('_', '-'),
        'build': _hex(image.buildId),
        'features': {
          for (final (f, feature) in _features.names.indexed)
            feature: [
              for (final (i, users) in _users.indexed)
                if (users.contains(f)) names[i],
            ],
        },
        'modules': {
          for (final MapEntry(key: name, value: bytes) in files.entries)
            name: {'bytes': bytes.length, 'sha256': '${sha256.convert(bytes)}'},
        },
      }),
    );
  }

  Uint8List _file(
    int module,
    String name,
    NativeObject image,
    Overlay overlay,
    LinkedOverlay linked,
  ) {
    final (:bytes, :pointers) = linked;
    final Overlay(:code, :constantsAt, :dataAt) = overlay;
    final places = Uint32List.fromList(pointers).buffer.asUint8List();
    final signature = bytes.length + places.length;
    final signed = _target.kernel == .darwin;
    final length =
        signature +
        (signed ? moduleSignatureBytes(_target, signature, name) : 0);
    final header = ByteData.sublistView(bytes);
    for (final table in FeatureTable.values) {
      final at = code.constants.offsets[_table(module, table)];
      if (at != null) {
        header.setUint32(4 * table.index, constantsAt + at, .little);
      }
    }
    bytes.setAll(16, image.buildId);
    for (final (at, word) in [
      (12, module),
      (32, dataAt),
      (36, bytes.length - dataAt),
      (40, pointers.length),
      (44, signature),
      (48, length),
    ]) {
      header.setUint32(at, word, .little);
    }
    final parts = ByteImage([bytes, places], signature);
    return signed ? signModule(_target, parts, name, dataAt) : parts.bytes;
  }
}

/// What the file of a module starts with. The loader in the libraries reads it.
const _headerBytes = 64;

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
