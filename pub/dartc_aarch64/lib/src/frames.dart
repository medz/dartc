part of 'emitter.dart';

/// One saved register or two of a kind, from a word of the frame on.
final class _SavedGroup(final int word, final int first, final int? second);

extension on FunctionEmitter {
  /// Stores or loads [group]; where [moving], sp moves by [bytes] before a
  /// store or after a load.
  int _access(
    _SavedGroup group, {
    required bool load,
    bool moving = false,
    int bytes = 0,
  }) {
    final _SavedGroup(:word, :first, :second) = group;
    if (second != null) {
      final Writeback writeback = !moving
          ? .none
          : load
          ? .after
          : .before;
      final index = moving ? bytes ~/ 8 : word;
      return pair(first, second, sp, index, load: load, writeback: writeback);
    }
    if (!moving) return (load ? loadWord : store)(first, sp, word);
    return indexed(first, sp, bytes, load: load, before: !load);
  }

  /// A small frame takes its space as it saves the first registers, then
  /// stores the frame record above them; a larger one touches its pages in
  /// order so that it meets the guard page. Without registers to save, a
  /// parameter can take the space.
  void _enter() {
    _steps = [];
    _enteredAt = _words.length;
    final arriving = _arriving;
    if (_smallFrame) {
      final frameBytes = _extra + 16;
      if (_folded) {
        _save(_savedGroups.first, moved: frameBytes);
      } else {
        _step(
          arriving != null && frameBytes <= 256
              ? indexed(arriving, sp, -frameBytes, load: false, before: true)
              : subImmediate(sp, sp, frameBytes),
          (end) => AllocateStep(end, frameBytes),
        );
      }
      _step(
        pair(frame, link, sp, _extra ~/ 8, load: false),
        (end) => SaveStep(end, frame, second: link, offset: _extra),
      );
      _step(addImmediate(frame, sp, _extra), (end) => RecordStep(end, _extra));
      _savedGroups.skip(_folded ? 1 : 0).forEach(_save);
    } else {
      _step(pushFrame, (end) => SaveStep(end, frame, second: link, moved: 16));
      _step(addImmediate(frame, sp, 0), (end) => RecordStep(end, 0));
      _reserve(_extra);
      _savedGroups.forEach(_save);
    }
    if (arriving != null && _extra + 16 > 256) {
      _step(store(arriving, sp, 0), TouchStep.new);
    }
    _reserve(_outgoing);
  }

  /// Builds the frame of [call] alone.
  void _enterFor(ValueId call) => _allocation.returnsOnly(call)
      ? _words.add(indexed(link, sp, -16, load: false, before: true))
      : _enter();

  void _leaveAfter(ValueId call) => _allocation.returnsOnly(call)
      ? _words.add(indexed(link, sp, 16, load: true, before: false))
      : _restoreFrame();

  /// The register of the parameter that the entry stores in the first slot.
  int? get _arriving => switch (_allocation.entering) {
    final value? => _allocation.locations[value]!.register,
    null => null,
  };

  /// Emits [word] for an instruction that belongs to a frame.
  void _step(int word, FrameStep Function(int end) step) {
    _words.add(word);
    if (isWindows) _steps.add(step(4 * (_words.length - _enteredAt)));
  }

  /// Saves [group] where sp gets by moving down [moved] bytes.
  void _save(_SavedGroup group, {int moved = 0}) {
    final _SavedGroup(:word, :first, :second) = group;
    _step(
      _access(group, load: false, moving: moved != 0, bytes: -moved),
      (end) => SaveStep(
        end,
        first,
        second: second,
        offset: moved == 0 ? 8 * word : 0,
        moved: moved,
      ),
    );
  }

  // Touch pages in order so a large frame meets the guard page.
  void _reserve(int bytes) {
    for (var left = bytes; left > 0; left -= 4096) {
      final part = left < 4096 ? left : 4096;
      _step(
        part == 4096
            ? subImmediate(sp, sp, 1, shifted: true)
            : subImmediate(sp, sp, part),
        (end) => AllocateStep(end, part),
      );
      if (bytes > 4096) _step(store(zero, sp, 0), TouchStep.new);
    }
  }

  void _restoreFrame() {
    if (_outgoing != 0) _relative(sp, sp, _outgoing);
    if (_smallFrame) {
      _words.add(pair(frame, link, sp, _extra ~/ 8, load: true));
      for (final group in _savedGroups.skip(_folded ? 1 : 0)) {
        _words.add(_access(group, load: true));
      }
      _words.add(
        _folded
            ? _access(
                _savedGroups.first,
                load: true,
                moving: true,
                bytes: _extra + 16,
              )
            : addImmediate(sp, sp, _extra + 16),
      );
    } else {
      for (final group in _savedGroups) {
        _words.add(_access(group, load: true));
      }
      if (_extra != 0) _words.add(addImmediate(sp, frame, 0));
      _words.add(popFrame);
    }
    if (!_framed) _describeFrame();
  }

  /// Whether at most one instruction loads the saved registers.
  bool get _restoresAtOnce =>
      _savedGroups.isEmpty || _savedGroups.length == 1 && _outgoing == 0;

  /// A throw gives its handler the frame record alone.
  void _regainStack() {
    final pages = recordOffset >> 12, rest = recordOffset & 4095;
    if (pages != 0) _words.add(subImmediate(sp, frame, pages, shifted: true));
    if (pages != 0 && rest == 0) return;
    _words.add(subImmediate(sp, pages == 0 ? frame : sp, rest));
  }

  /// Tells Windows where the code has the frame that [_enter] built.
  void _describeFrame() {
    if (!isWindows) return;
    _frames.add(CodeFrame(4 * _enteredAt, 4 * _words.length, _steps));
  }
}
