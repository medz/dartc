part of '../dartc_frontend.dart';

/// The native address names a source entry, never dynamically generated
/// executable memory. A listener needs a second entry that only posts.
final class _Callback(
  final VariableElement variable,
  final Declaration body,
  final int slot, {
  required final bool listener,
  required final int? exceptional,
}) {
  Declaration get pointer =>
      listener ? (library: 'dartc:post', name: 'send$slot') : body;

  MirFunction sender() {
    const arg = ValueId(0), target = ValueId(1), result = ValueId(2);
    return MirFunction(pointer, [
      BasicBlock(
        const BlockId(0),
        [arg],
        [
          (target, FunctionReference(body)),
          (result, StaticCall(postCallback, [arg, target])),
        ],
        Return(result),
      ),
    ]);
  }
}

extension on _Builder {
  /// A registration in a loop must close before the next iteration. Only a
  /// straight-line tail up to the close establishes that property here.
  bool _closedInIteration(VariableElement v, InstanceCreationExpression init) {
    final statement = init.thisOrAncestorOfType<Statement>();
    final block = statement?.parent;
    if (block is! Block || statement == null || _tries != 0) return false;
    for (final next in block.statements.skip(
      block.statements.indexOf(statement) + 1,
    )) {
      if (next is VariableDeclarationStatement) continue;
      if (next is! ExpressionStatement) return false;
      if (next.expression
          case MethodInvocation(
            target: SimpleIdentifier(:final element),
            methodName: SimpleIdentifier(name: 'close'),
            isCascaded: false,
            isNullAware: false,
          )
          when element == v) {
        return true;
      }
    }
    return false;
  }

  (ExecutableElement, _Value, int?) _callbackSignature(
    InstanceCreationExpression init,
    DartType native,
    bool listener,
  ) {
    final args = init.argumentList.arguments;
    final callback = args.first.argumentExpression.unParenthesized;
    final target = switch (callback) {
      SimpleIdentifier(element: final TopLevelFunctionElement e) => e,
      SimpleIdentifier(element: final LocalFunctionElement e)
          when _localOwner(e) == element && closures.literals.containsKey(e) =>
        e,
      FunctionExpression(declaredFragment: final fragment?)
          when fragment.element is LocalFunctionElement =>
        fragment.element,
      _ => throw const _OutsideSlice(),
    };
    if (native is! FunctionType ||
        target.isExternal ||
        !_signature(target, true) ||
        target.formalParameters.length != 1) {
      throw const _OutsideSlice();
    }
    final argument = _valueType(target.formalParameters.single.type);
    if (argument != _Value.integer && argument != _Value.nativeAddress) {
      throw const _OutsideSlice();
    }
    final abi = sources.foreign!.lookup(native, target.type, callback: true);
    if (abi == null ||
        abi.arguments.single.storage.bytes != 8 ||
        abi.result.storage.format != .none &&
            (listener ||
                !_int(target.returnType) ||
                abi.result.storage.bytes != 8)) {
      throw const _OutsideSlice();
    }
    int? exceptional;
    if (abi.result.storage.format != .none) {
      if (args.length != 2 || args.last is! NamedArgument) {
        throw const _OutsideSlice();
      }
      final value = args.last.argumentExpression;
      exceptional = value.computeConstantValue()?.value?.toIntValue();
      if (exceptional == null) throw const _OutsideSlice();
    } else if (args.length != 1) {
      throw const _OutsideSlice();
    } else if (!listener) {
      exceptional = 0;
    }
    return (target, argument!, exceptional);
  }

