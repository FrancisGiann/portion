import "models.dart";

// Normalized words support indexed prefix matching without SQLite extensions.
// The same normalization is used when indexing and querying.
String normalizeFoodSearch(String value) {
  const accents = {
    'áàâäãåā': 'a',
    'çćč': 'c',
    'éèêëē': 'e',
    'íìîïī': 'i',
    'ñń': 'n',
    'óòôöõō': 'o',
    'úùûüū': 'u',
    'ýÿ': 'y',
  };
  var result = value.toLowerCase();
  for (final entry in accents.entries) {
    for (final char in entry.key.split('')) {
      result = result.replaceAll(char, entry.value);
    }
  }
  return result.replaceAll(RegExp('[^a-z0-9]+'), ' ').trim();
}

Set<String> foodSearchTokens(String value) =>
    normalizeFoodSearch(value).split(' ').where((s) => s.isNotEmpty).toSet();

class FoodCursor {
  final int rank;
  final String sortKey, id;
  const FoodCursor(this.rank, this.sortKey, this.id);
}

class FoodPage {
  final List<Food> foods;
  final FoodCursor? next;
  const FoodPage(this.foods, this.next);
}
