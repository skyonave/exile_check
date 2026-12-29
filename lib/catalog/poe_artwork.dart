import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:html/parser.dart' as html;

import '../market/price_check.dart';
import '../parser/item.dart';
import '../parser/lexicon.dart' show keyOf;
import 'artwork_store.dart';
import 'base_names.dart';
import 'sections.dart';

const _root = '/image/Art/2DItems/';
const _cdn = 'cdn.poe2db.tw';
typedef _Artwork = ({String base, String? unique, Uri url});
typedef _Section = List<_Artwork>;

// Equipment pages also list skills and crafting currencies.
bool _equipmentBase(_Artwork row) =>
    row.unique == null &&
    row.url.path.startsWith(_root) &&
    (!row.url.path.startsWith('${_root}Currency/') ||
        row.url.path.startsWith('${_root}Currency/PrecursorTablets/'));

String _normalize(String value) => keyOf(value.replaceAll(RegExp(r'\s+'), ' '));

bool _allowed(Uri url) =>
    url.scheme == 'https' &&
    url.host == _cdn &&
    url.userInfo.isEmpty &&
    url.port == 443 &&
    (url.path.startsWith(_root) ||
        url.path.toLowerCase().startsWith('/image/art/2dart/skillicons/')) &&
    url.path.endsWith('.webp');

Uri _iconUrl(String icon) => Uri.https(_cdn, '$_root$icon.webp');

_Section _decode(Object? data) {
  if (data is! List || data.isEmpty) throw const FormatException('Empty index');
  return data.map((row) {
    if (row case [String base, String? unique, String src]) {
      final url = Uri.parse(src);
      if (base.isNotEmpty && _allowed(url)) {
        return (base: base, unique: unique, url: url);
      }
    }
    throw const FormatException('Invalid artwork entry');
  }).toList();
}

// Keep the HTTP client and callbacks out of the isolate's closure.
Future<_Section> _parseAsync(String page) => Isolate.run(() => _parse(page));

_Section _parse(String page) {
  final entries = <_Artwork>[];
  for (final row
      in html
          .parse(page)
          .querySelectorAll('div.d-flex.border-top, table.filters tr')) {
    final gem =
        row.localName == 'tr' ||
        row.querySelector('a.gemitem img, a[class*="gem_"] img') != null;
    final image = row.querySelector(
      gem
          ? 'a[class*="gem_"] img, a.gemitem img'
          : 'a.whiteitem img, a.UniqueItem img, a.item_currency img',
    );
    if (image == null) continue;
    final url = ['data-src', 'src']
        .map((key) => image.attributes[key])
        .nonNulls
        .map(Uri.tryParse)
        .nonNulls
        .where(_allowed)
        .firstOrNull;
    if (url == null) continue;
    final label = gem
        ? row
              .querySelectorAll('a[class*="gem_"], a.gemitem')
              .where((a) => a.text.trim().isNotEmpty)
              .firstOrNull
        : row.querySelector(
            '.flex-grow-1 a.whiteitem, .flex-grow-1 a.UniqueItem, .flex-grow-1 a.item_currency',
          );
    if (label == null) continue;
    final unique = label.querySelector('.uniqueName')?.text;
    final base = label.querySelector('.uniqueTypeLine')?.text ?? label.text;
    if (base.trim().isEmpty ||
        (label.classes.contains('UniqueItem') && unique == null)) {
      continue;
    }
    entries.add((
      base: _normalize(base),
      unique: unique == null ? null : _normalize(unique),
      url: url,
    ));
  }
  return entries;
}

typedef ArtworkProgress = ({bool indexing, int done, int total, int failed});
typedef ArtworkResult = ({
  int available,
  int failedImages,
  int failedSections,
  bool stopped,
});

final class PoeArtwork {
  PoeArtwork({ArtworkStore? store})
    : _store = store ?? ArtworkStore.windows(),
      _pages = null,
      _images = null;
  PoeArtwork.withPages(
    this._pages, {
    ArtworkStore? store,
    Future<Uint8List> Function(Uri)? images,
  }) : _store = store,
       _images = images;

  final ArtworkStore? _store;
  final Future<String> Function(Uri)? _pages;
  final Future<Uint8List> Function(Uri)? _images;
  late final _client = ArtworkClient();
  final _pending = <Uri, Future<_Section>>{};
  final _known = <Uri, _Section>{};
  final _lastAttempt = <Uri, DateTime>{};
  bool _stopped = false;
  bool _running = false;

