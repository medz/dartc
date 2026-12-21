import 'package:dartc_ir/lir.dart';
import 'package:dartc_runtime/dartc_runtime.dart';
import 'package:test/test.dart';

void main() {
  test('numeric services call only each other and read their own tables', () {
    final tables = <String>{};
    for (final MapEntry(key: name, value: service) in numericServices.entries) {
      final body = service.build();
      expect(body.declaration, name);
      expect(body.parameters, hasLength(service.arity));
      for (final op in body.indexDefinitions().values) {
        switch (op) {
          case DataAddress(:final symbol):
            tables.add(symbol);
          case CallDirect(:final target, :final collects):
            expect(numericServices[target]?.arity, op.arguments.length);
            expect(collects, isFalse);
          case CallAddress() || StoreWord():
            fail('Unexpected effect in ${body.declaration.name}');
          default:
            break;
        }
      }
    }
    expect(tables, unorderedEquals(numericTables.keys));
  });
}
