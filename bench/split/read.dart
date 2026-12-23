import 'dart:convert';

int keys() => (jsonDecode('{"a": 1, "b": [2, 3]}') as Map).length;
