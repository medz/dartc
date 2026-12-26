import 'dart:typed_data';

import 'kind.dart';
import 'modifiers.dart';
import 'names.dart';
import 'parser.dart';
import 'version.dart';

/// The number of a node in a [Tree].
extension type const Node(int index) {
  static const none = Node(0);

  bool get isNone => index == 0;
}

/// The place of a list or of a record in a [Tree]. That of an empty list is 0.
extension type const Place(int index) {
  static const none = Place(0);
}

/// The syntax of one source, in columns: a node is a number, and the garbage
/// collector has nothing to follow. The parts of a node have lower numbers
/// than it has, and all between its first part and it belong to it.
final class Tree {
  new()
    : _source = Uint8List(0),
      _kinds = Uint8List(1 << 10),
      _starts = Uint32List(1 << 10),
      _lefts = Uint32List(1 << 10),
      _rights = Uint32List(1 << 10),
      _more = Uint32List(1 << 10),
      _annotated = [];

  /// Calls [_onFull] once it is to hold [node], too.
  new until(Node node, this._onFull)
    : _source = Uint8List(0),
      _kinds = Uint8List(node.index),
      _starts = Uint32List(node.index),
      _lefts = Uint32List(node.index),
      _rights = Uint32List(node.index),
      _more = Uint32List(1 << 10),
      _annotated = [];

  /// A copy of [other] that takes no more memory than it needs.
  new of(Tree other)
    : _source = other._source,
      _kinds = other._kinds.sublist(0, other._length),
      _starts = other._starts.sublist(0, other._length),
      _lefts = other._lefts.sublist(0, other._length),
      _rights = other._rights.sublist(0, other._length),
      _more = other._more.sublist(0, other._moreLength),
      _length = other._length,
      _moreLength = other._moreLength,
      _annotated = other._annotated.isEmpty ? [] : [...other._annotated],
      version = other.version,
      _bodies = other._bodies;

  Uint8List _source;
  Uint8List _kinds;
  Uint32List _starts;
  Uint32List _lefts;
  Uint32List _rights;
  Uint32List _more;
  int _length = 1;
  int _moreLength = 1;

  /// Nodes and the places of their annotations, in order.
  final List<int> _annotated;

  void Function()? _onFull;

  /// The version of the language that the source is in.
  LanguageVersion version = .latest;

  /// What reads the bodies that were skipped.
  Parser? _bodies;

  Uint8List get source => _source;
  int get length => _length;

  /// How much memory the columns take, in bytes.
  int get size => _length * 13 + _moreLength * 4 + _annotated.length * 8;

  Kind kind(Node node) => Kind.values[_kinds[node.index]];

  /// Where the token is that stands for the node, in bytes from the start of
  /// the source.
  int start(Node node) => _starts[node.index];

  int left(Node node) => _lefts[node.index];
  int right(Node node) => _rights[node.index];

  Node leftNode(Node node) => Node(_lefts[node.index]);
  Node rightNode(Node node) => Node(_rights[node.index]);
  Place leftPlace(Node node) => Place(_lefts[node.index]);
  Place rightPlace(Node node) => Place(_rights[node.index]);
  NameId leftName(Node node) => NameId(_lefts[node.index]);
  NameId rightName(Node node) => NameId(_rights[node.index]);

  /// The number [index] of a record.
  int field(Place record, int index) => _more[record.index + index];
  Node nodeAt(Place record, int index) => Node(field(record, index));

  /// The body of a function that is at [index] of its [record]. If it was
  /// skipped, it is read now, and its nodes are behind all others.
  Node bodyAt(Place record, int index) {
    final node = nodeAt(record, index);
    if (kind(node) != .skippedBody) return node;
    final body = _bodies!.parseBody(this, left(node), right(node));
    _more[record.index + index] = body.index;
    return body;
  }

  Place placeAt(Place record, int index) => Place(field(record, index));
  Modifiers modifiersAt(Place record, int index) =>
      Modifiers(field(record, index));

  int count(Place list) => _more[list.index];
  int item(Place list, int index) => _more[list.index + 1 + index];
  Node itemNode(Place list, int index) => Node(item(list, index));

  bool get hasAnnotations => _annotated.isNotEmpty;

