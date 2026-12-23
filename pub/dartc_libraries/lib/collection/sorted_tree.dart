part of 'collection.dart';

/// An AA tree: a node without a left child has level 1, a left child is one
/// level below its parent, a right child is at most one below, and its own
/// right child is always below. So the depth is at most twice the logarithm of
/// the number of nodes, and only the nodes above a change need work.
abstract base class _SortedTree<K, N extends _Node<K, N>>(
  int Function(K a, K b)? compare,
  bool Function(dynamic potentialKey)? isValidKey,
) {
  final int Function(K a, K b) _compare =
      compare ?? (a, b) => Comparable.compare(a as Comparable, b as Comparable);
  final bool Function(dynamic potentialKey)? _isValidKey = isValidKey;

  N? _root;
  int _length = 0;

  /// Tells an iterator that the nodes changed.
  int _changes = 0;

  /// The nodes above the place that [_seek] found, from the root on.
  final List<N> _path = [];

  bool _accepts(Object? key) => _isValidKey == null || _isValidKey(key);

  /// The node of [key] or null. An empty tree compares the key too, so that one
  /// without an order is refused.
  N? _find(K key) {
    var node = _root;
    if (node == null) _compare(key, key);
    while (node != null) {
      final order = _compare(key, node.key);
      if (order == 0) return node;
      node = order < 0 ? node.left : node.right;
    }
    return null;
  }

  N? _findAny(Object? key) => _accepts(key) && key is K ? _find(key) : null;

  /// As [_find], and leaves the way in [_path]. [_after] tells on which side of
  /// the last node a new one belongs.
  N? _seek(K key) {
    _path.clear();
    var node = _root;
    if (node == null) _compare(key, key);
    while (node != null) {
      final order = _compare(key, node.key);
      if (order == 0) return node;
      _path.add(node);
      _after = order > 0;
      node = _after ? node.right : node.left;
    }
    return null;
  }

  bool _after = false;

  /// Adds [node] where [_seek] did not find its key.
  void _insert(N node) {
    if (_path.isEmpty) {
      _root = node;
    } else if (_after) {
      _path.last.right = node;
    } else {
      _path.last.left = node;
    }
    _length++;
    _changes++;
    for (var i = _path.length - 1; i >= 0; i--) {
      final top = _path[i];
      _replace(i, top, _split(_skew(top)));
    }
  }

  /// Makes [node] the child of the node above the place [depth] of the path,
  /// which had [old].
  void _replace(int depth, N old, N? node) {
    if (depth == 0) {
      _root = node;
      return;
    }
    final parent = _path[depth - 1];
    if (identical(parent.left, old)) {
      parent.left = node;
    } else {
      parent.right = node;
    }
  }

  /// Turns a left child of the same level into the parent.
  N _skew(N node) {
    final left = node.left;
    if (left == null || left.level != node.level) return node;
    node.left = left.right;
    left.right = node;
    return left;
  }

  /// Lifts the middle one of three nodes of the same level.
  N _split(N node) {
    final right = node.right;
    if (right == null || right.right?.level != node.level) return node;
    node.right = right.left;
    right.left = node;
    right.level++;
    return right;
  }

  N? _remove(Object? key) {
    final node = _accepts(key) && key is K ? _seek(key) : null;
    if (node == null) return null;
    final depth = _path.length;
    if (node.left == null) {
      _replace(depth, node, node.right);
    } else {
      // The next node takes the place of this one.
      _path.add(node);
      var next = node.right!;
      while (next.left != null) {
        _path.add(next);
        next = next.left!;
      }
      _replace(_path.length, next, next.right);
      _replace(depth, node, next);
      next
        ..left = node.left
        ..right = node.right
        ..level = node.level;
      _path[depth] = next;
    }
    _length--;
    _changes++;
    for (var i = _path.length - 1; i >= 0; i--) {
      final top = _path[i];
      _replace(i, top, _lower(top));
    }
    return node;
  }

  /// Restores the levels of [node] after one of its subtrees lost a level.
  N _lower(N node) {
    final left = node.left?.level ?? 0;
    final right = node.right;
    if (left >= node.level - 1 && (right?.level ?? 0) >= node.level - 1) {
      return node;
    }
    node.level--;
    if (right != null && right.level > node.level) right.level = node.level;
    final top = _skew(node);
    final next = top.right;
    if (next != null) {
      final second = top.right = _skew(next);
      final third = second.right;
      if (third != null) second.right = _skew(third);
    }
    final lifted = _split(top);
    final below = lifted.right;
    if (below != null) lifted.right = _split(below);
    return lifted;
  }

  void _clear() {
    _root = null;
    _length = 0;
    _changes++;
    _path.clear();
  }

  N? _firstNode() {
    var node = _root;
    while (node?.left != null) {
      node = node!.left;
    }
    return node;
  }

  N? _lastNode() {
    var node = _root;
    while (node?.right != null) {
      node = node!.right;
    }
    return node;
  }

  void _forEachNode(void Function(N node) action) {
    for (final walk = _NodeWalk<K, N>(this); walk.moveNext();) {
      action(walk._node!);
    }
  }
}

abstract base class _Node<K, N extends _Node<K, N>>(final K key) {
  N? left;
  N? right;
  int level = 1;
}

/// Goes through the nodes in order.
base class _NodeWalk<K, N extends _Node<K, N>>(final _SortedTree<K, N> _tree) {
  final int _changes = _tree._changes;

  /// The nodes to come whose left subtree is done or is being done.
  final List<N> _open = [];
  N? _node;

  /// The subtree that comes next.
  N? _next = _tree._root;

  bool moveNext() {
    if (_tree._changes != _changes) throw ConcurrentModificationError(_tree);
    for (var node = _next; node != null; node = node.left) {
      _open.add(node);
    }
    if (_open.isEmpty) {
      _next = null;
      _node = null;
      return false;
    }
    final node = _node = _open.removeLast();
    _next = node.right;
    return true;
  }
}

final class _KeyWalk<K, N extends _Node<K, N>>(super._tree)
    extends _NodeWalk<K, N>
    implements Iterator<K> {
  @override
  K get current => _node == null ? null as K : _node!.key;
}
