part of '../dartc_frontend.dart';

/// How the isolate of a library ends. The frames of its host stay, so a throw
/// takes away those of Dart above each of them. No handler gets it but that of
/// the function that C entered, and none of the code runs again.
extension on _Builder {
  /// Whether the isolate that C enters is over.
  ValueId get _hasEnded => _callOwn('_isOver', const [], const []).word;

  /// Leaves the function if the isolate of a library is over. No handler here
  /// gets that.
  void _leaveIfOver() {
    if (!sources.isLibrary) return;
    final outer = _handler;
    _handler = null;
    _defer(
      Declaration(library: 'dartc:isolates', name: 'leave'),
      const [],
      _Value.nullValue,
      (f, _) => f.sources._endsLibrary
          ? f._callOwn('_leaveIfOver', const [], const [])
          : f._null,
    );
    _handler = outer;
  }

  /// Runs [body], which answers C, and [failed] for what it throws. Once the
  /// isolate of a library is over, C gets [none] instead.
  void _untilOver(
    _Typed Function() none,
    void Function() body,
    void Function(_Caught) failed,
  ) {
    if (sources._endsLibrary) _onTrue(_hasEnded, () => _end(none()));
    final (handler, _) = _guarded(const [], takesEnd: true, () {
      body();
      return true;
    });
    if (handler.throws.isEmpty) return;
    final caught = _handle(handler);
    _current.cold = true;
    failed(caught);
  }
}

extension on LibraryMir {
  /// Whether the isolate that C enters can end before the process does.
  bool get _endsLibrary => isLibrary && _ask(() => [endsIsolates]).single;

  /// Whether an isolate can have anything open when its thread ends.
  bool get _opensAny =>
      eventLoop != null ||
      variables.values.any(
        (v) => const {'_openTable', '_ownPages'}.contains(v._variable.name),
      );

  /// Adds what C enters besides the [exports] to [roots]: the event loop if
  /// something needs it, and what looks for the end of the isolate if it can
  /// end. Gives whether there was anything.
  bool _entersMore(Set<Declaration> roots, Set<ExecutableElement> exports) {
    if (eventLoop == null && _schedules) {
      eventLoop = _request(_objects.ownFunction(_eventLoop, const []), []);
      return roots.add(eventLoop!);
    }
    if (startsIsolates && libraryCleanup == null && _opensAny) {
      libraryCleanup = _request(_objects.ownFunction('_endHost', const []), [
        _Value.integer,
      ]);
      return roots.add(libraryCleanup!);
    }
    if (_isGuarded || !_endsLibrary) return false;
    _isGuarded = true;
    for (final e in exports) {
      final body = declarationOf(e);
      if (_instances[body] case final instance?) {
        final isLent = _lending.contains(body), type = e.returnType;
        final guard = _guard(
          instance,
          isLent ? _Value.address : _resultOf(instance.routine.canonical),
          (f) => isLent && !_ffi(type, 'Pointer')
              ? f._emptyCompound(type)
              : f._zero(f._result).word,
        );
        roots.add(guard);
      }
    }
    final loop = _instances[eventLoop!]!;
    eventLoop = _guard(loop, _Value.integer, (f) => f._literal(0));
    return roots.add(eventLoop!);
  }

  /// Puts a function in front of [body] that gives [none] once the isolate is
  /// over.
  Declaration _guard(
    _Instance body,
    _Kind result,
    ValueId Function(_Builder) none,
  ) {
    final id = guardOf(body.id);
    _deferred[id] = _Deferred(
      id,
      body.routine,
      _Demand.none,
      body.kinds,
      result,
      (f, given) {
        _Typed nothing() => .of(result, none(f));
        f._untilOver(
          nothing,
          () => f._end(f._calling(body.id, given, result)),
          (caught) {
            f._onTrue(f._hasEnded, () => f._end(nothing()));
            f._throw(caught);
          },
        );
        return null;
      },
    );
    return id;
  }
}
