import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_object/dartc_object.dart';

/// The independent ARM64 leaf for the signed comparison selected by the two
/// List types. Use the production Mach-O layout to compare the entire object.
void main(List<String> args) {
  final words = ByteData(12)
    ..setUint32(0, 0xeb01001f, Endian.little)
    ..setUint32(4, 0x9a9fa7e0, Endian.little)
    ..setUint32(8, 0xd65f03c0, Endian.little);
  final body = Fragment('exercise', words.buffer.asUint8List(), []);
  File(args.single)
      .writeAsBytesSync(writeMachoObject([body], {body.symbol: body.symbol}));
}