  Future<_Section> _download(Uri url) {
    return _pending.putIfAbsent(url, () async {
      try {
        _lastAttempt[url] = DateTime.now();
        final page = _pages == null
            ? utf8.decode(await _client.get(url, ArtworkStore.maxPageBytes))
            : await _pages(url);
        final rows = _pages == null ? await _parseAsync(page) : _parse(page);
        if (rows.isEmpty) throw const FormatException('No artwork');
        _known[url] = rows;
        await _store?.writeIndex(url, [
          for (final row in rows) [row.base, row.unique, row.url.toString()],
        ]);
        return rows;
      } finally {
        _pending.remove(url);
      }
    });
  }

  Future<_Section> _section(Uri url) async {
    if (_known[url] case final rows?) return rows;
    final local = await _store?.readIndex(url, _decode);
    if (local != null) return _known[url] ??= local;
    return _known[url] ?? await _download(url);
  }

  Future<Uri> _cache(Uri url) {
    if (!_allowed(url)) throw const FormatException('Invalid URL');
    return _store!.image(
      url,
      _images ?? (uri) => _client.get(uri, ArtworkStore.maxImageBytes),
    );
  }

  Future<Uri?> localIcon(PriceCheck check) async {
    final url = await resolve(check);
    if (url == null || _store == null) return url;
    try {
      return await _cache(url);
    } on FileSystemException {
      return url;
    } on Exception {
      return null;
    }
  }

  void cancel() => _stopped = true;
  void close() {
    cancel();
    _client.close();
  }

  /// Refresh name indexes first. Reuse healthy bundled or cached WebP files.
  Future<ArtworkResult> prefetch(
    Iterable<String> catalogIcons, {
    void Function(ArtworkProgress)? onProgress,
    void Function(Uri, Exception)? onError,
  }) async {
    if (_running || _store == null) {
      throw StateError('Artwork sync unavailable');
    }
    _running = true;
    _stopped = false;
    final icons = catalogIcons.map(_iconUrl).toSet();
    final pages = [
      for (final section in artworkCategories.keys)
        for (final locale in ['ru', 'us'])
          Uri.https('poe2db.tw', '/$locale/$section'),
    ];
    int failedSections = 0, failedImages = 0, available = 0;
    Future<void> process(List<Uri> work, bool indexing) async {
      int next = 0, done = 0, consecutiveErrors = 0;
      void report() => onProgress?.call((
        indexing: indexing,
        done: done,
        total: work.length,
        failed: failedImages + failedSections,
      ));
      report();
      Future<void> worker() async {
        while (!_stopped && next < work.length) {
          final url = work[next++];
          try {
            if (indexing) {
              final rows = await _download(url);
              icons.addAll(rows.map((r) => r.url));
            } else {
              await _cache(url);
              available++;
            }
            consecutiveErrors = 0;
          } on Exception catch (error) {
            onError?.call(url, error);
            if (indexing) {
              failedSections++;
              final cached =
                  _known[url] ?? await _store.readIndex(url, _decode);
              if (cached != null) icons.addAll(cached.map((r) => r.url));
            } else {
              failedImages++;
            }
            if (error is IOException && ++consecutiveErrors >= 6) {
              _stopped = true;
            }
          }
          done++;
          report();
        }
      }

      await Future.wait(List.generate(indexing ? 2 : 3, (_) => worker()));
    }

    try {
      await process(pages, true);
      if (!_stopped) await process(icons.toList(), false);
      return (
        available: available,
        failedImages: failedImages,
        failedSections: failedSections,
        stopped: _stopped,
      );
    } finally {
      _running = false;
    }
  }

  // Many currencies share a clipboard class but have separate DB pages.
  // Search local indexes only, never fan out HTTP requests on a miss.
  Future<String?> sectionFor(PriceCheck check) async {
    final fallback = itemSection(check.item.itemClass);
    if (_store == null ||
        !check.exchange ||
        check.match != null ||
        fallback != 'Stackable_Currency') {
      return fallback;
    }
    final name = _normalize(check.item.title);
    final locale = RegExp('[а-яё]').hasMatch(name) ? 'ru' : 'us';
    for (final section in [
      'Essence',
      'Omen',
      'Liquid_Emotions',
      'Catalysts',
      'Augment',
      'Map_Fragments',
      'Splinter',
    ]) {
      final uri = Uri.https('poe2db.tw', '/$locale/$section');
      final rows = _known[uri] ?? await _store.readIndex(uri, _decode);
      if (rows == null) continue;
      _known[uri] ??= rows;
      if (rows.any((r) => r.base == name && r.unique == null)) return section;
    }
    return fallback;
  }

