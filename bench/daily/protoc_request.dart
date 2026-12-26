import 'dart:io';

import 'package:protoc_plugin/src/gen/google/protobuf/compiler/plugin.pb.dart';
import 'package:protoc_plugin/src/gen/google/protobuf/descriptor.pb.dart';

void main() {
  final file = FileDescriptorProto(
    name: 'big.proto',
    package: 'big',
    syntax: 'proto3',
  );
  final types = [
    FieldDescriptorProto_Type.TYPE_INT32,
    FieldDescriptorProto_Type.TYPE_STRING,
    FieldDescriptorProto_Type.TYPE_DOUBLE,
    FieldDescriptorProto_Type.TYPE_BYTES,
    FieldDescriptorProto_Type.TYPE_BOOL,
  ];
  for (var i = 0; i < 400; i++) {
    final m = DescriptorProto(name: 'Message$i');
    for (var j = 1; j <= 12; j++) {
      m.field.add(
        FieldDescriptorProto(
          name: 'field_${j}_x',
          number: j,
          type: types[(i + j) % 5],
          label: j % 4 == 0
              ? FieldDescriptorProto_Label.LABEL_REPEATED
              : FieldDescriptorProto_Label.LABEL_OPTIONAL,
          jsonName: 'field${j}X',
        ),
      );
    }
    if (i > 0) {
      m.field.add(
        FieldDescriptorProto(
          name: 'prev',
          number: 99,
          type: FieldDescriptorProto_Type.TYPE_MESSAGE,
          typeName: '.big.Message${i - 1}',
          label: FieldDescriptorProto_Label.LABEL_OPTIONAL,
          jsonName: 'prev',
        ),
      );
    }
    file.messageType.add(m);
    file.enumType.add(
      EnumDescriptorProto(
        name: 'Kind$i',
        value: [
          for (var k = 0; k < 8; k++)
            EnumValueDescriptorProto(name: 'KIND${i}_V$k', number: k),
        ],
      ),
    );
  }
  stdout.add(
    CodeGeneratorRequest(
      fileToGenerate: ['big.proto'],
      protoFile: [file],
    ).writeToBuffer(),
  );
}
