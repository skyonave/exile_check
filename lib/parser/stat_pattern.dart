import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'lexicon.dart';

final rollPattern = RegExp(
  r'((?<!\d)[+-]?\d+(?:[.,]\d+)?)'
  r'(?:\(([+-]?\d+(?:[.,]\d+)?)(?:[-–]([+-]?\d+(?:[.,]\d+)?))?\))?',
);

final tradeLocalSuffix = RegExp(
  r'\s*\((?:Local|Локальное|местное|На предмете)\)$',
  caseSensitive: false,
);

/// Shared by the generator, clipboard and listing descriptions. Store only
/// fingerprints and slot positions. Trade IDs are always verified at search.
final _slot = RegExp(r'[+-]?#|[+-]?\d+(?:[.,]\d+)?');
final _space = RegExp(r'\s+');
String compactStat(String input) => keyOf(
  input,
).replaceFirst(tradeLocalSuffix, '').replaceAll(_space, ' ').trim();
String statKey(String input) {
  final shape = compactStat(input).replaceAll(_slot, '#');
  return base64Url.encode(
    sha256.convert(utf8.encode(shape)).bytes.sublist(0, 15),
  );
}

String clipboardKey(String text) => statKey(text.replaceAll(rollPattern, '#'));
String slotMask(String template) => _slot
    .allMatches(compactStat(template))
    .map((m) => m[0]!.contains('#') ? '1' : '0')
    .join();

/// Long descriptions used by the game when the Trade label omits the roll.
/// Each entry is keyed by the hash returned by the listing API.
const expandedDescriptions = {
  'implicit.stat_435806025': [
    'Удары этим оружием из засады накладывают оскверненную кровь при нанесении удара в размере #% от урона',
    'Ambushing Hits with this Weapon inflict Corrupted Blood on Hit equal to #% of Damage dealt',
  ],
};
