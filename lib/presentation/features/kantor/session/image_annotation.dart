import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show kPrimaryButton, kTouchSlop;
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'attach_picker.dart';

Future<PickedAttachment?> editKantorImage(
  BuildContext context, {
  required String name,
  required Future<List<int>> Function() load,
  ImageProvider? image,
}) => Navigator.of(context).push<PickedAttachment>(
  MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => _ImageAnnotationPage(name: name, load: load, image: image),
  ),
);

/// Opens the editor from a full-screen viewer and returns to chat on save.
class ImageAnnotationAction extends StatelessWidget {
  const ImageAnnotationAction({
    super.key,
    required this.name,
    required this.load,
    required this.onAnnotated,
    this.image,
  });

  final String name;
  final Future<List<int>> Function() load;

  /// The picture the viewer already shows; the editor opens from the image
  /// cache instead of downloading it a second time.
  final ImageProvider? image;
  final ValueChanged<PickedAttachment> onAnnotated;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.all(8),
      child: Center(
        heightFactor: 1,
        child: OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.white,
            side: const BorderSide(color: Colors.white54),
          ),
          icon: const Icon(Icons.edit_outlined),
          label: const Text('Anotasi'),
          onPressed: () async {
            final result = await editKantorImage(
              context,
              name: name,
              load: load,
              image: image,
            );
            if (!context.mounted || result == null) return;
            Navigator.of(context).pop();
            onAnnotated(result);
          },
        ),
      ),
    ),
  );
}

enum _Tool {
  view('Lihat', Icons.pan_tool_alt_outlined),
  pen('Spidol', Icons.draw_outlined),
  circle('Lingkaran', Icons.circle_outlined),
  arrow('Panah', Icons.north_east_rounded),
  text('Teks', Icons.title_rounded);

  const _Tool(this.label, this.icon);
  final String label;
  final IconData icon;
}

const _colors = {
  'Merah': Color(0xffff3b30),
  'Jingga': Color(0xffff9500),
  'Kuning': Color(0xffffda32),
  'Hijau': Color(0xff32cd65),
  'Biru': Color(0xff00aaff),
  'Ungu': Color(0xffb67cff),
  'Putih': Colors.white,
  'Hitam': Colors.black,
};

class _Mark {
  _Mark(this.tool, this.color, this.size, this.start, this.text)
    : end = start,
      _tail = start,
      path = Path()..moveTo(start.dx, start.dy);

  final _Tool tool;
  final Color color;
  final double size;
  final Offset start;
  final String text;
  final Path path;
  Offset end;
  Offset _tail;
  bool moved = false;

  void move(Offset next) {
    if (tool == _Tool.text || next == end) return;
    if (tool == _Tool.pen) {
      // Midpoint smoothing: touch samples become curves, not a polyline.
      final mid = (end + next) / 2;
      path.quadraticBezierTo(end.dx, end.dy, mid.dx, mid.dy);
      _tail = mid;
    }
    end = next;
    moved = true;
  }

  void paint(Canvas canvas, Size bounds) {
    if (tool == _Tool.text) {
      final fontSize = math.min(size, bounds.height * .8);
      final pad = math.min(fontSize / 8, bounds.width / 4);
      final maxWidth = bounds.width - pad * 2;
      TextPainter label(Paint foreground) => TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: fontSize,
            foreground: foreground,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: maxWidth);

      final fill = label(Paint()..color = color);
      final outline = label(
        Paint()
          ..color = color == Colors.black ? Colors.white : Colors.black
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = math.max(1, fontSize / 12),
      );
      final at = Offset(
        start.dx.clamp(pad, math.max(pad, bounds.width - fill.width - pad)),
        (start.dy - fill.height / 2).clamp(
          0,
          math.max(0, bounds.height - fill.height),
        ),
      );
      outline.paint(canvas, at);
      fill.paint(canvas, at);
      outline.dispose();
      fill.dispose();
      return;
    }

    final brush = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = size
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (tool == _Tool.pen) {
      if (moved) {
        canvas
          ..drawPath(path, brush)
          ..drawLine(_tail, end, brush);
      } else {
        canvas.drawCircle(start, size / 2, Paint()..color = color);
      }
    } else if (moved && tool == _Tool.circle) {
      canvas.drawOval(Rect.fromPoints(start, end), brush);
    } else if (moved && tool == _Tool.arrow) {
      final delta = end - start;
      final angle = math.atan2(delta.dy, delta.dx);
      final head = math.min(delta.distance * .45, math.max(size * 4, 12.0));
      Offset wing(double a) => end - Offset.fromDirection(a, head);
      final left = wing(angle - .5), right = wing(angle + .5);
      canvas.drawLine(start, end, brush);
      canvas.drawPath(
        Path()
          ..moveTo(left.dx, left.dy)
          ..lineTo(end.dx, end.dy)
          ..lineTo(right.dx, right.dy),
        brush,
      );
    }
  }
}

