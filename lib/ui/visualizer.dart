import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show PointMode;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../engine/playback_engine.dart';
import '../platform/device.dart';
import '../store/app_store.dart';

const coverShapeNames = {CoverShape.circle: 'Round', CoverShape.cd: 'CD (spins)', CoverShape.rounded: 'Rounded rectangle'};

/// The moving picture behind each of the light styles (Settings → Song background → Style scene).
const visualizerScenes = {
  VisualizerStyle.flare: 'assets/backdrops/flare.webp',
  VisualizerStyle.drift: 'assets/backdrops/drift.webp',
  VisualizerStyle.bloom: 'assets/backdrops/bloom.webp',
  VisualizerStyle.echo: 'assets/backdrops/echo.webp',
};

const musicBackdropNames = {
  MusicBackdrop.glow: 'Style scene',
  MusicBackdrop.black: 'Blank (black, your accent colour)',
  MusicBackdrop.cover: 'Cover photo',
  MusicBackdrop.blurred: 'Blurred cover',
  MusicBackdrop.animated: 'Animated lights',
  MusicBackdrop.colours: 'Visualizer colours',
  MusicBackdrop.theme: 'App dark background',
  MusicBackdrop.none: 'None',
  MusicBackdrop.picture: 'My picture',
};

const visualizerNames = {
  VisualizerStyle.glow: 'Glow',
  VisualizerStyle.ember: 'Ember',
  VisualizerStyle.halo: 'Halo ring',
  VisualizerStyle.wave: 'Pulse wave',
  VisualizerStyle.bars: 'Liquid bars',
  VisualizerStyle.nebula: 'Nebula',
  VisualizerStyle.fluid: 'Fluid',
  VisualizerStyle.aurora: 'Aurora',
  VisualizerStyle.particles: 'Particles',
  VisualizerStyle.flare: 'Flare',
  VisualizerStyle.drift: 'Drift',
  VisualizerStyle.bloom: 'Bloom',
  VisualizerStyle.echo: 'Echo',
  VisualizerStyle.off: 'Off',
};

// Bright, deep, background, extra. Styles without their own palette follow the accent colour.
const _palettes = <VisualizerStyle, List<int>>{
  VisualizerStyle.glow: [0xFFC9FF3A, 0xFF3F7A10, 0xFF0A1404, 0xFF7DFF2E],
  VisualizerStyle.ember: [0xFFFFB020, 0xFFC8300A, 0xFF150303, 0xFFFFF2B0],
  VisualizerStyle.halo: [0xFFFF3AD0, 0xFF6A2CFF, 0xFF0A0618, 0xFFFFD6F6],
  VisualizerStyle.wave: [0xFF9FE8FF, 0xFF1B6A9A, 0xFF03090F, 0xFFE6FAFF],
  VisualizerStyle.bars: [0xFFFFFFFF, 0xFF6A5A8A, 0xFF0B0810, 0xFFFFFFFF],
  VisualizerStyle.nebula: [0xFFFF6A8A, 0xFF5A3CFF, 0xFF08050F, 0xFF3CC8FF],
  VisualizerStyle.flare: [0xFFFFAB62, 0xFFFF4854, 0xFF31150E, 0xFFFFDF84],
  VisualizerStyle.drift: [0xFF6DE8FF, 0xFF14EDB3, 0xFF062638, 0xFF487AFF],
  VisualizerStyle.bloom: [0xFFF6A3E6, 0xFF8272FF, 0xFF261335, 0xFFFF547C],
  VisualizerStyle.echo: [0xFFB3FA80, 0xFF20CFA5, 0xFF0B261F, 0xFFF7F984],
};

List<Color> visualizerColors(VisualizerStyle s, Color accent, {required bool useAccent}) {
  final p = _palettes[s];
  if (p != null && !useAccent) return [for (final c in p) Color(c)];
  final h = HSLColor.fromColor(accent);
  return [accent, h.withHue((h.hue + 35) % 360).toColor(), h.withLightness(0.06).toColor(), h.withHue((h.hue + 320) % 360).toColor()];
}