  /// The annotations in front of a declaration, a parameter or a directive.
  Place annotations(Node node) {
    var low = 0, high = _annotated.length ~/ 2;
    while (low < high) {
      final middle = (low + high) ~/ 2, at = _annotated[middle * 2];
      if (at == node.index) return Place(_annotated[middle * 2 + 1]);
      if (at < node.index) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return Place.none;
  }

  /// Takes everything out, to hold the syntax of [source] next, whose bodies
  /// [bodies] reads later if they are skipped.
  void clear(Uint8List source, [Parser? bodies]) {
    _bodies = bodies;
    _source = source;
    _length = 1;
    _moreLength = 1;
    _annotated.clear();
  }

  Node add(Kind kind, int start, [int left = 0, int right = 0]) {
    final at = _length;
    if (at == _kinds.length) _growNodes();
    _kinds[at] = kind.index;
    _starts[at] = start;
    _lefts[at] = left;
    _rights[at] = right;
    _length = at + 1;
    return Node(at);
  }

  void annotate(Node node, Place annotations) =>
      _annotated.addAll([node.index, annotations.index]);

  /// Adds a list of the [items] behind [from], which are taken out there.
  Place addList(List<int> items, int from) {
    final count = items.length - from;
    if (count == 0) return Place.none;
    final at = _moreLength;
    _reserve(count + 1);
    _more[at] = count;
    for (var i = 0; i < count; i++) {
      _more[at + 1 + i] = items[from + i];
    }
    items.length = from;
    _moreLength = at + 1 + count;
    return Place(at);
  }

  /// Adds a record of two to four numbers.
  Place addRecord(int first, int second, [int? third, int? fourth]) {
    final at = _moreLength;
    _reserve(4);
    _more[at] = first;
    _more[at + 1] = second;
    _moreLength = at + 2;
    if (third != null) _more[_moreLength++] = third;
    if (fourth != null) _more[_moreLength++] = fourth;
    return Place(at);
  }

  Place addAll(List<int> numbers) {
    final at = _moreLength;
    _reserve(numbers.length);
    _more.setAll(at, numbers);
    _moreLength = at + numbers.length;
    return Place(at);
  }

  /// How far the columns are filled, to go back to with [cut].
  ({int nodes, int more, int annotated}) get mark =>
      (nodes: _length, more: _moreLength, annotated: _annotated.length);

  void cut(({int nodes, int more, int annotated}) mark) {
    _length = mark.nodes;
    _moreLength = mark.more;
    _annotated.length = mark.annotated;
  }

  void _growNodes() {
    _onFull?.call();
    final size = _length * 2;
    _kinds = Uint8List(size)..setRange(0, _length, _kinds);
    _starts = Uint32List(size)..setRange(0, _length, _starts);
    _lefts = Uint32List(size)..setRange(0, _length, _lefts);
    _rights = Uint32List(size)..setRange(0, _length, _rights);
  }

  void _reserve(int count) {
    var size = _more.length;
    if (_moreLength + count <= size) return;
    while (_moreLength + count > size) {
      size *= 2;
    }
    _more = Uint32List(size)..setRange(0, _moreLength, _more);
  }
}

/// The type arguments of a call and its arguments.
extension type const Arguments(Place place) {
  Place types(Tree tree) => tree.placeAt(place, 0);
  Place values(Tree tree) => tree.placeAt(place, 1);
}

extension type const ParameterParts(Place place) {
  Modifiers modifiers(Tree tree) => tree.modifiersAt(place, 0);
  Node type(Tree tree) => tree.nodeAt(place, 1);
  Node byDefault(Tree tree) => tree.nodeAt(place, 2);
}

extension type const FunctionParts(Place place) {
  Modifiers modifiers(Tree tree) => tree.modifiersAt(place, 0);
  Node result(Tree tree) => tree.nodeAt(place, 1);
  Place typeParameters(Tree tree) => tree.placeAt(place, 2);

  /// Nothing for a getter.
  Place parameters(Tree tree) => tree.placeAt(place, 3);
  Node body(Tree tree) => tree.bodyAt(place, 4);

  /// Whether there is something to run, which is not read for that.
  bool hasBody(Tree tree) => tree.kind(tree.nodeAt(place, 4)) != .noBody;
}

extension type const ConstructorParts(Place place) {
  Modifiers modifiers(Tree tree) => tree.modifiersAt(place, 0);
  Place parameters(Tree tree) => tree.placeAt(place, 1);
  Place initializers(Tree tree) => tree.placeAt(place, 2);
  Node body(Tree tree) => tree.bodyAt(place, 3);

  /// The constructor that a factory only stands for.
  Node target(Tree tree) => tree.nodeAt(place, 4);
}

/// The parts of what has members. An extension has its type in [on], a class
/// or an extension type its constructor in the header in [primary].
extension type const ClassParts(Place place) {
  Modifiers modifiers(Tree tree) => tree.modifiersAt(place, 0);
  Place typeParameters(Tree tree) => tree.placeAt(place, 1);
  Node superclass(Tree tree) => tree.nodeAt(place, 2);
  Place mixins(Tree tree) => tree.placeAt(place, 3);
  Place on(Tree tree) => tree.placeAt(place, 4);
  Place interfaces(Tree tree) => tree.placeAt(place, 5);
  Node primary(Tree tree) => tree.nodeAt(place, 6);
  Place constants(Tree tree) => tree.placeAt(place, 7);
  Place members(Tree tree) => tree.placeAt(place, 8);

  /// The `this` parts in the body, which belong to the constructor in the
  /// header.
  Iterable<Node> primaryBodies(Tree tree) sync* {
    final list = members(tree);
    for (var i = 0; i < tree.count(list); i++) {
      final member = tree.itemNode(list, i);
      if (tree.kind(member) == .primaryBody) yield member;
    }
  }
}

extension type const ImportParts(Place place) {
  Modifiers modifiers(Tree tree) => tree.modifiersAt(place, 0);
  NameId prefix(Tree tree) => NameId(tree.field(place, 1));
  Place configurations(Tree tree) => tree.placeAt(place, 2);
  Place combinators(Tree tree) => tree.placeAt(place, 3);
}
