part of 'internal.dart';

/// An object that only those have who got it from its maker. It stays equal to
/// itself in every isolate.
abstract interface class Capability {
  factory Capability() = _Capability;
}

/// The [_number]th of the isolate whose mailbox is at [_mailbox], which no
/// later isolate gets.
final class _Capability._(final int _mailbox, final int _number)
    implements Capability {
  static var _made = 0;

  factory _Capability() => _Capability._(mailbox, _made++);

  @override
  bool operator ==(Object other) =>
      other is _Capability &&
      other._mailbox == _mailbox &&
      other._number == _number;

  @override
  int get hashCode => Object.hash(_mailbox, _number);
}