// Cover radius per style, as a share of the stage size.
const _artShare = {
  VisualizerStyle.glow: .17,
  VisualizerStyle.ember: .16,
  VisualizerStyle.halo: .165,
  VisualizerStyle.wave: .15,
  VisualizerStyle.bars: .15,
  VisualizerStyle.nebula: .17,
  VisualizerStyle.fluid: .17,
  VisualizerStyle.aurora: .19,
  VisualizerStyle.particles: .18,
  VisualizerStyle.flare: .17,
  VisualizerStyle.drift: .15,
  VisualizerStyle.bloom: .15,
  VisualizerStyle.echo: .15,
  VisualizerStyle.off: .26,
};

/// A full-screen stage that moves with the song's measured sound ([SpectrumData]): the background breathes on
/// the bass, light bursts behind the round cover, dust drifts, heavy beats nudge the picture, and the chosen
/// style's shape moves on springs. With no data (or paused) everything settles.
class Visualizer extends StatefulWidget {
  const Visualizer({
    super.key,
    required this.engine,
    required this.data,
    required this.style,
    required this.intensity,
    required this.colors,
    required this.background,
    required this.cover,
    this.centerY = 0.5,
    this.showCover = true,
    this.roundCover = true,
    this.dim = .4,
    this.light = false,
  });
  final PlaybackEngine engine;
  final SpectrumData? data;
  final VisualizerStyle style;
  final double intensity;
  final List<Color> colors;
  final Widget background;
  final Widget Function(double diameter) cover;
  final double centerY; // where the cover sits, as a share of the height
  final bool showCover;
  final double dim; // how much black goes over the background (0 for the light styles' own glow)
  final bool roundCover; // false: the glow behind the cover is a rounded square instead of a circle
  final bool light; // slower phones: 30 frames a second, no dust, still background, no moving cover shadow
  @override
  State<Visualizer> createState() => _VisualizerState();
}

class _VisualizerState extends State<Visualizer> with SingleTickerProviderStateMixin {
  static const _n = 32, _ring = 40, _pN = 140, _dustN = 40, _waveN = 81, _echoes = 6;
  final _target = List<double>.filled(_n, 0);
  final _level = List<double>.filled(_n, 0);
  final _frame = ValueNotifier(0);
  final _rnd = math.Random();
  late final Ticker _ticker;
  double _t = 0, _phase = 0, _bass = 0, _energy = 0, _bassAvg = 0, _sinceBeat = 0, _kick = 0;
  Offset _shake = Offset.zero;
  Duration _lastPos = Duration.zero, _lastTick = Duration.zero;
  DateTime _posAt = DateTime.now();

  // Stage geometry, set on layout.
  Offset _c = Offset.zero;
  double _u = 1, _artR = 1;

  // Spring ring / bars: position and velocity per point, and falling peak caps for bars.
  final _sp = Float32List(_ring), _sv = Float32List(_ring), _peak = Float32List(_ring);
  // Pulse wave echoes, newest first.
  final _wave = <Float32List>[];
  // Drifting dust: x, y (0–1), radius, speed.
  final _dx = Float32List(_dustN), _dy = Float32List(_dustN), _dr = Float32List(_dustN), _ds = Float32List(_dustN);
  // Particles style: sparks thrown out from the cover.
  final _pAngle = Float32List(_pN), _pDist = Float32List(_pN), _pSpeed = Float32List(_pN), _pSize = Float32List(_pN);
  final _pBand = Int8List(_pN);

  @override
  void initState() {
    super.initState();
    for (var i = 0; i < _dustN; i++) {
      _dx[i] = _rnd.nextDouble();
      _dy[i] = _rnd.nextDouble();
      _dr[i] = .5 + _rnd.nextDouble() * 2;
      _ds[i] = .2 + _rnd.nextDouble() * .5;
    }
    for (var i = 0; i < _pN; i++) {
      _spawn(i, _rnd.nextDouble() * 0.9);
    }
    _ticker = createTicker(_tick)..start(); // started here: a lazy field would never start
  }

