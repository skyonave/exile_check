import '../parser/item.dart';
import '../parser/lexicon.dart';

/// Normal equipment may have display prefixes. Magic affixes can occur on
/// either side. Never guess between two unrelated names in the same title.
String? matchBase(PoeItem item, Iterable<String> names) {
  final title = ' ${keyOf(item.title)} ';
  final magic = item.rarity == Rarity.magic;
  final matches = <String>{};
  for (final name in names) {
    final key = keyOf(name);
    if (key.isEmpty) continue;
    final phrase = ' $key ';
    if (magic ? title.contains(phrase) : title.endsWith(phrase)) {
      matches.add(name);
    }
  }
  if (matches.length < 2) return matches.singleOrNull;
  final longest = matches.reduce((a, b) => a.length > b.length ? a : b);
  final full = ' ${keyOf(longest)} ';
  return matches.every(
        (name) =>
            name == longest ||
            (name.length < longest.length && full.contains(' ${keyOf(name)} ')),
      )
      ? longest
      : null;
}
