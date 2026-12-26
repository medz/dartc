import 'package:petitparser/petitparser.dart';
import 'package:petitparser_examples/json.dart';
import 'package:petitparser_examples/lisp.dart' as lisp;
import 'package:petitparser_examples/prolog.dart' as prolog;
import 'package:petitparser_examples/smalltalk.dart';

Parser<num> _calculator() {
  final builder = ExpressionBuilder<num>();
  builder.primitive(
    (digit().plus() & (char('.') & digit().plus()).optional())
        .flatten()
        .trim()
        .map(num.parse),
  );
  builder.group()
    ..wrapper(char('(').trim(), char(')').trim(), (_, value, _) => value)
    ..prefix(char('-').trim(), (_, a) => -a);
  builder.group()
    ..left(char('*').trim(), (a, _, b) => a * b)
    ..left(char('/').trim(), (a, _, b) => a / b);
  builder.group()
    ..left(char('+').trim(), (a, _, b) => a + b)
    ..left(char('-').trim(), (a, _, b) => a - b);
  return builder.build().end();
}

void main() {
  final calculator = _calculator();
  num sum = 0;
  for (var i = 0; i < 20000; i++) {
    sum += calculator.parse('1 + $i * (3 - 4.5) / -(2 + $i)').value;
  }
  print(sum);
  final json = JsonDefinition().build();
  final text =
      '[${[for (var i = 0; i < 3000; i++) '{"a$i": [$i, -1.5e3, true, null, "x\\n\\u00e9"]}'].join(', ')}]';
  final value = json.parse(text).value;
  print(value.toString().length);
  print(json.parse('{"a": [1, 2}'));
  final environment = lisp.StandardEnvironment(lisp.NativeEnvironment());
  print(
    lisp.evalString(
      lisp.lispParser,
      environment,
      '(define (fib n) (if (<= n 1) 1 (+ (fib (- n 1)) (fib (- n 2))))) (fib 22)',
    ),
  );
  final database = prolog.Database.parse('''
    father(a, b). father(b, c). father(b, d). father(d, e).
    ancestor(X, Y) :- father(X, Y).
    ancestor(X, Y) :- father(X, Z), ancestor(Z, Y).
  ''');
  print(database.query(prolog.Term.parse('ancestor(a, X)')).join('; '));
  final smalltalk = SmalltalkParserDefinition().build();
  print(smalltalk.parse('foo: a ^ a bar: [ :x | x + 1 ]; baz'));
}
