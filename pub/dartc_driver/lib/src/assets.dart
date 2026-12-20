part of '../dartc_driver.dart';

typedef _Request = ({String? id, String? symbol});
typedef _AssetImage = ({
  Map<String, int> storage,
  Uint8List? index,
  bool namedOnly,
});

String _slot(Declaration resolver) => '${_serviceSymbol(resolver)}.address';

/// A reference to a resolver is an effectful call in MIR. Only references
/// left in the executable after selection and optimization cause placement.
final class _Assets(final Map<Declaration, int>? signatures) {
  final _resolvers = <_Request, Declaration>{};

  Declaration request(String? id, {String? symbol}) =>
      _resolvers.putIfAbsent((id: id, symbol: symbol), () {
        final d = (library: 'dartc:asset', name: '${_resolvers.length}');
        signatures?[d] = id == null ? 2 : 1;
        return d;
      });

  bool owns(Declaration id) =>
      id.library == 'dartc:asset' && _resolvers.containsValue(id);

  /// A typed handler needs a bound on every generated frame before
  /// selection. The same LIR gives the bound without claiming a demand
  /// for a body that may be discarded later.
  Map<Declaration, int> frames(AssetDemands? assets, Target target) {
    if (_resolvers.isEmpty) return const {};
    final loader = _AssetLoader(target.system == .macos, (_) => '');
    final uses = AssetDemands(assets?.supplies ?? const {});
    return callFrameBounds(
      _helpers(loader, Map.of(_resolvers), uses),
      indirectBytes: 0,
      frameBytes: wordServiceFrameBound,
    );
  }

  _AssetImage emit(
    CompiledCode code,
    AssetDemands? demands,
    Target target,
    String Function(String) literal,
    Fragment Function(LirFunction) compile,
  ) {
    const none = (storage: <String, int>{}, index: null, namedOnly: true);
    if (_resolvers.isEmpty) return none;
    final called = {
      for (final f in code.fragments)
        for (final r in f.relocations) r.symbol,
    };
    final live = {
      for (final entry in _resolvers.entries)
        if (called.contains(_serviceSymbol(entry.value)))
          entry.key: entry.value,
    };
    if (live.isEmpty) return none;
    final uses = demands ?? AssetDemands();
    final loader = _AssetLoader(target.system == .macos, literal);
    final helpers = _helpers(loader, live, uses);
    final arities = signatures == null
        ? null
        : {...signatures!, ..._loaderCalls};
    for (final body in helpers) {
      if (arities != null) verifyLir(body, arities);
      code.fragments.add(compile(body));
    }
    return (
      storage: loader.storage,
      index: loader.index,
      namedOnly: !loader.opensProcess,
    );
  }

  List<LirFunction> _helpers(
    _AssetLoader loader,
    Map<_Request, Declaration> live,
    AssetDemands uses,
  ) {
    final opens = <String, Declaration>{};
    Declaration open(String id) => opens.putIfAbsent(id, () => request(id));
    final helpers = <LirFunction>[];
    for (final MapEntry(key: (:id, :symbol), :value) in live.entries) {
      if (symbol != null) {
        uses.ids.add(id!);
        final supply = uses.supplies[id] ?? const InProcess();
        loader.storage[_slot(value)] = 8;
        final acquire = supply is InProcess ? null : open(id);
        helpers.add(loader.bind(value, id, symbol, supply, acquire));
      } else if (id != null) {
        uses.libraries.add(id);
        open(id);
      } else {
        uses.anyId = true;
        helpers.add(loader.select(value, uses.supplies, open));
      }
    }
    for (final MapEntry(:key, :value) in opens.entries) {
      helpers.add(loader.open(value, key, uses.supplies[key]));
    }
    if (loader.paths.isNotEmpty || loader.storage.containsKey(_assetPaths)) {
      helpers.add(loader.locate());
    }
    return helpers;
  }
}