  void _spawn(int i, [double extra = 0]) {
    _pAngle[i] = _rnd.nextDouble() * math.pi * 2;
    _pDist[i] = 0.58 + _rnd.nextDouble() * 0.08 + extra;
    _pSpeed[i] = 0.25 + _rnd.nextDouble() * 0.8;
    _pSize[i] = 1 + _rnd.nextDouble() * 2.5;
    _pBand[i] = _rnd.nextInt(_n);
  }

  double band(double x) {
    final f = x.clamp(0.0, 1.0) * (_n - 1);
    final i = f.floor(), r = f - i;
    return _level[i] + (_level[math.min(i + 1, _n - 1)] - _level[i]) * r;
  }

  double _springTarget(int i) => switch (widget.style) {
    VisualizerStyle.glow => band((i < _ring / 2 ? i / (_ring / 2) : (_ring - i) / (_ring / 2)) * .7),
    VisualizerStyle.ember => () {
      final a = (i / _ring * 4) % 1;
      return band(math.min(a, 1 - a) * 2 * .6) * (1 + .25 * math.sin(_t * 7 + i));
    }(),
    VisualizerStyle.bars => band((i / (_ring - 1) - .5).abs() * 2 * .9),
    _ => 0,
  };

  void _tick(Duration now) {
    if (widget.light && now - _lastTick < const Duration(milliseconds: 30)) return; // the music data is 30 a second anyway
    final dt = ((now - _lastTick).inMicroseconds / 1e6).clamp(0.0, 0.1);
    _lastTick = now;
    _t += dt;
    final k = dt * 60; // frames at 60 Hz, so motion is the same on 90/120 Hz screens
    final e = widget.engine;
    // The engine reports position a few times a second; estimate between reports for smooth motion.
    final p = e.position.value;
    if (p != _lastPos) {
      _lastPos = p;
      _posAt = DateTime.now();
    }
    final ahead = e.playing ? DateTime.now().difference(_posAt) * e.rate : Duration.zero;
    final est = p + (ahead > const Duration(milliseconds: 500) ? const Duration(milliseconds: 500) : ahead);
    final d = widget.data;
    if (d != null && e.playing && widget.style != VisualizerStyle.off) {
      d.at(est, _target);
    } else {
      _target.fillRange(0, _n, 0);
    }
    final rise = 1 - math.pow(1 - .35, k), fall = 1 - math.pow(1 - .08, k);
    var sum = 0.0;
    for (var i = 0; i < _n; i++) {
      final t = (_target[i] * widget.intensity).clamp(0.0, 1.2);
      _level[i] += (t - _level[i]) * (t > _level[i] ? rise : fall); // quick rise, soft fall
      sum += _level[i];
    }
    _energy = sum / _n;
    _bass = (_level[0] + _level[1] + _level[2]) / 3;
    _phase += dt * (0.25 + _energy * 1.6);

    // Beat: bass jumping above its recent average.
    _bassAvg += (_bass - _bassAvg) * math.min(1, dt * 2.5);
    _sinceBeat += dt;
    if (_bass > _bassAvg * 1.15 + .05 && _sinceBeat > .25) {
      _kick = 1;
      _sinceBeat = 0;
    }
    _kick *= math.pow(.9, k);
    _shake = _kick > .05 ? Offset(_rnd.nextDouble() - .5, _rnd.nextDouble() - .5) * _kick * 5 : Offset.zero;

    for (var i = 0; i < _dustN; i++) {
      _dy[i] -= _ds[i] * .0015 * (1 + _energy * 4) * k;
      _dx[i] += math.sin(_t + _ds[i] * 9) * .0006 * k;
      if (_dy[i] < -.05) {
        _dy[i] = 1.05;
        _dx[i] = _rnd.nextDouble();
      }
    }

    // Springs: pulled toward the music, tied to their neighbours, damped. Fluid, never snapping.
    for (var s = 0; s < k.round().clamp(1, 3); s++) {
      for (var i = 0; i < _ring; i++) {
        final l = _sp[(i - 1 + _ring) % _ring], r = _sp[(i + 1) % _ring];
        _sv[i] += (_springTarget(i) - _sp[i]) * .08 + (l + r - 2 * _sp[i]) * .05;
        _sv[i] *= .86;
        _sp[i] += _sv[i];
      }
    }
    for (var i = 0; i < _ring; i++) {
      _peak[i] = math.max(_peak[i] - .006 * k, math.max(0, _sp[i]));
    }

    switch (widget.style) {
      case VisualizerStyle.wave:
        final w = Float32List(_waveN);
        for (var i = 0; i < _waveN; i++) {
          final x = i / (_waveN - 1), f = (x - .5).abs() * 2;
          w[i] = band(f * .85) * .28 * math.pow(1 - f, .6) * math.sin(x * math.pi * 6 + _t * 3);
        }
        _wave.insert(0, w);
        if (_wave.length > _echoes) _wave.removeLast();
      case VisualizerStyle.particles:
        for (var i = 0; i < _pN; i++) {
          _pDist[i] += dt * _pSpeed[i] * (0.04 + _level[_pBand[i]] * 0.9 + _bass * 0.5);
          _pAngle[i] += dt * (i.isEven ? 0.12 : -0.12) * (0.4 + _energy * 2);
          if (_pDist[i] > 1.6) _spawn(i);
        }
      default:
        break;
    }
    _frame.value++;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final w = box.maxWidth, h = box.maxHeight;
      _u = math.min(w * 1.3, h * .6);
      _c = Offset(w / 2, h * widget.centerY);
      _artR = _u * _artShare[widget.style]!;
      final colors = widget.colors;
      return Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.hardEdge,
        children: [
          ValueListenableBuilder(
            valueListenable: _frame,
            builder: (_, _, child) => widget.light
                ? child!
                : Transform.translate(
                    offset: _shake,
                    child: Transform.scale(scale: 1.08 + _bass * .06, child: child),
                  ),
            child: RepaintBoundary(child: widget.background),
          ),
          if (widget.dim > 0) ColoredBox(color: Color.fromRGBO(0, 0, 0, widget.dim)),
          RepaintBoundary(child: CustomPaint(painter: _Painter(this, widget.style, colors, _frame, front: false))),
          if (widget.showCover)
            Positioned(
              left: _c.dx - _artR,
              top: _c.dy - _artR,
              width: _artR * 2,
              height: _artR * 2,
              child: ValueListenableBuilder(
                valueListenable: _frame,
                builder: (_, _, child) => Transform.scale(
                  scale: 1 + _bass * .05,
                  child: widget.light
                      ? child
                      : DecoratedBox(
                          decoration: BoxDecoration(
                            shape: widget.roundCover ? BoxShape.circle : BoxShape.rectangle,
                            borderRadius: widget.roundCover ? null : BorderRadius.circular(_artR * .44),
                            boxShadow: [BoxShadow(color: colors[0].withValues(alpha: .55), blurRadius: 18 + _bass * 30)],
                          ),
                          child: child,
                        ),
                ),
                child: RepaintBoundary(child: widget.cover(_artR * 2)),
              ),
            ),
          if (widget.style == VisualizerStyle.halo && widget.showCover)
            RepaintBoundary(
              child: IgnorePointer(child: CustomPaint(painter: _Painter(this, widget.style, colors, _frame, front: true))),
            ),
        ],
      );
    },
  );
}