  ValueId _register(VariableElement variable, InstanceCreationExpression init) {
    final creation = init.constructorName;
    final type = init.staticType;
    if (element != sources.entry ||
        type is! InterfaceType ||
        !_ffi(type, 'NativeCallable') ||
        type != variable.type ||
        !_directConstructor(creation) ||
        !variable.isFinal ||
        _handles.containsKey(variable)) {
      throw const _OutsideSlice();
    }
    final listener = switch (creation.element?.name) {
      'isolateLocal' => false,
      'listener' => true,
      _ => throw const _OutsideSlice(),
    };
    if ((_breakable?.repeats ?? false) &&
        (listener || !_closedInIteration(variable, init))) {
      throw const _OutsideSlice();
    }
    final (target, argument, exceptional) = _callbackSignature(
      init,
      type.typeArguments.single,
      listener,
    );
    final slot = sources.callbackCount;
    final name = target is LocalFunctionElement
        ? (
            library: element.library.uri.toString(),
            name: '${element.name}.${variable.name}',
          )
        : declarationOf(target);
    final id = (library: name.library, name: '${name.name}.native$slot');
    final action = _Callback(
      variable,
      id,
      slot,
      listener: listener,
      exceptional: exceptional,
    );
    _handles[variable] = action;
    sources._callbacks[id] = action;
    sources.declarations[id] = target;
    sources.signatures?[id] = 1;
    sources.signatures?[action.pointer] = 1;
    sources._pending.add((id, [argument]));
    final context =
        target is LocalFunctionElement && closures.plan(element).traced
        ? _context
        : null;
    return _define(
      StaticCall(openCallback, [
        _define(IntLiteral(slot)),
        context ?? _define(NullLiteral()),
      ], signature: const CallSignature(references: {1})),
    );
  }

  ValueId? _assignCallback(Expression node) {
    if (node
        case AssignmentExpression(
          leftHandSide: SimpleIdentifier(),
          writeElement: final LocalVariableElement v,
          rightHandSide: final InstanceCreationExpression init,
        )
        when v.isLate &&
            v.isFinal &&
            _ffi(v.type, 'NativeCallable') &&
            node.operator.lexeme == '=' &&
            node.parent is ExpressionStatement &&
            closures.plan(element).writes[v]?.length == 1) {
      // Every subsequent use must be dominated by the unique assignment.
      // In particular the declaration cannot outlive an iteration.
      final block = node.parent?.parent;
      if (block is! Block ||
          !block.statements.whereType<VariableDeclarationStatement>().any(
            (s) => s.variables.variables.any(
              (d) => d.declaredFragment?.element == v,
            ),
          )) {
        throw const _OutsideSlice();
      }
      return _register(v, init);
    }
    return null;
  }

  ValueId? _callbackAccess(Expression node) {
    if (node is AssignmentExpression) {
      if (_assignCallback(node) case final value?) return value;
    }
    if (node
        case PrefixedIdentifier(
              prefix: final receiver,
              identifier: SimpleIdentifier(:final name),
            ) ||
            PropertyAccess(
              target: final SimpleIdentifier receiver,
              propertyName: SimpleIdentifier(:final name),
              isNullAware: false,
            )) {
      final action = _handles[receiver.element];
      if (action != null) {
        if (name == 'nativeFunction') {
          return _define(FunctionReference(action.pointer));
        }
        if (name == 'keepIsolateAlive') {
          return _define(
            StaticCall(callbackKeepsAlive, [_define(IntLiteral(action.slot))]),
          );
        }
      }
    }
    if (node
        case AssignmentExpression(
          leftHandSide: PrefixedIdentifier(
            prefix: SimpleIdentifier(:final element),
            identifier: SimpleIdentifier(name: 'keepIsolateAlive'),
          ),
          :final rightHandSide,
        )
        when node.operator.lexeme == '=' &&
            _handles.containsKey(element) &&
            _kind(rightHandSide) == _Value.boolean) {
      final keep = _expression(rightHandSide);
      _define(
        StaticCall(keepCallbackAlive, [
          _define(IntLiteral(_handles[element]!.slot)),
          keep,
        ]),
      );
      return keep;
    }
    if (node case MethodInvocation(
      target: SimpleIdentifier(:final element),
      methodName: SimpleIdentifier(name: 'close'),
      isNullAware: false,
      isCascaded: false,
    )) {
      final action = _handles[element];
      if (action != null) {
        return _define(
          StaticCall(action.listener ? closeListener : closeCallback, [
            _define(IntLiteral(action.slot)),
          ]),
        );
      }
    }
    return null;
  }
}
