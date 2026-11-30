import 'dart:math';

final _random = Random.secure();
String newId() =>
    '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${_random.nextInt(0x7fffffff).toRadixString(36)}';
typedef Json = Map<String, dynamic>;
double number(dynamic v, [double fallback = 0]) =>
    v is num ? v.toDouble() : fallback;
