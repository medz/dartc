/// What a node of a tree is. Each kind says what its left and right numbers
/// are: a node, a list, a name, or a record of more numbers. `[…]` is a list,
/// `{…}` a record, and a `?` tells that the number is 0 if there is none.
enum Kind() {
  none,

  // Expressions.

  /// name
  name,
  integer,
  floating,

  /// One string without expressions in it.
  string,

  /// `[places of texts and expressions, one after the other]`
  interpolation,

  /// `[string or interpolation]`
  adjacentStrings,

  /// name, with its periods
  symbol,
  nullLiteral,
  trueLiteral,
  falseLiteral,
  thisExpression,
  superExpression,

  /// `[type arguments]?, [elements]`
  list,
  setOrMap,

  /// `[fields]`
  record,

  /// name, value: a field of a record or an argument
  named,

  /// key, value
  mapEntry,

  /// expression
  spread,
  nullSpread,

  /// expression: an element, or the key or value of an entry
  nullAware,

  /// expression
  parenthesized,

  /// expression: what `const` is in front of
  constant,

  /// constructorName, Arguments: what `new` or `const` is in front of
  create,

  /// type, name?: a constructor, whose class can also be the first of two names
  constructorName,

  /// name
  shorthand,

  /// target, name
  property,
  nullProperty,

  /// target, index
  element,
  nullElement,

  /// target, Arguments
  call,

  /// `target, [type arguments]`
  instantiate,

  /// expression
  notNull,
  negate,
  complement,
  not,
  increment,
  decrement,
  incrementAfter,
  decrementAfter,
  awaiting,
  throwing,

  /// left, right
  ifNull,
  either,
  both,
  equal,
  notEqual,
  less,
  greater,
  lessEqual,
  greaterEqual,
  or,
  xor,
  and,
  shiftLeft,
  shiftRight,
  shiftRightUnsigned,
  add,
  subtract,
  multiply,
  divide,
  modulo,
  truncatingDivide,

  /// expression, type
  isType,
  isNotType,
  asType,

  /// target, value
  assign,
  assignIfNull,
  assignOr,
  assignXor,
  assignAnd,
  assignShiftLeft,
  assignShiftRight,
  assignShiftRightUnsigned,
  assignAdd,
  assignSubtract,
  assignMultiply,
  assignDivide,
  assignModulo,
  assignTruncatingDivide,

  /// pattern, value
  assignPattern,

  /// condition, {then, else}
  conditional,

  /// `target, [sections]`
  cascade,
  nullCascade,

  /// What the sections of a cascade are applied to.
  cascadeTarget,

  /// `value, [switchCase]`
  switchExpression,

  /// guarded or pattern, value
  switchCase,

  // Types.

  /// `name, [type arguments]?`
  namedType,

  /// `{prefix, name}, [type arguments]?`
  prefixedType,
  voidType,

  /// type
  nullableType,

  /// `result?, {[type parameters]?, [parameters]}`
  functionType,

  /// `[parameters]`
  recordType,

  // Declarations.

  /// name, bound?
  typeParameter,

  /// name?, Parameter
  parameter,

  /// `{modifiers, type?}, [variable]`
  variables,

  /// name, value?
  variable,

  /// name?, Function
  function,

  /// name, Constructor
  constructor,

  /// `[initializers]`, body: what `this` starts in the body of a class
  primaryBody,

  /// name, Class
  classLike,
  mixin,
  extension,
  extensionType,
  enumeration,

  /// name, {constructor?, Arguments?}
  enumConstant,

  /// `name, {[type parameters]?, type}`
  alias,

  // Directives.

  /// name?
  library,

  /// string or packagePath, Import
  import,
  export,

  /// The end in the source: what an import names without quotes
  packagePath,

  /// name, {string?, string or packagePath}: another library if a constant has this value
  configuration,

  /// `[names]`
  show,
  hide,

  /// string
  part,

  /// string?, name?
  partOf,

  /// `[directives], [declarations]`
  unit,

  // Bodies and initializers.

  /// Only a semicolon.
  noBody,

  /// expression
  expressionBody,

  /// The start and the end of a body that was not parsed.
  skippedBody,

  /// name?, Arguments
  superInitializer,
  thisInitializer,

  /// name, value
  fieldInitializer,

  // Statements. An element of a list is in the place of the statement if a
  // condition or a loop is in one.

  /// `[statements]`
  block,

  /// expression
  expressionStatement,
  empty,

  /// expression, guarded or pattern
  caseCondition,

  /// pattern, guard
  guarded,

  /// condition, {then, else?}
  branch,

  /// condition, body
  whileLoop,

  /// body, condition
  doLoop,

  /// `{initializer?, condition?, [updates]}, body`
  forLoop,

  /// {variable, iterable}, body
  forIn,
  awaitForIn,

  /// {modifiers, type?}, name
  loopVariable,

  /// `value, [switchMember]`
  switchStatement,

  /// `[label, caseHead and defaultHead], [statements]`
  switchMember,

  /// guarded or pattern
  caseHead,
  defaultHead,

  /// name
  label,

  /// name, statement
  labeled,

  /// expression?
  returning,

  /// name?
  breaking,
  continuing,
  rethrowing,

  /// expression
  yielding,
  yieldingAll,

  /// condition, message?
  asserting,

  /// `block, {finally?, [catchClause]}`
  tryStatement,

  /// {type?, exception?, stack trace?}, block
  catchClause,

  // Patterns.

  /// left, right
  orPattern,
  andPattern,

  /// expression
  equalPattern,
  notEqualPattern,
  lessPattern,
  greaterPattern,
  lessEqualPattern,
  greaterEqualPattern,

  /// pattern, type
  castPattern,

  /// pattern
  nullCheckPattern,
  nullAssertPattern,

  /// expression
  constantPattern,

  /// name: a constant or a variable
  namePattern,

  /// name, {modifiers, type?}
  variablePattern,

  /// `[type arguments]?, [patterns]`
  listPattern,

  /// pattern?
  restPattern,

  /// `[type arguments]?, [entryPattern]`
  mapPattern,

  /// key, pattern
  entryPattern,

  /// `[patterns and fieldPattern]`
  recordPattern,

  /// `type, [patterns and fieldPattern]`
  objectPattern,

  /// name, pattern
  fieldPattern,

  /// pattern, value?: without a value, the variables of a loop
  declareFinal,
  declareVar;

  /// Whether this sets its target to the value behind it, or to one made of
  /// both.
  bool get isAssignment =>
      index >= assign.index && index <= assignTruncatingDivide.index;

  /// Whether what a tree has as the start of this is only a part in its middle:
  /// the operator between two sides, or the name of what is declared.
  bool get isNamedInside =>
      index >= ifNull.index && index <= nullCascade.index ||
      index >= typeParameter.index && index <= alias.index;

  /// Whether this sets its target to one more or one less.
  bool get isIncrement =>
      index >= increment.index && index <= decrementAfter.index;

  /// Whether this is written where a type is needed.
  bool get isAnnotation =>
      index >= namedType.index && index <= recordType.index;

  /// Whether a value can be assigned to an expression of this kind.
  bool get isAssignable => switch (this) {
    name || property || nullProperty || element || nullElement => true,
    _ => false,
  };
}