/// Image-space marks, scaled to the on-screen image box. The finished marks
/// and the stroke in progress are separate layers, so a long session does not
/// repaint every old stroke on each touch sample.
class _MarkPainter extends CustomPainter {
  _MarkPainter(this.bounds, this.marks, Listenable repaint)
    : super(repaint: repaint);

  final Size bounds;
  final Iterable<_Mark> Function() marks;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..clipRect(Offset.zero & size)
      ..scale(size.width / bounds.width, size.height / bounds.height);
    for (final mark in marks()) {
      mark.paint(canvas, bounds);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MarkPainter oldDelegate) => true;
}

class _ImageAnnotationPage extends StatefulWidget {
  const _ImageAnnotationPage({
    required this.name,
    required this.load,
    this.image,
  });

  final String name;
  final Future<List<int>> Function() load;
  final ImageProvider? image;

  @override
  State<_ImageAnnotationPage> createState() => _ImageAnnotationPageState();
}

class _ImageAnnotationPageState extends State<_ImageAnnotationPage> {
  static const _maxScale = 8.0;

  final _marks = <_Mark>[];
  final _undone = <_Mark>[];
  // Repaint signals: finished marks, the stroke in progress, zoom and pan.
  final _marksTick = ValueNotifier(0);
  final _draftTick = ValueNotifier(0);
  final _viewTick = ValueNotifier(0);
  // Fingers on the stage, in stage coordinates.
  final _pointers = <int, Offset>{};
  ui.Image? _image;
  _Mark? _draft;
  int? _strokePointer;
  bool _loadFailed = false;
  bool _saving = false;
  // A two-finger gesture ran; ignore the leftover finger until all lift.
  bool _multi = false;
  double _travel = 0;
  Duration _lastTap = Duration.zero;
  Offset _lastTapAt = Offset.zero;
  var _tool = _Tool.pen;
  var _color = _colors.values.first;
  double _penSize = 5, _textSize = 26;
  // View transform: screen = scene * _scale + _shift.
  double _scale = 1;
  Offset _shift = Offset.zero;
  Size _stage = Size.zero;
  Rect _fitted = Rect.zero;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// The decoded picture of an already shown image, without a new download.
  Future<ui.Image?> _decoded(ImageProvider provider) {
    final done = Completer<ui.Image?>();
    final stream = provider.resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        if (!done.isCompleted) done.complete(info.image.clone());
        info.dispose();
        stream.removeListener(listener);
      },
      onError: (_, _) {
        if (!done.isCompleted) done.complete(null);
        stream.removeListener(listener);
      },
    );
    stream.addListener(listener);
    return done.future;
  }

  Future<void> _load() async {
    final shown = widget.image;
    if (shown != null) {
      final image = await _decoded(shown);
      if (!mounted) {
        image?.dispose();
        return;
      }
      if (image != null) {
        setState(() => _image = image);
        return;
      }
    }
    try {
      final data = await widget.load();
      if (!mounted) return;
      final buffer = await ui.ImmutableBuffer.fromUint8List(
        data is Uint8List ? data : Uint8List.fromList(data),
      );
      final codec = await ui.instantiateImageCodecWithSize(
        buffer,
        getTargetSize: (width, height) {
          // A full-size PNG export also needs an offscreen raster.
          const maxSide = 4096;
          if (math.max(width, height) <= maxSide) {
            return const ui.TargetImageSize();
          }
          return width >= height
              ? const ui.TargetImageSize(width: maxSide)
              : const ui.TargetImageSize(height: maxSide);
        },
      );
      try {
        final image = (await codec.getNextFrame()).image;
        if (mounted) {
          setState(() => _image = image);
        } else {
          image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  @override
  void dispose() {
    _marksTick.dispose();
    _draftTick.dispose();
    _viewTick.dispose();
    _image?.dispose();
    super.dispose();
  }

  Size get _bounds => Size(_image!.width.toDouble(), _image!.height.toDouble());

  void _dropDraft() {
    if (_draft == null && _strokePointer == null) return;
    _draft = null;
    _strokePointer = null;
    _draftTick.value++;
  }

  void _commit(_Mark mark) {
    setState(() {
      _marks.add(mark);
      _undone.clear();
    });
    _marksTick.value++;
  }

  void _step(List<_Mark> from, List<_Mark> to) {
    if (from.isEmpty || _saving) return;
    _dropDraft();
    setState(() => to.add(from.removeLast()));
    _marksTick.value++;
  }

  // ---- View -------------------------------------------------------------

  /// Scales by [factor] while the scene point under [from] moves to [to].
  void _zoom(double factor, Offset from, Offset to) {
    final scene = (from - _shift) / _scale;
    final next = (_scale * factor).clamp(1.0, _maxScale);
    final shift = to - scene * next;
    _scale = next;
    _shift = Offset(
      shift.dx.clamp(_stage.width * (1 - next), 0),
      shift.dy.clamp(_stage.height * (1 - next), 0),
    );
    _viewTick.value++;
  }

  void _resetView() {
    _scale = 1;
    _shift = Offset.zero;
    _viewTick.value++;
  }

  Offset _scene(Offset local) => (local - _shift) / _scale;

  bool _onImage(Offset local) => _fitted.contains(_scene(local));

  Offset _toImage(Offset local) {
    final at = _scene(local), bounds = _bounds;
    return Offset(
      ((at.dx - _fitted.left) / _fitted.width).clamp(0, 1) * bounds.width,
      ((at.dy - _fitted.top) / _fitted.height).clamp(0, 1) * bounds.height,
    );
  }

  /// Screen-sized strokes: a 5 px pen looks 5 px wide at any zoom.
  double get _markSize =>
      (_tool == _Tool.text ? _textSize : _penSize) *
      _bounds.width /
      _fitted.width /
      _scale;

  // ---- Pointers ---------------------------------------------------------

  void _down(PointerDownEvent event) {
    if (_saving) return;
    _pointers[event.pointer] = event.localPosition;
    if (_pointers.length > 1) {
      // A second finger always means zoom/pan; the half-drawn stroke of the
      // first finger is not a mark.
      _dropDraft();
      _multi = true;
      return;
    }
    _multi = false;
    _travel = 0;
    if (_tool == _Tool.view || _tool == _Tool.text) return;
    if ((event.buttons & kPrimaryButton) == 0 ||
        !_onImage(event.localPosition)) {
      return;
    }
    _strokePointer = event.pointer;
    _draft = _Mark(_tool, _color, _markSize, _toImage(event.localPosition), '');
    _draftTick.value++;
  }

  void _move(PointerMoveEvent event) {
    final prev = _pointers[event.pointer];
    if (prev == null) return;
    final now = event.localPosition;
    _pointers[event.pointer] = now;
    if (_pointers.length > 1) {
      final other = _pointers.entries
          .firstWhere((e) => e.key != event.pointer)
          .value;
      final before = (prev - other).distance, after = (now - other).distance;
      _zoom(
        before > 0 && after > 0 ? after / before : 1,
        (prev + other) / 2,
        (now + other) / 2,
      );
      return;
    }
    if (_multi) return;
    _travel += (now - prev).distance;
    if (_tool == _Tool.view) {
      if (_scale > 1) _zoom(1, prev, now);
    } else if (event.pointer == _strokePointer) {
      _draft?.move(_toImage(now));
      _draftTick.value++;
    }
  }

  void _up(PointerUpEvent event) {
    if (_pointers.remove(event.pointer) == null || _multi) return;
    final at = event.localPosition;
    final tap = _travel < kTouchSlop;
    if (_tool == _Tool.view) {
      if (!tap) return;
      final again =
          event.timeStamp - _lastTap < const Duration(milliseconds: 300) &&
          (at - _lastTapAt).distance < 48;
      _lastTap = again ? Duration.zero : event.timeStamp;
      _lastTapAt = at;
      if (!again) return;
      if (_scale > 1.05) {
        _resetView();
      } else {
        _zoom(2.5, at, at);
      }
      return;
    }
    if (_tool == _Tool.text) {
      if (tap && _onImage(at)) _placeText(_toImage(at), _markSize);
      return;
    }
    final mark = _draft;
    if (event.pointer != _strokePointer || mark == null) return;
    mark.move(_toImage(at));
    _dropDraft();
    if (mark.moved || mark.tool == _Tool.pen) _commit(mark);
  }

  void _cancel(PointerCancelEvent event) {
    _pointers.remove(event.pointer);
    if (event.pointer == _strokePointer) _dropDraft();
  }

  Future<void> _placeText(Offset at, double size) async {
    final color = _color;
    final text = await showDialog<String>(
      context: context,
      builder: (_) => const _TextDialog(),
    );
    if (!mounted || text == null || text.trim().isEmpty) return;
    _commit(_Mark(_Tool.text, color, size, at, text.trim()));
  }

  // ---- Export -----------------------------------------------------------

  Future<void> _save() async {
    final image = _image;
    if (image == null || _marks.isEmpty || _saving) return;
    _dropDraft();
    setState(() => _saving = true);
    final recorder = ui.PictureRecorder();
    final bounds = _bounds;
    // A full-size PNG export needs an offscreen raster; cap its longest side.
    final ratio = math.min(1.0, 4096 / bounds.longestSide);
    final width = math.max(1, (image.width * ratio).round());
    final height = math.max(1, (image.height * ratio).round());
    final canvas = Canvas(recorder)
      ..scale(width / bounds.width, height / bounds.height)
      ..drawImage(
        image,
        Offset.zero,
        Paint()..filterQuality = FilterQuality.medium,
      );
    for (final mark in _marks) {
      mark.paint(canvas, bounds);
    }
    final picture = recorder.endRecording();
    try {
      final output = await picture.toImage(width, height);
      ByteData? data;
      try {
        data = await output.toByteData(format: ui.ImageByteFormat.png);
      } finally {
        output.dispose();
      }
      if (!mounted) return;
      if (data == null) throw StateError('PNG kosong');
      final directory = await getTemporaryDirectory();
      if (!mounted) return;
      final file = File(
        p.join(
          directory.path,
          'kantor_anotasi_${DateTime.now().microsecondsSinceEpoch}.png',
        ),
      );
      await file.writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) {
        await file.delete();
        return;
      }
      final stem = p
          .basenameWithoutExtension(widget.name)
          .replaceFirst(RegExp(r'-anotasi$'), '');
      Navigator.of(context).pop(
        PickedAttachment(
          file,
          '${stem.isEmpty ? 'gambar' : stem}-anotasi.png',
          'image/png',
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Gambar beranotasi gagal disiapkan.')),
        );
      }
    } finally {
      picture.dispose();
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _confirmDiscard() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Buang coretan?'),
        content: const Text('Anotasi di gambar ini belum ditambahkan ke chat.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Lanjut mengedit'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Buang'),
          ),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.of(context).pop();
  }

  // ---- Widgets ----------------------------------------------------------

  Widget _stageView(ui.Image image) => LayoutBuilder(
    builder: (context, constraints) {
      final bounds = _bounds;
      final stage = constraints.biggest;
      final size = applyBoxFit(BoxFit.contain, bounds, stage).destination;
      if (stage != _stage) {
        // Rotating or unfolding changes the box; start again from "fit".
        _scale = 1;
        _shift = Offset.zero;
        _draft = null;
        _strokePointer = null;
      }
      _stage = stage;
      _fitted =
          Offset(
            (stage.width - size.width) / 2,
            (stage.height - size.height) / 2,
          ) &
          size;
      return Stack(
        children: [
          Positioned.fill(
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: _down,
              onPointerMove: _move,
              onPointerUp: _up,
              onPointerCancel: _cancel,
              child: ClipRect(
                child: ListenableBuilder(
                  listenable: _viewTick,
                  builder: (context, child) => Transform(
                    transform: Matrix4.identity()
                      ..translateByDouble(_shift.dx, _shift.dy, 0, 1)
                      ..scaleByDouble(_scale, _scale, 1, 1),
                    filterQuality: FilterQuality.medium,
                    child: child,
                  ),
                  child: Center(
                    child: SizedBox.fromSize(
                      key: const ValueKey('annotation-canvas'),
                      size: size,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          RawImage(image: image, fit: BoxFit.fill),
                          RepaintBoundary(
                            child: CustomPaint(
                              painter: _MarkPainter(
                                bounds,
                                () => _marks,
                                _marksTick,
                              ),
                            ),
                          ),
                          RepaintBoundary(
                            child: CustomPaint(
                              painter: _MarkPainter(bounds, () {
                                final draft = _draft;
                                return [?draft];
                              }, _draftTick),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: 8,
            right: 8,
            child: ListenableBuilder(
              listenable: _viewTick,
              builder: (context, _) => _scale < 1.01
                  ? const SizedBox.shrink()
                  : FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        backgroundColor: Colors.black87,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: _resetView,
                      icon: const Icon(Icons.fit_screen_outlined, size: 18),
                      label: Text('${(_scale * 100).round()}%'),
                    ),
            ),
          ),
        ],
      );
    },
  );

  Widget _toolButton(_Tool tool, ColorScheme scheme) {
    final selected = _tool == tool;
    final color = selected
        ? scheme.onPrimaryContainer
        : scheme.onSurfaceVariant;
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: _saving
              ? null
              : () {
                  _dropDraft();
                  setState(() => _tool = tool);
                },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: const EdgeInsets.symmetric(vertical: 6),
            decoration: BoxDecoration(
              color: selected ? scheme.primaryContainer : null,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(tool.icon, size: 22, color: color),
                const SizedBox(height: 2),
                Text(
                  tool.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _swatches(ColorScheme scheme) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final entry in _colors.entries)
          Tooltip(
            message: entry.key,
            child: Semantics(
              button: true,
              selected: _color == entry.value,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _saving
                    ? null
                    : () => setState(() => _color = entry.value),
                child: Container(
                  width: 38,
                  height: 38,
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      width: 2.5,
                      color: _color == entry.value
                          ? scheme.primary
                          : Colors.transparent,
                    ),
                  ),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: entry.value,
                      border: Border.all(color: scheme.outlineVariant),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _sizeSlider() {
    final text = _tool == _Tool.text;
    final size = text ? _textSize : _penSize;
    return Row(
      children: [
        SizedBox(
          width: 30,
          height: 30,
          child: Center(
            child: text
                ? const Icon(Icons.format_size_rounded, size: 20)
                : Container(
                    width: size,
                    height: size,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _color,
                      border: Border.all(color: Colors.black26, width: .5),
                    ),
                  ),
          ),
        ),
        Expanded(
          child: Slider(
            semanticFormatterCallback: (n) => 'Ukuran ${n.round()}',
            min: text ? 14 : 2,
            max: text ? 64 : 24,
            value: size,
            onChanged: _saving
                ? null
                : (n) => setState(() {
                    if (text) {
                      _textSize = n;
                    } else {
                      _penSize = n;
                    }
                  }),
          ),
        ),
        SizedBox(width: 26, child: Text('${size.round()}')),
      ],
    );
  }

  Widget _panel(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hint = switch (_tool) {
      _Tool.view => 'Seret untuk geser · cubit untuk zoom · ketuk 2× perbesar',
      _Tool.text => 'Ketuk gambar di tempat teks mau ditaruh',
      _ => 'Satu jari menggambar · dua jari untuk zoom dan geser',
    };
    return Material(
      color: scheme.surface,
      child: SafeArea(
        top: false,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 520;
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        hint,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 4),
                      if (_tool != _Tool.view)
                        if (wide)
                          Row(
                            children: [
                              _swatches(scheme),
                              const SizedBox(width: 8),
                              Expanded(child: _sizeSlider()),
                            ],
                          )
                        else ...[
                          _swatches(scheme),
                          _sizeSlider(),
                        ],
                      Row(
                        children: [
                          for (final tool in _Tool.values)
                            _toolButton(tool, scheme),
                        ],
                      ),
                      const SizedBox(height: 6),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: _saving || _marks.isEmpty ? null : _save,
                          child: Text(
                            _saving
                                ? 'Menyiapkan gambar…'
                                : 'Tambahkan ke chat',
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    return PopScope(
      canPop: _marks.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_saving) _confirmDiscard();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          title: const Text('Anotasi'),
          actions: [
            IconButton(
              tooltip: 'Urungkan',
              onPressed: _saving || _marks.isEmpty
                  ? null
                  : () => _step(_marks, _undone),
              icon: const Icon(Icons.undo_rounded),
            ),
            IconButton(
              tooltip: 'Ulangi',
              onPressed: _saving || _undone.isEmpty
                  ? null
                  : () => _step(_undone, _marks),
              icon: const Icon(Icons.redo_rounded),
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: image == null
            ? Center(
                child: _loadFailed
                    ? const Text(
                        'Gambar tidak bisa dimuat.',
                        style: TextStyle(color: Colors.white),
                      )
                    : const CircularProgressIndicator(),
              )
            : Column(
                children: [
                  Expanded(child: _stageView(image)),
                  _panel(context),
                ],
              ),
      ),
    );
  }
}

class _TextDialog extends StatefulWidget {
  const _TextDialog();

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Teks di gambar'),
    content: TextField(
      controller: _text,
      autofocus: true,
      maxLength: 160,
      textCapitalization: TextCapitalization.sentences,
      textInputAction: TextInputAction.done,
      onSubmitted: (value) => Navigator.of(context).pop(value),
      decoration: const InputDecoration(
        hintText: 'Tulis teksnya',
        counterText: '',
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Batal'),
      ),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(_text.text),
        child: const Text('Pasang'),
      ),
    ],
  );
}
