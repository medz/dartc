part of 'printer.dart';

extension on Printer {
  void _statement(Node node, Kind kind) => switch (kind) {
    .caseCondition => _case(node),
    .guarded => _guarded(node),
    .loopVariable => _marked('v', () => _loopVariable(node)),
    .switchMember => _switchMember(node),
    .catchClause => _catch(node),
    .asserting => _assertion(node),
    _ => _marked('s', () => _whole(node, kind)),
  };

  void _case(Node node) {
    add(_tree.leftNode(node));
    _maybe('case', _tree.rightNode(node));
  }

  void _guarded(Node node) {
    add(_tree.leftNode(node));
    _maybe('when', _tree.rightNode(node));
  }

  void _loopVariable(Node node) {
    final parts = _tree.leftPlace(node);
    _modifiers(_tree.modifiersAt(parts, 0));
    add(_tree.nodeAt(parts, 1));
    _nameOf(_tree.rightName(node));
  }

  void _switchMember(Node node) {
    _all(_tree.leftPlace(node), (head) {
      switch (_tree.kind(head)) {
        case .label:
          _nameOf(_tree.leftName(head));
        case .defaultHead:
          _write('default');
        default:
          _maybe('case', _tree.leftNode(head));
      }
      _write(':');
    });
    _all(_tree.rightPlace(node));
  }

  void _catch(Node node) {
    final parts = _tree.leftPlace(node);
    _maybe('on', _tree.nodeAt(parts, 0));
    if (!_tree.nodeAt(parts, 1).isNone) {
      _maybe('catch (', _tree.nodeAt(parts, 1));
      add(_tree.nodeAt(parts, 2));
      _write(')');
    }
    add(_tree.rightNode(node));
  }

  void _assertion(Node node) {
    _maybe('assert (', _tree.leftNode(node));
    add(_tree.rightNode(node));
    _write(')');
  }

  void _whole(Node node, Kind kind) {
    final left = _tree.leftNode(node), right = _tree.rightNode(node);
    switch (kind) {
      case .block:
        _in('{', _tree.leftPlace(node), '}');
      case .expressionStatement:
        add(left);
      case .empty:
        break;
      case .branch:
        final parts = _tree.rightPlace(node);
        _maybe('if (', left);
        _maybe(')', _tree.nodeAt(parts, 0));
        _maybe('else', _tree.nodeAt(parts, 1));
      case .whileLoop:
        _maybe('while (', left);
        _maybe(')', right);
      case .doLoop:
        _maybe('do', left);
        _maybe('while (', right);
        _write(')');
      case .forLoop:
        final parts = _tree.leftPlace(node);
        _write('for (');
        add(_tree.nodeAt(parts, 0));
        add(_tree.nodeAt(parts, 1));
        _all(_tree.placeAt(parts, 2));
        _maybe(')', right);
      case .forIn || .awaitForIn:
        final parts = _tree.leftPlace(node);
        _write(kind == .forIn ? 'for (' : 'await for (');
        add(_tree.nodeAt(parts, 0));
        _maybe('in', _tree.nodeAt(parts, 1));
        _maybe(')', right);
      case .switchStatement:
        _maybe('switch (', left);
        _in(') {', _tree.rightPlace(node), '}');
      case .labeled:
        _nameOf(_tree.leftName(node));
        _maybe(':', right);
      case .tryStatement:
        final parts = _tree.rightPlace(node);
        _maybe('try', left);
        _all(_tree.placeAt(parts, 1));
        _maybe('finally', _tree.nodeAt(parts, 0));
      default:
        _jump(node, kind, left);
    }
  }

  void _jump(Node node, Kind kind, Node left) {
    switch (kind) {
      case .returning:
        _write('return');
        add(left);
      case .breaking || .continuing:
        _write(kind == .breaking ? 'break' : 'continue');
        if (_tree.left(node) != 0) _nameOf(_tree.leftName(node));
      case .rethrowing:
        _write('rethrow');
      default:
        _maybe(kind == .yielding ? 'yield' : 'yield *', left);
    }
  }

  static const _relations = {
    Kind.equalPattern: '==', Kind.notEqualPattern: '!=', //
    Kind.lessPattern: '<', Kind.greaterPattern: '>',
    Kind.lessEqualPattern: '<=', Kind.greaterEqualPattern: '>=',
  };

  void _pattern(Node node, Kind kind) {
    if (kind == .restPattern) {
      _write('...');
      return add(_tree.leftNode(node));
    }
    if (kind == .entryPattern) {
      add(_tree.leftNode(node));
      return _maybe(':', _tree.rightNode(node));
    }
    if (kind == .fieldPattern) {
      if (_tree.source[_tree.start(node)] != 0x3a) {
        _nameOf(_tree.leftName(node));
      }
      return _maybe(':', _tree.rightNode(node));
    }
    if (kind == .declareFinal || kind == .declareVar) {
      void write() {
        _write(kind == .declareFinal ? 'final' : 'var');
        add(_tree.leftNode(node));
        _maybe('=', _tree.rightNode(node));
      }

      return _tree.right(node) == 0 ? write() : _marked('v', write);
    }
    _marked('p', () => _wholePattern(node, kind));
  }

  void _wholePattern(Node node, Kind kind) {
    final left = _tree.leftNode(node), right = _tree.rightNode(node);
    if (_relations[kind] case final operator?) return _maybe(operator, left);
    switch (kind) {
      case .orPattern || .andPattern:
        add(left);
        _maybe(kind == .orPattern ? '||' : '&&', right);
      case .castPattern:
        add(left);
        _maybe('as', right);
      case .nullCheckPattern || .nullAssertPattern:
        add(left);
        _write(kind == .nullCheckPattern ? '?' : '!');
      case .constantPattern:
        add(left);
      case .namePattern:
        _nameOf(_tree.leftName(node));
      case .variablePattern:
        final parts = _tree.rightPlace(node);
        _modifiers(_tree.modifiersAt(parts, 0));
        add(_tree.nodeAt(parts, 1));
        _nameOf(_tree.leftName(node));
      case .listPattern || .mapPattern:
        _types(_tree.leftPlace(node));
        final (open, close) = kind == .listPattern ? ('[', ']') : ('{', '}');
        _in(open, _tree.rightPlace(node), close);
      case .recordPattern:
        _in('(', _tree.leftPlace(node), ')');
      case .objectPattern:
        _unmarkedType(left);
        _in('(', _tree.rightPlace(node), ')');
      default:
        throw StateError('$kind');
    }
  }
}
