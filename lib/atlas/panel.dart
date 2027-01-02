import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../screens/desktop.dart';
import '../screens/ui.dart';
import 'book.dart';
import 'overview.dart';
import 'storage.dart';
import 'projection.dart';
import 'session.dart';
import 'vision.dart';

const _gold = Color(0xffefca83),
    _mint = Color(0xff85dfc7),
    _ink = Color(0xffb7bfcc);
Offset _point(Pixel p) => Offset(p.x.toDouble(), p.y.toDouble());

// Use a single game camera over the registered ground. Overscan provides
// both pixels and hit-test space at the wider, far end of the frustum.
const _overscan = 1.5;
Matrix4 atlasCamera(Size size) => Matrix4.identity()
  ..translateByDouble(size.width / 2, size.height / 2, 0, 1)
  ..multiply(
    Matrix4.identity()..setEntry(
      3,
      1,
      -AtlasProjection.perspective * 720 * _overscan / size.height,
    ),
  )
  ..translateByDouble(-size.width / 2, -size.height / 2, 0, 1);

// Keep original crops on disk. Apply the same plane transform as the
// matcher to the GPU image, its last-view outline and the projected pins.
Widget _project(AtlasProjection p, Widget child) => Transform(
  transform: atlasTransform(p),
  child: child,
);

int? atlasCacheWidth(int width, double zoom) {
  if (zoom >= .5) return null;
  if (zoom >= .25) return width ~/ 2;
  if (zoom >= .125) return width ~/ 4;
  return width ~/ 8;
}

class AtlasPanel extends StatefulWidget {
  const AtlasPanel({
    super.key,
    required this.session,
    required this.onBack,
    required this.onClose,
    required this.onDrag,
    required this.onStart,
    required this.shortcut,
  });
  final AtlasSession session;
  final VoidCallback onBack, onClose, onDrag;
  final VoidCallback? onStart;
  final String shortcut;
  @override
  State<AtlasPanel> createState() => _AtlasPanelState();
}

class _AtlasPanelState extends State<AtlasPanel> {
  final _camera = TransformationController();
  final _masks = <(int, int), ui.Image>{};

  AtlasOverview? _overview;
  AtlasBook? _source;
  int _count = 0;
  void _updateOverview() {
    if (_source == book && _count == book.tiles.length) return;
    _overview?.dispose();
    _source = book;
    _count = book.tiles.length;
    _overview = null;
    if (_count < 40) return;
    final overview = _overview = AtlasOverview(book);
    overview.addListener(() {
      if (mounted) setState(() {});
    });
    unawaited(
      overview.prepare().then((_) {
        if (mounted && overview == _overview) {
          unawaited(widget.session.refreshStorage());
        }
      }),
    );
  }

