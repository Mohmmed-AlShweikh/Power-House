import 'dart:convert';

import 'package:crypto/crypto.dart';
import '../../services/contact_fields.dart';

String canonicalSubscriptionNumber(String input) =>
    normalizeDigits(input).trim().toUpperCase();

bool numericSubscriptionNumber(String input) =>
    RegExp(r'^[0-9]{1,80}$').hasMatch(canonicalSubscriptionNumber(input));

bool privateSubscriptionNumber(String input) {
  final code = canonicalSubscriptionNumber(input);
  if (!RegExp(r'^[A-Z0-9-]{16,80}$').hasMatch(code)) return false;
  final symbols = code.replaceAll('-', '');
  final distinct = symbols.split('').toSet().length;
  if (RegExp(r'^[0-9]+$').hasMatch(symbols)) {
    return symbols.length >= 20 && distinct >= 7;
  }
  if (RegExp(r'^[A-Z]+$').hasMatch(symbols)) {
    return symbols.length >= 18 && distinct >= 10;
  }
  return symbols.length >= 16 && distinct >= 10;
}

/// SHA-256 is an index key, not protection for short or public numbers.
String subscriptionIndexKey(String generatorId, String input) => sha256
    .convert(
      utf8.encode(
        jsonEncode([generatorId, canonicalSubscriptionNumber(input)]),
      ),
    )
    .toString();

String readerSafeSubscriptionNumber(String input) =>
    privateSubscriptionNumber(input) ? '' : input;
