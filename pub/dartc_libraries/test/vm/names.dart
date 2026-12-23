import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:test/test.dart';

/// What the documentation comments of the libraries say about members that no
/// other test calls.
void main() {
  streamsAndZones();
  values();
  conversions();
}

void streamsAndZones() {
  test('a base class of transformers leaves only bind to write', () async {
    final numbers = Stream.fromIterable([1, 2]);
    expect(await numbers.transform(_Doubling()).toList(), [2, 4]);
    final any = _Doubling().cast<int, num>();
    expect(await any.bind(Stream.value(4)).toList(), [8]);
    final rest = StreamTransformer<int, int>.fromBind((s) => s.skip(1));
    expect(await rest.bind(Stream.fromIterable([1, 2])).toList(), [2]);
    expect(_View(StreamController<int>.broadcast().stream).isBroadcast, isTrue);
    expect(await _View(Stream.fromIterable([1, 2])).toList(), [1, 2]);
  });

  test('a zone that handles errors is its own error zone', () {
    final outer = Zone.current.errorZone;
    runZoned(() => expect(Zone.current.errorZone, same(outer)));
    runZonedGuarded(() {
      expect(Zone.current.errorZone, same(Zone.current));
      expect(Zone.current.inSameErrorZone(outer), isFalse);
    }, (error, trace) => Error.throwWithStackTrace(error, trace));
  });
}

void values() {
  test('enums compare by index and by name', () {
    expect(Enum.compareByIndex(_Season.spring, _Season.summer), isNegative);
    expect([..._Season.values]..sort(Enum.compareByName), [
      _Season.autumn,
      _Season.spring,
      _Season.summer,
      _Season.winter,
    ]);
    expect(_Season.values.asNameMap()['winter'], _Season.winter);
  });

  test('a list takes the elements of an iterable that fits', () {
    final list = [0, 0, 0, 0];
    List.writeIterable(list, 1, _Two());
    expect(list, [0, 1, 2, 0]);
    expect(() => List.writeIterable(list, 3, _Two()), throwsRangeError);
  });

  test('the data of a URI has a type and a set of characters', () {
    final plain = Uri.parse('data:,a').data!;
    expect(plain.isMimeType('text/plain') && plain.isMimeType(''), isTrue);
    final html = Uri.parse('data:TEXT/html;charset=US-ascii,a').data!;
    expect(html.isMimeType('text/HTML') && html.isCharset('us-ascii'), isTrue);
    expect(html.isMimeType(''), isFalse);
  });

  test('a copy of a time takes the parts that are given', () {
    final leap = DateTime.utc(2020, 2, 29, 1, 2, 3, 4, 5);
    expect(leap.copyWith(year: 2021), DateTime.utc(2021, 3, 1, 1, 2, 3, 4, 5));
    expect(leap.copyWith(isUtc: false), DateTime(2020, 2, 29, 1, 2, 3, 4, 5));
  });
}

void conversions() {
  test('HTML is escaped as far as its place needs', () {
    const text = '<a href="x">\'&/';
    expect(
      htmlEscape.convert(text),
      '&lt;a href=&quot;x&quot;&gt;&#39;&amp;&#47;',
    );
    expect(
      const HtmlEscape(HtmlEscapeMode.element).convert(text),
      '&lt;a href="x"&gt;\'&amp;/',
    );
  });

  test('an object that JSON does not have is told of with its place', () {
    expect(
      () => jsonEncode([_Season.winter]),
      throwsA(
        isA<JsonUnsupportedObjectError>()
            .having((e) => e.unsupportedObject, 'object', _Season.winter)
            .having((e) => e.partialResult, 'result', '['),
      ),
    );
  });

  test('sinks of parts leave little to write', () {
    final based = _Texts()
      ..add('ab')
      ..addSlice('abcd', 1, 3, true);
    expect(based.parts, ['ab', 'bc', 'end']);
    final strings = _Texts();
    strings.asStringSink()
      ..write(12)
      ..close();
    expect(strings.parts.join(), '12end');
    final decoded = _Texts();
    decoded.asUtf8Sink(false)
      ..add([0xc3])
      ..add([0xa9])
      ..close();
    expect(decoded.parts.join(), '\u00e9end');
    final bytes = _Bytes()..addSlice([1, 2, 3, 4], 1, 3, true);
    expect(bytes.parts, [2, 3, -1]);
  });

  test('a view of a set lets nobody change it', () {
    final view = UnmodifiableSetView({1, 2});
    expect(() => view.add(3), throwsUnsupportedError);
    expect(view.union({3}), {1, 2, 3});
  });
}

enum _Season() {
  spring,
  summer,
  autumn,
  winter,
}

final class _Doubling() extends StreamTransformerBase<int, int> {
  @override
  Stream<int> bind(Stream<int> stream) => stream.map((n) => 2 * n);
}

final class _View(super.stream) extends StreamView<int>;

final class _Two() extends IterableBase<int> {
  @override
  Iterator<int> get iterator => [1, 2].iterator;
}

final class _Texts() extends StringConversionSinkBase {
  final parts = <String>[];

  @override
  void addSlice(String text, int start, int end, bool isLast) {
    parts.add(text.substring(start, end));
    if (isLast) close();
  }

  @override
  void close() => parts.add('end');
}

final class _Bytes() extends ByteConversionSinkBase {
  final parts = <int>[];

  @override
  void add(List<int> chunk) => parts.addAll(chunk);

  @override
  void close() => parts.add(-1);
}