  Widget _tile(AtlasTile tile, double scale) {
    final p = tile.projection;
    final image = Image.file(
      tile.file,
      fit: BoxFit.fill,
      cacheWidth: atlasCacheWidth(p.width, scale),
      gaplessPlayback: true,
      filterQuality: FilterQuality.low,
      errorBuilder: (_, _, _) =>
          const Center(child: Icon(Icons.broken_image_outlined)),
    );
    if (p.k == 0) return _project(p, image);
    final mask = _masks.putIfAbsent((p.width, p.height), () => atlasMask(p));
    return _project(
      p,
      ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (rect) => ui.ImageShader(
          mask,
          TileMode.clamp,
          TileMode.clamp,
          (Matrix4.identity()..scaleByDouble(
                rect.width / mask.width,
                rect.height / mask.height,
                1,
                1,
              ))
              .storage,
        ),
        child: image,
      ),
    );
  }

  AtlasBook get book => widget.session.book;
  int? selected;
  bool show = true, writing = false;
  Size size = Size.zero;
  Rect bounds = Rect.zero;

  @override
  void dispose() {
    _overview?.dispose();
    for (final mask in _masks.values) {
      mask.dispose();
    }
    _camera.dispose();
    super.dispose();
  }

  void focus(Offset point, double scale) {
    final z = scale.clamp(.001, 6.0);
    final target = (point - bounds.topLeft) * z;
    _camera.value = Matrix4.identity()
      ..translateByDouble(
        size.width / 2 - target.dx,
        size.height / 2 - target.dy,
        0,
        1,
      )
      ..scaleByDouble(z, z, z, 1);
  }

  void fit(Rect rect) {
    if (rect.isEmpty) return;
    focus(
      rect.center,
      math.min(size.width / rect.width, size.height / rect.height) *
          .80 /
          _overscan,
    );
  }

  void jump(int direction) {
    final lilies = book.lilies;
    if (lilies.isEmpty) return;
    final next =
        ((selected ?? (direction > 0 ? -1 : 0)) + direction) % lilies.length;
    setState(() {
      selected = next;
      show = true;
    });
    focus(_point(lilies[next]), 2);
  }

  Future<void> save(Future<void> Function() action) async {
    if (writing) return;
    setState(() => writing = true);
    try {
      await action();
      if (mounted) unawaited(widget.session.refreshStorage());
    } catch (_) {
      if (mounted) widget.session.failed = true;
    } finally {
      if (mounted) setState(() => writing = false);
    }
  }

  Future<void> edit(Offset screen) async {
    if (writing) return;
    final position = _camera.toScene(screen) + bounds.topLeft;
    final point = Pixel(position.dx.round(), position.dy.round());
    final old = book.pins
        .where(
          (p) =>
              (_point(p.point) - position).distance *
                  _camera.value.getMaxScaleOnAxis() <
              24,
        )
        .firstOrNull;
    if (old == null && !bounds.contains(position)) return;
    var name = old?.label ?? '';
    final answer = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.tr('Метка на карте', 'Map pin')),
        content: TextFormField(
          initialValue: name,
          onChanged: (s) => name = s,
          autofocus: true,
          maxLength: 48,
          onFieldSubmitted: (s) {
            if (s.trim().isNotEmpty) Navigator.pop(ctx, s.trim());
          },
        ),
        actions: [
          if (old != null)
            TextButton(
              onPressed: () => Navigator.pop(ctx, ''),
              child: Text(context.tr('Удалить', 'Delete')),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(context.tr('Отмена', 'Cancel')),
          ),
          FilledButton(
            onPressed: () {
              if (name.trim().isNotEmpty) Navigator.pop(ctx, name.trim());
            },
            child: Text(context.tr('Сохранить', 'Save')),
          ),
        ],
      ),
    );
    if (answer == null || !mounted) return;
    await save(
      () => book.setPins([
        ...book.pins.where((p) => p != old),
        if (answer.isNotEmpty) (point: old?.point ?? point, label: answer),
      ]),
    );
  }

  Future<void> reset() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.tr('Очистить область?', 'Clear area?')),
        content: Text(
          context.tr(
            'Удалить фрагменты и метки этой области в лиге «${book.league}»?',
            'Delete this area’s tiles and pins in ${book.league}?',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(context.tr('Отмена', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(context.tr('Удалить', 'Delete')),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      await save(() async {
        _overview?.dispose();
        _overview = null;
        _source = null;
        await widget.session.clearSection();
        bounds = Rect.zero;
        selected = null;
      });
    }
  }

  Widget map() {
    _updateOverview();
    final overview = _overview;
    final pieces = [
      for (final tile in book.tiles) (tile: tile, rect: tileRect(tile)),
    ];
    final area = pieces
        .map((p) => p.rect)
        .reduce((a, b) => a.expandToInclude(b));
    final marks = book.lilies;
    return LayoutBuilder(
      builder: (_, box) {
        final padded = box.biggest * _overscan;
        if (area != bounds || size != padded) {
          bounds = area;
          size = padded;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) setState(() => fit(area));
          });
          return const SizedBox.expand();
        }
        final camera = atlasCamera(size);
        final padding = (size.width - box.maxWidth) / 2;
        final vertical = (size.height - box.maxHeight) / 2;
        return Stack(
          children: [
            Positioned(
              left: -padding,
              right: -padding,
              top: -vertical,
              bottom: -vertical,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Transform(
                    transform: camera,
                    child: GestureDetector(
                      onSecondaryTapUp: (event) => edit(event.localPosition),
                      child: InteractiveViewer(
                        transformationController: _camera,
                        constrained: false,
                        boundaryMargin: const EdgeInsets.all(double.infinity),
                        minScale: .001,
                        maxScale: 6,
                        child: AnimatedBuilder(
                          animation: _camera,
                          builder: (_, _) {
                            final zoom = _camera.value.getMaxScaleOnAxis();
                            final topLeft =
                                _camera.toScene(Offset.zero) + area.topLeft;
                            final visible = (topLeft & (size / zoom)).inflate(
                              80 / zoom,
                            );
                            return SizedBox.fromSize(
                              size: area.size,
                              child: Stack(
                                children: [
                                  if (overview != null &&
                                      !overview.failed &&
                                      zoom < .125)
                                    for (final page in overview.pages) ...[
                                      if (page.ready &&
                                          page.rect.overlaps(visible))
                                        Positioned.fromRect(
                                          key: ValueKey(page.file.path),
                                          rect: page.rect.shift(-area.topLeft),
                                          child: Image.file(
                                            page.file,
                                            fit: BoxFit.fill,
                                            filterQuality: FilterQuality.low,
                                            gaplessPlayback: true,
                                            cacheWidth: zoom < .02
                                                ? 128
                                                : zoom < .05
                                                ? 256
                                                : null,
                                            errorBuilder: (_, _, _) {
                                              WidgetsBinding.instance
                                                  .addPostFrameCallback((_) {
                                                    if (mounted &&
                                                        overview == _overview &&
                                                        !overview.failed) {
                                                      setState(
                                                        () => overview.failed =
                                                            true,
                                                      );
                                                    }
                                                  });
                                              return const SizedBox.shrink();
                                            },
                                          ),
                                        ),
                                    ]
                                  else
                                    for (final tile in pieces)
                                      if (tile.rect.overlaps(visible))
                                        Positioned.fromRect(
                                          key: ValueKey(tile.tile.file.path),
                                          rect: tile.rect.shift(-area.topLeft),
                                          child: _tile(tile.tile, zoom),
                                        ),
                                  if (book.viewport case final view?)
                                    Positioned.fromRect(
                                      rect: view.shift(-area.topLeft),
                                      child: _project(
                                        book.viewProjection!,
                                        DecoratedBox(
                                          decoration: BoxDecoration(
                                            border: Border.all(
                                              color: _mint,
                                              width: 1.6,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                  IgnorePointer(
                    child: AnimatedBuilder(
                      animation: _camera,
                      builder: (_, _) {
                        final matrix = _camera.value;
                        Offset flat(Pixel p) => MatrixUtils.transformPoint(
                          matrix,
                          _point(p) - area.topLeft,
                        );
                        Offset at(Pixel p) =>
                            MatrixUtils.transformPoint(camera, flat(p));
                        bool visible(Pixel p) =>
                            (Offset.zero & size).contains(flat(p));
                        final radius = math.max(
                          4.0,
                          matrix.getMaxScaleOnAxis() * 12 + 2,
                        );
                        return Stack(
                          children: [
                            if (show)
                              for (final (i, p) in marks.indexed)
                                if (visible(p))
                                  Positioned(
                                    left: at(p).dx - radius,
                                    top: at(p).dy - radius,
                                    child: Container(
                                      width: 2 * radius,
                                      height: 2 * radius,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: selected == i
                                              ? Colors.white
                                              : _gold,
                                          width: radius < 10 ? 1.4 : 2.5,
                                        ),
                                        boxShadow: radius < 10
                                            ? null
                                            : const [
                                                BoxShadow(
                                                  color: Color(0xa6ec4936),
                                                  blurRadius: 9,
                                                  spreadRadius: 2,
                                                  blurStyle: BlurStyle.outer,
                                                ),
                                              ],
                                      ),
                                    ),
                                  ),
                            for (final pin in book.pins)
                              if (visible(pin.point))
                                Positioned(
                                  left: at(pin.point).dx - 9,
                                  top: at(pin.point).dy - 9,
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.place,
                                        color: _mint,
                                        size: 19,
                                      ),
                                      ColoredBox(
                                        color: const Color(0xe914171d),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          child: Text(
                                            pin.label,
                                            style: const TextStyle(
                                              color: _mint,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) {
      final session = widget.session;
      final t = context.tr;
      final count = book.lilies.length;
      final hasMap = book.tiles.isNotEmpty;
      final busy = writing || session.busy;
      final issue = session.failed || book.damaged
          ? t('Ошибка чтения или записи атласа', 'Could not read or save atlas')
          : session.status == AtlasResult.lost
          ? t(
              'Для новой области собери два соседних кадра с одинаковым масштабом.',
              'Capture two overlapping views at the same zoom to start a new area.',
            )
          : null;
      Widget button(
        IconData icon,
        String name,
        VoidCallback? action, [
        Color? color,
      ]) => DeskButton(
        Icon(
          icon,
          size: 19,
          color: action == null ? Colors.white24 : color ?? _ink,
        ),
        action,
        tip: name,
      );
      return Material(
        color: const Color(0xff11151a),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(7),
          side: const BorderSide(color: Color(0xff525966)),
        ),
        child: Column(
          children: [
            ColoredBox(
              color: const Color(0xff21262e),
              child: Row(
                children: [
                  button(
                    Icons.arrow_back,
                    t('Настройки', 'Settings'),
                    widget.onBack,
                  ),
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanStart: (_) => widget.onDrag(),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        child: Text(
                          ' ${t("АТЛАС", "ATLAS")}    ·    ${book.league}',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: _gold,
                            fontWeight: FontWeight.w700,
                            letterSpacing: .5,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (session.sections.length > 1)
                    TextButton.icon(
                      onPressed: busy
                          ? null
                          : () {
                              selected = null;
                              bounds = Rect.zero;
                              session.nextSection();
                            },
                      icon: const Icon(Icons.layers_outlined, size: 18),
                      label: Text(
                        '${t("Область", "Area")} ${session.sections.indexOf(book) + 1}/${session.sections.length}',
                      ),
                    ),
                  if (hasMap || book.damaged)
                    button(
                      Icons.delete_outline,
                      t('Очистить', 'Clear'),
                      busy ? null : reset,
                    ),
                  button(Icons.close, t('Закрыть', 'Close'), widget.onClose),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                children: [
                  FilledButton.icon(
                    onPressed: busy ? null : widget.onStart,
                    icon: const Icon(Icons.play_arrow, size: 18),
                    label: Text(
                      hasMap
                          ? t('Продолжить', 'Resume')
                          : t('Собрать карту', 'Start mapping'),
                    ),
                  ),
                  const Spacer(),
                  if (hasMap) ...[
                    button(
                      Icons.fit_screen,
                      t('Вся карта', 'Fit map'),
                      () => fit(bounds),
                    ),
                    if (MediaQuery.sizeOf(context).width > 490 &&
                        book.viewport != null)
                      button(
                        Icons.my_location,
                        t('Последний участок', 'Last view'),
                        () => fit(book.viewport!),
                        _mint,
                      ),
                    if (MediaQuery.sizeOf(context).width > 490)
                      button(
                        show ? Icons.visibility : Icons.visibility_off,
                        t('Подсветка лилий', 'Highlight lilies'),
                        () => setState(() => show = !show),
                      ),
                    button(
                      Icons.chevron_left,
                      t('Предыдущая лилия', 'Previous lily'),
                      count == 0 ? null : () => jump(-1),
                    ),
                    Text(
                      '${t("Лилии", "Lilies")}  ${selected == null ? "" : "${selected! + 1}/"}$count',
                      style: const TextStyle(
                        color: _gold,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    button(
                      Icons.chevron_right,
                      t('Следующая лилия', 'Next lily'),
                      count == 0 ? null : () => jump(1),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(
              child: ColoredBox(
                color: const Color(0xff0a0d11),
                child: session.loading
                    ? const Center(child: CircularProgressIndicator())
                    : hasMap
                    ? map()
                    : Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.map_outlined,
                                color: _gold,
                                size: 46,
                              ),
                              const SizedBox(height: 14),
                              Text(
                                t(
                                  'Открой «Позднюю игру» в PoE 2',
                                  'Open Endgame in PoE 2',
                                ),
                                style: const TextStyle(
                                  fontSize: 19,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                t(
                                  'Двигай карту на треть экрана за шаг.\nОстанавливайся до появления счётчика, не меняй масштаб.\n${widget.shortcut} — остановить сбор и посмотреть атлас.',
                                  'Pan a third of a screen per step.\nPause until the counter appears and keep the zoom fixed.\n${widget.shortcut} stops capture and opens your atlas.',
                                ),
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: _ink,
                                  height: 1.6,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
              ),
            ),
            SizedBox(
              height: 2,
              child: _overview != null && !_overview!.done && hasMap
                  ? LinearProgressIndicator(
                      value: _overview!.readyCount / _overview!.pages.length,
                      color: _mint,
                      backgroundColor: const Color(0xff21262e),
                      semanticsLabel: t('Сборка обзора', 'Preparing overview'),
                    )
                  : null,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      issue ??
                          (hasMap
                              ? t(
                                  'Колесо — масштаб   ·   ПКМ — метка   ·   Рамка — последний участок',
                                  'Wheel to zoom   ·   Right-click to pin   ·   Frame shows last view',
                                )
                              : t(
                                  'Фрагменты карты сохраняются только на этом компьютере',
                                  'Map tiles stay on this computer',
                                )),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: issue == null ? _ink : _gold,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  if (session.storage case final usage?) ...[
                    Tooltip(
                      message: [
                        t('Вся лига', 'Whole league'),
                        '${t("Снимки", "Captures")}  ${AtlasStorage.format(usage.captures, context.en)}',
                        '${t("Индекс", "Index")}  ${AtlasStorage.format(usage.index, context.en)}',
                        '${t("Кэш обзора", "Overview cache")}  ${AtlasStorage.format(usage.overview, context.en)}',
                        '${t("Метки", "Pins")}  ${AtlasStorage.format(usage.notes, context.en)}',
                      ].join('\n'),
                      child: Text(
                        '${t("На диске", "On disk")}  ${AtlasStorage.format(usage.total, context.en)}',
                        style: const TextStyle(color: _ink),
                      ),
                    ),
                    const SizedBox(width: 16),
                  ],
                  Text(
                    '${t("Фрагментов", "Tiles")}  ${book.tiles.length}',
                    style: const TextStyle(color: _mint),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
}
