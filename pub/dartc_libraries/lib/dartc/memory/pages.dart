part of '../memory.dart';

/// What a program may do with the memory of [Pages]. Anything else ends it.
extension type const Access._(int _access) {
  static const none = Access._(system.noAccess);
  static const read = Access._(system.readAccess);
  static const readWrite = Access._(system.writeAccess);
}

/// Memory that comes from the system in whole pages.
///
/// A program decides for each page whether it can be used, and whether it takes
/// memory or is an address only. So a list can grow without ever moving, and a
/// page without access can catch who goes too far:
///
/// ```dart
/// final pages = Pages.open(1 << 40, .none);
/// pages.protect(0, 1 << 20, .readWrite);
/// pages.start.value = 1;
/// pages.close();
/// ```
///
/// Places are bytes from the [start] on, and multiples of [size] as lengths are.
/// To change pages here and there takes more of the system than to do so next to
/// each other: Linux refuses after some ten thousand pieces.
extension type const Pages._(Slice<Uint8> bytes) {
  /// How large a page is at most, where this program can run. The kernel can
  /// have smaller ones, so what it says about its own pages may mean those.
  static int get size => system.pageBytes;

  /// [length] bytes, which are zero. Throws an [ArgumentError] if the system does
  /// not give them.
  ///
  /// Without an access they take no memory. Otherwise, Windows counts all of them
  /// at once, and Linux may promise more than it has.
  factory open(int length, [Access access = .readWrite]) {
    if (!_isLength(length)) _unfit();
    final at = system.mapPages(length, access._access);
    return at < 0 ? _lacking() : Pages._(Slice(.fromAddress(at), length));
  }

  /// Like [Pages.open], but has no pages at [nullptr] instead of throwing.
  factory tryOpen(int length, [Access access = .readWrite]) {
    final at = _isLength(length) ? system.mapPages(length, access._access) : -1;
    return Pages._(
      at < 0 ? Slice(nullptr, 0) : Slice(.fromAddress(at), length),
    );
  }

  Pointer<Uint8> get start => bytes.start;
  int get length => bytes.length;

  /// Lets the program do [access] with the bytes [from] up to [to], which stay as
  /// they are. Throws an [ArgumentError] if the system refuses, after which some
  /// of them can have the new access.
  ///
  /// So [Access.none] gives no memory back, which [discard] does.
  void protect(int from, int to, Access access) {
    if (!_isWhole(from, to, length)) _unfit();
    if (!tryProtect(from, to, access)) _lacking();
  }

  /// Like [protect], but tells whether it was done instead of throwing.
  bool tryProtect(int from, int to, Access access) =>
      _isWhole(from, to, length) &&
      (from == to ||
          system.protectPages(
                start.address + from,
                to - from,
                access._access,
              ) >=
              0);

  /// Gives the memory of the bytes [from] up to [to] back, but not the addresses.
  /// They are zero again, and the program may do [access] with them. Throws an
  /// [ArgumentError] if the system refuses, after which they can hold anything
  /// and have no access.
  void discard(int from, int to, [Access access = .none]) {
    if (!_isWhole(from, to, length)) _unfit();
    if (!tryDiscard(from, to, access)) _lacking();
  }

  /// Like [discard], but tells whether it was done instead of throwing.
  bool tryDiscard(int from, int to, [Access access = .none]) =>
      _isWhole(from, to, length) &&
      (from == to ||
          system.discardPages(
                start.address + from,
                to - from,
                access._access,
              ) >=
              0);

  /// Gives all back, once. Throws an [ArgumentError] if the system refuses, after
  /// which the program has them as before. Linux does so at times while there are
  /// as many pieces as it allows.
  void close() {
    if (length == 0) return;
    if (system.unmapPages(start.address, length) < 0) _lacking();
  }

  static bool _isLength(int length) => length > 0 && length & size - 1 == 0;

  static bool _isWhole(int from, int to, int length) =>
      from >= 0 && from <= to && to <= length && (from | to) & size - 1 == 0;

  static Never _unfit() => throw ArgumentError('These are no whole pages.');
}
