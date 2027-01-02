import 'dart:io';
import 'dart:isolate';

class AtlasStorage {
  const AtlasStorage(this.captures, this.index, this.overview, this.notes);
  final int captures, index, overview, notes;
  int get total => captures + index + overview + notes;

  static String format(int bytes, bool en) {
    final units = en
        ? ['B', 'KB', 'MB', 'GB', 'TB']
        : ['Б', 'КБ', 'МБ', 'ГБ', 'ТБ'];
    var value = bytes.toDouble(), i = 0;
    while (value >= 1024 && i < units.length - 1) {
      value /= 1024;
      i++;
    }
    final digits = value.toStringAsFixed(
      i == 0
          ? 0
          : value < 10
          ? 2
          : 1,
    );
    return '${en ? digits : digits.replaceAll(".", ",")} ${units[i]}';
  }

  // Count actual file lengths in this league only, without following
  // junctions. Keep directory traversal off the UI thread.
  static Future<AtlasStorage> read(Directory league) => Isolate.run(() {
    var images = 0, indices = 0, previews = 0, pins = 0;
    void visit(Directory folder, bool root) {
      for (final entry in folder.listSync(followLinks: false)) {
        final name = entry.absolute.path.split(Platform.pathSeparator).last;
        if (entry is Directory &&
            root &&
            RegExp(r'^part-\d+$').hasMatch(name)) {
          visit(entry, false);
        } else if (entry is File) {
          final size = entry.lengthSync();
          if (name == 'pins.json') {
            pins += size;
          } else if (name.endsWith('.png.atlas1') || name == 'pairs-v1.json') {
            indices += size;
          } else if (name.startsWith('overview-v1-') && name.endsWith('.png')) {
            previews += size;
          } else if (RegExp(r'^\d+_-?\d+_-?\d+\.png$').hasMatch(name)) {
            images += size;
          }
        }
      }
    }

    if (league.existsSync()) visit(league, true);
    return AtlasStorage(images, indices, previews, pins);
  });
}
