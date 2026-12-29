import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:dartc/interop.dart';

@Export<Void Function()>()
void ask() => unawaited(_ask());

Future<void> _ask() async {
  final client = HttpClient();
  final request = await client.getUrl(Uri.https('example.com'));
  await (await request.close()).drain<void>();
  client.close();
}