class _Painter extends CustomPainter {
  _Painter(this.v, this.style, this.colors, Listenable repaint, {required this.front}) : super(repaint: repaint);
  final _VisualizerState v;
  final VisualizerStyle style;
  final List<Color> colors;
  final bool front; // the halo ring's near half, drawn over the cover

  static const _add = BlendMode.plus;

  Paint _glow(Color c, double blur) => Paint()
    ..color = c
    ..blendMode = _add
    ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur);

  Paint _stroke(Paint p, double width) => p
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round;

  Path _smoothClosed(List<Offset> pts) {
    Offset mid(Offset a, Offset b) => Offset((a.dx + b.dx) / 2, (a.dy + b.dy) / 2);
    final start = mid(pts.last, pts.first);
    final p = Path()..moveTo(start.dx, start.dy);
    for (var i = 0; i < pts.length; i++) {
      final m = mid(pts[i], pts[(i + 1) % pts.length]);
      p.quadraticBezierTo(pts[i].dx, pts[i].dy, m.dx, m.dy);
    }
    return p..close();
  }

  Path _smoothOpen(List<Offset> pts) {
    final p = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length - 1; i++) {
      final m = Offset((pts[i].dx + pts[i + 1].dx) / 2, (pts[i].dy + pts[i + 1].dy) / 2);
      p.quadraticBezierTo(pts[i].dx, pts[i].dy, m.dx, m.dy);
    }
    return p..lineTo(pts.last.dx, pts.last.dy);
  }

  /// The spring ring as a smooth closed shape around the cover.
  Path _blob(double r, double amp) {
    final n = v._sp.length;
    return _smoothClosed([
      for (var i = 0; i < n; i++)
        v._c + Offset(math.cos(i / n * 2 * math.pi - math.pi / 2), math.sin(i / n * 2 * math.pi - math.pi / 2)) * r * (1 + v._sp[i] * amp),
    ]);
  }

  void _haloArc(Canvas canvas, double from) {
    final r = v._artR / .9, s = 1 + v._bass * .1, u = v._u / 200;
    final open = .16 + .16 * (.5 + .5 * math.sin(v._t * .35)); // the rings tip open and closed, like a planet turning
    canvas.save();
    canvas.translate(v._c.dx, v._c.dy);
    canvas.rotate(-.3 + math.sin(v._t * .23) * .22);
    for (final (k, scale, w, alpha) in [(0, 1.0, 1.0, .9), (1, 1.14, .5, .55), (2, 1.28, .35, .35)]) {
      final rect = Rect.fromCenter(center: Offset.zero, width: r * 4 * s * scale, height: r * 4 * s * scale * open);
      final lw = (1.5 + v._bass * 7) * u * w;
      // Each ring is a run of arcs that travel round it, the rings turning in alternating directions and faster with the music.
      final period = math.pi / 9, dash = period * .62, off = (v._phase * (k.isEven ? 1 : -1.3) * .6) % period;
      final path = Path();
      for (var a = from - period + off; a < from + math.pi; a += period) {
        final st = math.max(a, from), en = math.min(a + dash, from + math.pi);
        if (en > st) path.addArc(rect, st, en - st);
      }
      canvas.drawPath(path, _stroke(_glow(colors[0].withValues(alpha: .6 * alpha), 4 * u), lw * 2.2));
      canvas.drawPath(path, _stroke(Paint()..color = colors[3].withValues(alpha: alpha), lw * .5));
    }
    canvas.restore();
  }

  /// The four light styles share one look: a diagonal gradient ink (deep, bright, glow), thin round-capped lines, no extra glow or dust.
  static const lite = {VisualizerStyle.flare, VisualizerStyle.drift, VisualizerStyle.bloom, VisualizerStyle.echo};

  double _b(int i) => v.band(i / 47); // 48 bands, bass to treble

  Shader _ink(Offset c, double u, [double alpha = 1]) => LinearGradient(
    colors: [
      colors[1].withValues(alpha: alpha),
      colors[0].withValues(alpha: alpha),
      colors[3].withValues(alpha: alpha),
    ],
    stops: const [0, .52, 1],
  ).createShader(Rect.fromPoints(c + Offset(-.45 * u, -.24 * u), c + Offset(.45 * u, .24 * u)));

  Paint _line(Shader s, double w) => Paint()
    ..shader = s
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..strokeWidth = w;

  /// Flare: rays burst from a ring round the cover, longer with the sound, a dot beyond every second tip.
  void _flare(Canvas canvas) {
    final c = v._c, u = v._u, t = v._t, r = v._artR * 1.12 + u * .027 * _b(1), rays = v.widget.light ? 96 : 144;
    final ink = _ink(c, u), path = Path(), dots = <Offset>[];
    for (var i = 0; i < rays; i++) {
      final a = 2 * math.pi * i / rays, dir = Offset(math.cos(a), math.sin(a)), ii = i * 144 ~/ rays;
      final vv = _b(((ii % 48) - 24).abs() * 2 % 48);
      final d = r + u * (.018 + .185 * vv * (.68 + .32 * math.sin(5 * a + t)));
      path
        ..moveTo(c.dx + dir.dx * r, c.dy + dir.dy * r)
        ..lineTo(c.dx + dir.dx * d, c.dy + dir.dy * d);
      if (i.isEven) dots.add(c + dir * (d + u * .035));
    }
    canvas.drawPath(path, _line(ink, math.max(1, u * .005)));
    canvas.drawPoints(PointMode.points, dots, _line(ink, 2.2));
    canvas.drawCircle(c, r - u * .021, _line(ink, 1.5));
  }

  /// Drift: fourteen ribbons of light flowing across the screen, each a little different, the front ones brighter.
  void _drift(Canvas canvas, Size size) {
    final c = v._c, u = v._u, t = v._t, bass = _b(1), mid = _b(17), n = v.widget.light ? 60 : 96;
    for (var j = 0; j < 14; j++) {
      final k = j / 13, path = Path();
      for (var i = 0; i <= n; i++) {
        final x = i / n, a = x * 2 * math.pi;
        final vv = math.sin(1.65 * a - t * 1.4 + k * 2.5) * (.13 + .12 * bass) + math.sin(3 * a + t - k * 1.8) * (.055 + .07 * mid);
        final y = c.dy + u * math.sin(math.pi * x) * (vv + .12 * (k - .5));
        i == 0 ? path.moveTo(0, y) : path.lineTo(x * size.width, y);
      }
      canvas.drawPath(path, _line(_ink(c, u, .32 + .68 * k), .7 + k));
    }
  }

  /// Bloom: twelve soft rings round the cover whose edges ripple and swell with the music.
  void _bloom(Canvas canvas) {
    final c = v._c, u = v._u, t = v._t, bass = _b(1), mid = _b(17), n = v.widget.light ? 80 : 120;
    for (var j = 0; j < 12; j++) {
      final k = j / 11, path = Path();
      for (var i = 0; i <= n; i++) {
        final a = 2 * math.pi * i / n;
        final r = u * (.19 + .123 * k + (.048 + .049 * bass) * math.sin(3 * a + t + k * 3) + (.025 + .035 * mid) * math.cos(5 * a - t * 1.3 - k));
        final p = c + Offset(r * math.cos(a), r * math.sin(a));
        i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(path..close(), _line(_ink(c, u, .4 + .6 * k), 1 + .65 * k));
    }
  }

  /// Echo: 48 bars mirrored about the middle, bass in the centre, each with a small cap above it.
  void _echo(Canvas canvas, Size size) {
    final c = v._c, u = v._u, pitch = size.width * .88 / 47, bars = Path(), caps = Path();
    for (var i = 0; i < 48; i++) {
      final x = size.width / 2 + (i - 23.5) * pitch, vv = _b((2 * i - 47).abs()), d = u * (.013 + .295 * vv * vv);
      bars
        ..moveTo(x, c.dy - d)
        ..lineTo(x, c.dy + d);
      caps.addRect(Rect.fromLTWH(x - pitch * .23, c.dy - d - pitch * .85, pitch * .46, 2));
    }
    canvas.drawPath(bars, _line(_ink(c, u), pitch * .56));
    canvas.drawPath(caps, Paint()..shader = _ink(c, u, .6));
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (front) return _haloArc(canvas, 0);
    if (style == VisualizerStyle.off) return;
    final c = v._c, u = v._u, ar = v._artR, b = v._bass, en = v._energy, px = u / 200;

    if (!lite.contains(style)) {
      // Light burst behind the cover.
      final br = u * (.45 + b * .5), a = .25 + b * .75;
      canvas.drawCircle(
        c,
        br,
        Paint()
          ..blendMode = _add
          ..shader = RadialGradient(
            colors: [
              colors[0].withValues(alpha: .8 * a),
              colors[0].withValues(alpha: .27 * a),
              colors[0].withValues(alpha: 0),
            ],
            stops: const [0, .35, 1],
          ).createShader(Rect.fromCircle(center: c, radius: br)),
      );
      // Drifting dust.
      final dust = Paint()..blendMode = _add;
      for (var i = 0; i < (v.widget.light ? 0 : _VisualizerState._dustN); i++) {
        dust.color = Colors.white.withValues(alpha: ((.15 + en * .35) * v._ds[i]).clamp(0.0, 1.0));
        canvas.drawCircle(Offset(v._dx[i] * size.width, v._dy[i] * size.height), v._dr[i] * (1 + b) * px * 1.2, dust);
      }
      // Vignette.
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = RadialGradient(
            center: Alignment(0, c.dy / size.height * 2 - 1),
            radius: .95,
            colors: const [Color(0x00000000), Color(0xB3000000)],
            stops: const [.45, 1],
          ).createShader(Offset.zero & size),
      );
    }

    switch (style) {
      case VisualizerStyle.glow:
        final r = ar * .98;
        canvas.drawPath(_blob(r * 1.14, .8), _glow(colors[1].withValues(alpha: .9), 16 * px));
        canvas.drawPath(_blob(r * 1.1, .7), _glow(colors[0].withValues(alpha: .85), 7 * px));
        canvas.drawPath(_blob(r * 1.04, .3), Paint()..color = Color.lerp(colors[2], Colors.black, .3)!);
        canvas.drawPath(_blob(r * 1.04, .3), _stroke(_glow(colors[3].withValues(alpha: .9), 2 * px), 1.5 * px));
      case VisualizerStyle.ember:
        final r = ar / .85;
        for (final (col, amp, blur, alpha) in [(colors[1], 1.3, 14.0, .75), (colors[0], .91, 6.0, .55), (colors[3], .52, 2.0, .45)]) {
          canvas.drawPath(_blob(r * 1.1, amp), _glow(col.withValues(alpha: alpha), blur * px));
        }
      case VisualizerStyle.halo:
        _haloArc(canvas, math.pi); // far half, behind the cover
      case VisualizerStyle.wave:
        for (final (j, w) in v._wave.indexed.toList().reversed) {
          for (final m in const [1.0, -1.0]) {
            final pts = [for (var i = 0; i < w.length; i++) Offset(i / (w.length - 1) * size.width, c.dy + w[i] * u * m)];
            final path = Path()..addPolygon(pts, false);
            final alpha = (1 - j / _VisualizerState._echoes) * .5;
            if (j == 0) canvas.drawPath(path, _stroke(_glow(colors[0].withValues(alpha: .7), 6 * px), 5 * px));
            canvas.drawPath(
              path,
              _stroke(
                Paint()
                  ..blendMode = _add
                  ..color = colors[j == 0 ? 3 : 0].withValues(alpha: j == 0 ? .95 : alpha),
                (j == 0 ? 2.2 : 1) * px,
              ),
            );
          }
        }
      case VisualizerStyle.bars:
        final n = v._sp.length, x0 = size.width * .06, bw = (size.width * .88) / n;
        final bar = Paint()..color = colors[0].withValues(alpha: .9);
        final cap = Paint()..color = colors[0].withValues(alpha: .7);
        for (var i = 0; i < n; i++) {
          final hh = 2 * px + math.max(0, v._sp[i]) * u * .4, x = x0 + i * bw;
          canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(x, c.dy - hh, x + bw * .6, c.dy + hh), Radius.circular(bw * .3)), bar);
          final ph = v._peak[i] * u * .4 + 6 * px;
          canvas.drawRect(Rect.fromLTWH(x, c.dy - ph - 1.5 * px, bw * .6, 1.5 * px), cap);
          canvas.drawRect(Rect.fromLTWH(x, c.dy + ph, bw * .6, 1.5 * px), cap);
        }
      case VisualizerStyle.nebula:
        final cols = [colors[0], colors[1], const Color(0xFFFFB36A), colors[3], colors[0]];
        for (var i = 0; i < 5; i++) {
          final ang = v._t * (.2 + i * .05) + i * 1.3;
          canvas.drawCircle(
            c + Offset(math.cos(ang) * size.width * .22, math.sin(ang * 1.2) * u * .22),
            u * (.22 + v.band(i / 5) * .3),
            _glow(cols[i].withValues(alpha: .28), 30 * px),
          );
        }
      case VisualizerStyle.fluid:
        // Three soft shapes that swell with the music and drift around the cover.
        final r = ar * 1.15;
        for (var k = 2; k >= 0; k--) {
          final pts = <Offset>[];
          const steps = 72;
          for (var s = 0; s < steps; s++) {
            final th = s / steps * 2 * math.pi;
            final fold = th <= math.pi ? th / math.pi : 2 - th / math.pi;
            final band = v.band(fold * 0.85 + k * 0.07);
            final wobble = math.sin(th * (3 + k) + v._phase * (1.2 + k * 0.5)) * (0.04 + b * 0.10);
            final rad = r * (1.08 + k * 0.16) * (1 + band * 0.55 + wobble);
            final ang = th + v._phase * 0.15 * (k + 1);
            pts.add(c + Offset(math.cos(ang), math.sin(ang)) * rad);
          }
          final path = _smoothClosed(pts);
          final col = [colors[0], colors[1], colors[3]][k];
          canvas.drawPath(path, _glow(col.withValues(alpha: 0.22 + en * 0.25), 18 * px));
          canvas.drawPath(path, Paint()..color = col.withValues(alpha: 0.18 + en * 0.2));
        }
      case VisualizerStyle.aurora:
        // Flowing curtains of light across the stage.
        for (var k = 0; k < 4; k++) {
          final pts = <Offset>[];
          const steps = 48;
          for (var s = 0; s <= steps; s++) {
            final x = s / steps;
            final amp = u * 0.09 * (0.35 + v.band((x + k * 0.21) % 1) * 1.5);
            final y =
                c.dy -
                u * .21 +
                k * u * .14 +
                math.sin(x * math.pi * (1.2 + k * 0.4) + v._phase * (0.6 + k * 0.25) + k) * amp +
                math.sin(x * math.pi * 3.1 - v._phase * 0.9 + k) * amp * 0.35;
            pts.add(Offset(x * size.width, y));
          }
          final path = _smoothOpen(pts);
          final col = [colors[0], colors[1], colors[3]][k % 3];
          canvas.drawPath(path, _stroke(_glow(col.withValues(alpha: 0.18 + en * 0.3), 28 * px), u * 0.07 * (0.6 + en)));
          canvas.drawPath(path, _stroke(Paint()..color = col.withValues(alpha: 0.35 + en * 0.4), 2 * px));
        }
      case VisualizerStyle.particles:
        // Sparks thrown outward from the cover: each rides one frequency band and speeds up with it.
        final half = ar / .58;
        final dot = Paint()..blendMode = _add;
        for (var i = 0; i < _VisualizerState._pN; i++) {
          final d = v._pDist[i], lv = v._level[v._pBand[i]];
          final fade = (1 - (d - 0.6)).clamp(0.0, 1.0);
          if (fade <= 0) continue;
          dot.color = Color.lerp(colors[0], colors[1], v._pBand[i] / 31)!.withValues(alpha: fade * (0.35 + lv * 0.65));
          canvas.drawCircle(c + Offset(math.cos(v._pAngle[i]), math.sin(v._pAngle[i])) * d * half, v._pSize[i] * (1 + lv * 1.4) * px, dot);
        }
      case VisualizerStyle.flare:
        _flare(canvas);
      case VisualizerStyle.drift:
        _drift(canvas, size);
      case VisualizerStyle.bloom:
        _bloom(canvas);
      case VisualizerStyle.echo:
        _echo(canvas, size);
      case VisualizerStyle.off:
        break;
    }
  }

  @override
  bool shouldRepaint(_Painter o) => o.style != style || o.colors[0] != colors[0] || o.front != front;
}