  /// Only use a shared image for translation when both sides are unambiguous.
  Future<String?> englishName(PriceCheck check, {bool baseOnly = false}) async {
    if (check.unique case final variant?) {
      return baseOnly ? variant.base : variant.en;
    }
    final item = check.item;
    final unique = item.rarity == Rarity.unique;
    final direct = unique && !baseOnly
        ? check.match?.uniqueName
        : check.match?.baseName;
    if (direct != null) return direct;
    final name = unique && !baseOnly ? item.title : item.baseType ?? item.title;
    if (!RegExp('[а-яё]', caseSensitive: false).hasMatch(name)) return name;
    final section = await sectionFor(check);
    if (section == null) return null;
    try {
      final url = await resolve(check);
      if (url == null) return null;
      Future<String?> label(String locale) async {
        final entries = await _section(
          Uri.https('poe2db.tw', '/$locale/$section'),
        );
        return entries
            .where((r) => r.url == url && (r.unique != null) == unique)
            .map((r) => baseOnly ? r.base : r.unique ?? r.base)
            .toSet()
            .singleOrNull;
      }

      if (await label('ru') != _normalize(name)) return null;
      return await label('us');
    } on Exception {
      return null;
    }
  }

  // Trade can consult the class index even when the image was bundled.
  // Looking up a name must never download a PoE2DB page.
  Future<Set<String>> localBases(PoeItem item) async {
    final section = itemSection(item.itemClass);
    if (section == null) return const {};
    final locale = item.english ? 'us' : 'ru';
    final url = Uri.https('poe2db.tw', '/$locale/$section');
    final rows = _known[url] ?? await _store?.readIndex(url, _decode);
    if (rows == null) return const {};
    _known[url] ??= rows;
    return rows.where(_equipmentBase).map((row) => row.base).toSet();
  }

  Future<Uri?> resolve(PriceCheck check) async {
    if (check.unique case final variant?) return _iconUrl(variant.icon);
    final icon = check.uniqueFilter == null ? check.match?.icon : null;
    if (icon != null) return _iconUrl(icon);
    final item = check.item;
    final section = await sectionFor(check);
    if (section == null) return null;
    final base = _normalize(item.baseType ?? item.title);
    final title = _normalize(check.uniqueFilter ?? item.title);
    final locale = RegExp('[а-яё]', caseSensitive: false).hasMatch(base)
        ? 'ru'
        : 'us';
    final url = Uri.https('poe2db.tw', '/$locale/$section');
    final identified =
        item.rarity == Rarity.unique &&
        (check.uniqueFilter != null || !item.needsUniqueChoice);
    Uri? find(_Section rows, {bool allowBase = false}) {
      if (identified) {
        final uniques = rows.where((r) => r.unique == title && r.base == base);
        final exact = uniques.map((r) => r.url).toSet().singleOrNull;
        if (exact != null || !allowBase) return exact;
      }
      final bases = rows.where((r) => r.unique == null);
      final target =
          (item.rarity == Rarity.normal || item.baseType == null) &&
              !check.exchange
          ? matchBase(item, bases.where(_equipmentBase).map((r) => r.base)) ??
                base
          : base;
      return bases
          .where((r) => r.base == target)
          .map((r) => r.url)
          .toSet()
          .singleOrNull;
    }

    try {
      final rows = await _section(url);
      final match = find(rows, allowBase: check.uniqueFilter != null);
      if (match != null) return match;

      // A shipped or cached index can predate an item introduced in a patch.
      final last = _lastAttempt[url];
      if (_pending.containsKey(url) ||
          last == null ||
          DateTime.now().difference(last) >= const Duration(hours: 4)) {
        try {
          final fresh = find(await _download(url), allowBase: true);
          if (fresh != null) return fresh;
        } on Exception {
          // A network failure should not hide a known base icon.
        }
      }
      return find(rows, allowBase: true);
    } on Exception {
      return null;
    }
  }
}
