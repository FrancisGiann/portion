/// Validates retail GTINs without parsing them as integers.
bool validRetailCode(String code) {
  if (!RegExp(r'^(?:[0-9]{8}|[0-9]{12}|[0-9]{13})$').hasMatch(code)) {
    return false;
  }
  var sum = 0;
  for (var i = 0; i < code.length - 1; i++) {
    final weight = (code.length - 2 - i).isEven ? 3 : 1;
    sum += (code.codeUnitAt(i) - 48) * weight;
  }
  return (10 - sum % 10) % 10 == code.codeUnitAt(code.length - 1) - 48;
}

/// UPC-A and its zero-prefixed EAN-13 represent the same product.
String? canonicalRetailCode(String input) {
  final code = input.trim();
  if (!validRetailCode(code)) return null;
  return code.length == 12 ? '0$code' : code;
}

/// Expands an eight-digit UPC-E (including its number system and check digit).
String? expandUpce(String code) {
  if (!RegExp(r'^[01][0-9]{7}$').hasMatch(code)) return null;
  final digits = code.substring(1, 7);
  final body = switch (digits[5]) {
    '0' ||
    '1' ||
    '2' => '${digits.substring(0, 2)}${digits[5]}0000${digits.substring(2, 5)}',
    '3' => '${digits.substring(0, 3)}00000${digits.substring(3, 5)}',
    '4' => '${digits.substring(0, 4)}00000${digits[4]}',
    _ => '${digits.substring(0, 5)}0000${digits[5]}',
  };
  final expanded = '${code[0]}$body${code[7]}';
  return validRetailCode(expanded) ? expanded : null;
}

List<String> barcodeAliases(String canonical) => [
  canonical,
  if (canonical.length == 13 && canonical.startsWith('0'))
    canonical.substring(1),
];
