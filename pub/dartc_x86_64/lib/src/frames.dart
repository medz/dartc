part of '../dartc_x86_64.dart';

// More pages than this are touched by a loop on Windows, whose tables limit
// the instructions that enter a function.
const _pageBytes = 4096, _listedPages = 4;

/// The frame below the frame record: saved vectors, saved words, slots and
/// the storage that callees borrow.
extension on _Emitter {
  void _enter() {
    if (framed) {
      _steps.add(a._pushed(_fp));
      a.mov(_fp, _sp);
      final vectors = _vectors.length * _vectorBytes;
      if (vectors != 0) _steps.add(a._reserved(vectors));
      for (final r in _saved) {
        _steps.add(a._pushed(r));
      }
      _reserve();
      for (final (i, r) in _vectors.indexed) {
        final at = _vectorAt(i);
        a.storeVector(r - _xmm, at);
        _steps.add(VectorStep(a.offset, r - _xmm, bytes + at.offset));
      }
    }
    _moveAll(alloc.entryMoves);
  }

  static const _vectorBytes = 16;

  Memory _vectorAt(int i) => Memory(_fp, offset: -_vectorBytes * (i + 1));

  void _reserve() {
    // PUSH reserves and touches a single word in one byte.
    if (localBytes == 8) {
      a.push(_ax);
      _steps.add(AllocateStep(a.offset, 8));
      return;
    }
    if (abi == .windows && localBytes > _listedPages * _pageBytes) {
      final next = CodeLabel();
      a
        ..mov(_other, _sp)
        ..constant(_tmp, localBytes ~/ _pageBytes)
        ..bind(next)
        ..binaryImmediate(.sub, _other, _pageBytes)
        ..store(_ax, const Memory(_other))
        ..binaryImmediate(.sub, _tmp, 1)
        ..jumpIf(.notEqual, next);
      _steps.add(a._reserved(localBytes));
      return;
    }
    for (var left = localBytes; left > 0; left -= _pageBytes) {
      _steps.add(a._reserved(left > _pageBytes ? _pageBytes : left));
      if (bytes > _pageBytes) a.store(_ax, const Memory(_sp));
    }
  }

  void _leave() {
    if (!framed) return;
    for (final (i, r) in _vectors.indexed) {
      a.loadVector(r - _xmm, _vectorAt(i));
    }
    // A single load and leave are shorter than resetting SP to pop
    // one word. Two or more pops recover the cost of the adjustment.
    if (_saved.isEmpty || _saved.length == 1 && localBytes != 8) {
      if (_saved.isNotEmpty) a.load(_saved.single, _place(_savedWords - 1));
      a.leave();
      return;
    }
    // R11 is scratch, including on a tail transfer. Preserve RAX.
    if (localBytes == 8) {
      a.pop(_other);
    } else if (localBytes != 0) {
      a.lea(_sp, _place(_savedWords - 1));
    }
    for (final r in _saved.reversed) {
      a.pop(r);
    }
    _vectors.isEmpty ? a.pop(_fp) : a.leave();
  }
}
