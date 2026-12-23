part of 'internal.dart';

/// An object that only those have who got it from its maker. It stays equal to
/// itself in every isolate.
abstract interface class Capability {
  factory() = _Capability;
}

/// Has a number that nothing else gets in the mailbox at [_mailbox], also in a
/// later isolate.
final class _Capability._(final int _mailbox, final int _number)
    implements Capability {
  factory() => _Capability._(mailbox, takeNumber());

  @override
  bool operator ==(Object other) =>
      other is _Capability &&
      other._mailbox == _mailbox &&
      other._number == _number;

  @override
  int get hashCode => Object.hash(_mailbox, _number);
}
