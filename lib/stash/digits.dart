import 'dart:math' as math;
import 'dart:typed_data';

// Stack digits in the PoE 2 UI at the reference height of 1152 px.
// Preserve ascenders (6, 8) and descenders (3, 4, 5, 7, 9).
const _rows = [
  '......... .... ....... ....... ......... ....... ...111.. ....... ...121.. .........',
  '......... .... ....... ....... ......... ....... ..33223. ....... .132232. .........',
  '.13233... .133 .2333.. .3323.. .....32.. .33333. .23..... 1333331 .32..13. ..2332...',
  '.3...33.. 1233 .3..23. 13..23. ....332.. .3..... .31..... ..1123. .32..13. .3..132..',
  '32....31. ..33 .....32 .....3. ...2232.. .3..... 23...... ....22. .332.31. 23...33..',
  '3.....33. ..23 .....31 ....32. ...3.32.. .3..... 3323331. ....3.. ..3331.. 32...23..',
  '3.....23. ..23 ....23. ...33.. ..2..32.. .1233.. 33...33. ...13.. ..1333.. 33...131.',
  '3.....23. ..23 ....3.. ....32. ..2..32.. ....33. 33...231 ...3... .22.233. 23...231.',
  '32....32. ..23 ...31.1 ..1..31 .2...32.. ....131 33....31 ..13... .3...131 .332233..',
  '33....31. ..23 ..22..1 .1...32 .33333331 .....31 23...13. ..31... 13....32 ..11.23..',
  '231..22.. ..23 .13.... .....31 .1111331. ..1.13. .31..23. ..3.... .31...3. .....33..',
  '.23332... ..23 .332332 ....33. .....32.. ....33. .23112.. .32.... .231.32. ....131..',
  '......... .... ....... ..133.. .....32.. ..133.. ...1.... .3..... ...11... 21.132...',
  '......... .... ....... 122.... .....21.. .221... ........ ....... ........ .2221....',
];
const _advance = [10, 6, 8, 8, 9, 8, 9, 8, 9, 9];
List<List<int>> _glyph(Iterable<String> rows) => [
  for (final row in rows)
    [0, for (final c in row.codeUnits) c == 46 ? 0 : (c - 48) * 85, 0],
];
final _glyphs = List.generate(
  10,
  (digit) => (digit, _glyph(_rows.map((row) => row.split(' ')[digit]))),
);

// At small scales the foot of a two fades into the background. Match both
// rasterisations so its curved top isn't mistaken for a seven.
final _smallGlyphs = [
  ..._glyphs,
  (
    2,
    _glyph(
      '....... ..121.. 133333. 21..133 .....33 .....33 .....32 '
              '....23. ...13.. ...3... ..3.... .332211 ....... .......'
          .split(' '),
    ),
  ),
];

// Input is a 56x18 luminance patch, starting at (-26,-26) from slot centre.
int? stackSize(
  Uint8List patch, {
  bool lowResolution = false,
  bool quad = false,
  bool wideStack = false,
  bool compact = false,
  bool fragments = false,
  bool brightArt = false,
  int tier = 1,
}) {
  final templates = fragments && lowResolution ? _smallGlyphs : _glyphs;
  final checkOutline = !quad && (!lowResolution || fragments || brightArt);
  var value = 0;
  var left = 4;
  var top = 2;
  for (var n = 0; n < (quad ? (wideStack ? 4 : 3) : 5); n++) {
    var score = 0.0, best = -1, x0 = 0, y0 = 0;
    // At fractional scales the first glyph can start flush with the patch.
    final minY = checkOutline && n == 0 ? 0 : math.max(0, top - 1);
    for (var d = n == 0 ? 1 : 0; d < templates.length; d++) {
      final mask = templates[d].$2;
      for (var x = left - 1; x <= left + 2; x++) {
        if (x + mask[0].length > 56) continue;
        for (var y = minY; y <= math.min(4, top + 1); y++) {
          var dot = 0, energy = 0, target = 0;
          for (var j = 0; j < mask.length; j++) {
            final row = mask[j];
            for (var i = 0; i < row.length; i++) {
              // The Roman tier is drawn over the bottom of the second digit.
              if (quad &&
                  tier > 1 &&
                  y + j >= 8 &&
                  x + i - 1 >= (tier == 2 ? 15 : 11)) {
                continue;
              }
              final a = row[i], b = patch[(y + j) * 56 + x + i - 1];
              dot += a * b;
              energy += b * b;
              target += a * a;
            }
          }
          if (target == 0) continue;
          final match =
              dot / math.sqrt(target * math.max(energy, target * .30));
          // A late start often matches only the right edge of a wider digit.
          final adjusted = match - (x == left + 2 ? 0.03 : 0);
          if (adjusted > score) {
            score = adjusted;
            best = d;
            x0 = x;
            y0 = y;
          }
        }
      }
    }
    if (best < 0) break;
    final (digit, glyph) = templates[best];
    // Bright facets can look like digits, but lack the dark text outline.
    var threshold = .66;
    if (checkOutline && score >= .54 && score < .80 && (n > 0 || compact)) {
      var ink = 0, background = 0, strokes = 0, blanks = 0;
      for (var j = 0; j < glyph.length; j++) {
        for (var i = 0; i < glyph[j].length; i++) {
          final pixel = patch[(y0 + j) * 56 + x0 + i - 1];
          if (glyph[j][i] == 0) {
            background += pixel;
            blanks++;
          } else if (glyph[j][i] >= 170) {
            ink += pixel;
            strokes++;
          }
        }
      }
      final contrast = (ink / strokes) / math.max(1, background / blanks);
      // A thin highlight may have a dark outline but be much dimmer
      // than the white stroke of a one.
      if (n > 0) {
        if (contrast < (digit == 1 || fragments ? 3 : 2.5)) break;
        if (digit == 1 &&
            (!lowResolution || brightArt) &&
            ink / strokes < (lowResolution ? 110 : 128)) {
          break;
        }
      }
      if (compact && n == 0 && !lowResolution && contrast >= 3.4) {
        threshold = .64;
      }
    }
    // At small scales an ambiguous trailing digit can change the total tenfold.
    if (lowResolution && score >= .54 && score < .66) return null;
    // Bright crystal facets can resemble a trailing eight on small sockets.
    if (compact && n > 0 && score < .77) {
      if (lowResolution && score >= .66) return null;
      break;
    }
    if (score < threshold) break;
    if (quad && n >= 2 && (tier > 1 || score < (wideStack ? .79 : .83))) break;
    if (quad && tier > 1 && n >= 1 && x0 >= 18) break;
    value = value * 10 + digit;
    left = x0 + _advance[digit];
    top = y0;
  }
  return value == 0 ? null : value;
}
