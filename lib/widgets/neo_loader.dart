import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Премиальный прелоадер «neo.»: ручка плавно, с замедлением на концах
/// штрихов, прописывает строчное «neo.» серебристо-белыми чернилами.
/// Когда надпись готова, по ней проходит мягкий блик, затем она замирает
/// и растворяется перед повтором. Рисуется на [CustomPaint], без внешних
/// ассетов и шрифтов.
class NeoLoader extends StatefulWidget {
  const NeoLoader({
    super.key,
    this.height = 132,
    this.caption = 'загрузка',
  });

  /// Высота блока; ширина считается как 2.3 × высота.
  final double height;

  /// Подпись под надписью; `null` или пустая строка — не показывать.
  final String? caption;

  @override
  State<NeoLoader> createState() => _NeoLoaderState();
}

class _NeoLoaderState extends State<NeoLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3400),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Загрузка',
      child: ExcludeSemantics(
        child: RepaintBoundary(
          child: SizedBox(
            width: widget.height * 2.3,
            height: widget.height,
            child: CustomPaint(
              painter: _NeoPenPainter(
                animation: _controller,
                caption: widget.caption,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NeoPenPainter extends CustomPainter {
  _NeoPenPainter({required this.animation, required this.caption})
      : super(repaint: animation);

  final Animation<double> animation;
  final String? caption;

  static const _cyan = Color(0xFF27E8FF);
  static const _white = Color(0xFFFFFFFF);
  static const _ink = Color(0xFFF5F7FA);
  static const _silver = Color(0xFFCBD3E1);
  static const _silverDeep = Color(0xFFA3AEC4);

  /// Доля цикла, за которую рука дописывает «neo.» (2.0 с из 3.4 с).
  static const _writeEnd = 0.589;

  /// Доля цикла, когда по готовой надписи проходит блик.
  static const _sheenStart = 0.615;
  static const _sheenEnd = 0.79;

  /// Доля цикла, до которой готовая надпись держится на экране.
  static const _holdEnd = 0.86;

  /// Длительности штрихов и переносов пера внутри фазы письма:
  /// «n», перенос, «e», перенос, «o», перенос, точка. Сумма = 1.
  static const _segments = <double>[
    0.390, 0.040, 0.225, 0.040, 0.225, 0.040, 0.040,
  ];

  static double _easeInOutCubic(double u) => u < 0.5
      ? 4.0 * u * u * u
      : 1.0 - math.pow(-2.0 * u + 2.0, 3).toDouble() / 2.0;

  static double _smoothstep(double u) => u * u * (3.0 - 2.0 * u);

  static TextPainter _layout(String text, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    return painter;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final h = size.height;
    final t = animation.value.clamp(0.0, 1.0);
    final fade = t <= _holdEnd
        ? 1.0
        : (1.0 - (t - _holdEnd) / (1.0 - _holdEnd)).clamp(0.0, 1.0);
    if (fade <= 0) return;

    // Логическая сетка букв: x 9..85, x-height 23, база 48, точка (83.7, 47).
    final scale = h / 47.0;
    final originX = size.width / 2 - 47.0 * scale;
    final originY = h * 0.40 - 35.5 * scale;

    Offset pt(double x, double y) =>
        Offset(originX + x * scale, originY + y * scale);
    void move(Path p, double x, double y) {
      final o = pt(x, y);
      p.moveTo(o.dx, o.dy);
    }

    void cubic(Path p, double x1, double y1, double x2, double y2, double x3,
        double y3) {
      final a = pt(x1, y1);
      final b = pt(x2, y2);
      final c = pt(x3, y3);
      p.cubicTo(a.dx, a.dy, b.dx, b.dy, c.dx, c.dy);
    }

    void line(Path p, double x, double y) {
      final o = pt(x, y);
      p.lineTo(o.dx, o.dy);
    }

    // Четыре плавных штриха: «n» одной линией (снизу вверх и дужкой
    // вниз), «e», «o» и точка. Все буквы стоят на одной базовой линии,
    // а круглые «e» и «o» чуть выступают за неё, как в настоящем шрифте.
    final strokes = <Path>[];

    final n = Path();
    move(n, 9.6, 48.0);
    cubic(n, 10.4, 41.5, 11.9, 32.5, 13.5, 24.9);
    cubic(n, 14.3, 23.0, 16.3, 22.7, 18.9, 22.9);
    cubic(n, 23.8, 23.3, 26.6, 27.3, 27.0, 33.5);
    cubic(n, 27.2, 38.5, 27.2, 43.5, 27.7, 48.0);
    strokes.add(n);

    final e = Path();
    move(e, 36.0, 35.4);
    cubic(e, 39.4, 35.8, 44.0, 35.4, 48.8, 34.0);
    cubic(e, 50.4, 28.5, 47.0, 23.3, 41.4, 23.3);
    cubic(e, 35.2, 23.3, 31.8, 29.9, 32.6, 38.6);
    cubic(e, 33.4, 45.5, 39.5, 49.0, 47.7, 45.5);
    strokes.add(e);

    final o = Path();
    move(o, 68.2, 23.4);
    cubic(o, 61.6, 23.4, 56.0, 29.6, 56.0, 38.0);
    cubic(o, 56.0, 45.2, 62.0, 48.7, 68.6, 47.0);
    cubic(o, 75.6, 45.4, 78.6, 35.8, 74.0, 28.2);
    cubic(o, 72.0, 25.0, 68.8, 23.1, 65.4, 24.1);
    strokes.add(o);

    final dot = Path();
    move(dot, 83.2, 46.8);
    line(dot, 84.3, 47.2);
    strokes.add(dot);

    final metrics = <ui.PathMetric>[
      for (final p in strokes) p.computeMetrics().first,
    ];
    final lengths = <double>[for (final m in metrics) m.length];

    // Определяем, какие штрихи уже видны и где сейчас кончик пера.
    final drawn = List<double>.filled(strokes.length, 0.0);
    Offset? penPos;
    var penAlpha = 0.0;

    final writeT = (t / _writeEnd).clamp(0.0, 1.0);
    var segStart = 0.0;
    for (var s = 0; s < _segments.length; s++) {
      final segLen = _segments[s];
      final segEnd = segStart + segLen;
      final isStroke = s.isEven;
      final strokeIndex = s ~/ 2;
      if (writeT >= segEnd) {
        if (isStroke) drawn[strokeIndex] = 1.0;
        if (s == _segments.length - 1) {
          penPos = metrics[strokeIndex].getTangentForOffset(lengths[strokeIndex])
                  ?.position ??
              penPos;
          penAlpha = 1.0;
        }
        segStart = segEnd;
        continue;
      }
      if (writeT >= segStart) {
        final u = ((writeT - segStart) / segLen).clamp(0.0, 1.0);
        if (isStroke) {
          final e = strokeIndex == strokes.length - 1
              ? _smoothstep(u)
              : _easeInOutCubic(u);
          drawn[strokeIndex] = e;
          final m = metrics[strokeIndex];
          penPos = m.getTangentForOffset(m.length * e)?.position ??
              m.getTangentForOffset(0)?.position;
          penAlpha = 1.0;
        } else {
          // Перо поднято: кончик плавно перелетает к началу следующего
          // штриха по небольшой дуге.
          final from = metrics[strokeIndex];
          final to = metrics[strokeIndex + 1];
          final start = from.getTangentForOffset(from.length)?.position ??
              Offset.zero;
          final end = to.getTangentForOffset(0)?.position ?? start;
          final lift = math.sin(math.pi * u) * 2.2 * scale;
          penPos = Offset.lerp(start, end, _smoothstep(u))! - Offset(0, lift);
          penAlpha = 0.34;
        }
      }
      break;
    }

    if (t >= _writeEnd) {
      for (var i = 0; i < drawn.length; i++) {
        drawn[i] = 1.0;
      }
    }

    // Видимые части штрихов.
    final visible = <Path>[];
    for (var i = 0; i < strokes.length; i++) {
      if (drawn[i] <= 0.001) continue;
      final m = metrics[i];
      visible.add(m.extractPath(0, lengths[i] * drawn[i]));
    }
    if (visible.isEmpty && (penPos == null)) {
      _paintCaption(canvas, size, h, fade);
      return;
    }

    final strokeWidth = h * 0.050;
    final textTop = originY + 20.0 * scale;
    final textBottom = originY + 51.0 * scale;
    final textLeft = originX + 7.0 * scale;
    final textRight = originX + 88.0 * scale;
    final textBounds = Rect.fromLTRB(
      textLeft - strokeWidth * 3,
      textTop - strokeWidth * 3,
      textRight + strokeWidth * 3,
      textBottom + strokeWidth * 3,
    );

    // 1. Мягкое свечение вокруг чернил (лёгкий холодный ореол).
    final glowPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = strokeWidth * 1.9
      ..color = _white.withValues(alpha: 0.055 * fade)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, h * 0.020);
    for (final path in visible) {
      canvas.drawPath(path, glowPaint);
    }

    // 2. Серебристо-белые чернила и пробегающий по ним блик.
    canvas.saveLayer(textBounds, Paint());
    final inkPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = strokeWidth
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [_ink, _silver, _silverDeep],
        stops: [0.0, 0.52, 1.0],
      ).createShader(Rect.fromLTRB(
        textLeft,
        textTop,
        textRight,
        textBottom,
      ));
    for (final path in visible) {
      canvas.drawPath(path, inkPaint);
    }

    if (t >= _sheenStart && t <= _sheenEnd && visible.length == strokes.length) {
      final raw = ((t - _sheenStart) / (_sheenEnd - _sheenStart)).clamp(0.0, 1.0);
      final p = 0.5 - 0.5 * math.cos(math.pi * raw);
      final band = 30.0 * scale;
      final centerX = originX + (-10.0 + 106.0 * p) * scale;
      canvas.save();
      canvas.translate(centerX, 0);
      canvas.skew(-0.34, 0);
      final bandRect = Rect.fromLTRB(
        -band,
        textTop - strokeWidth,
        band,
        textBottom + strokeWidth,
      );
      final sheenPaint = Paint()
        ..blendMode = BlendMode.srcATop
        ..shader = const LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            Color(0x00FFFFFF),
            Color(0x00FFFFFF),
            Color(0xD9FFFFFF),
            Color(0x00FFFFFF),
            Color(0x00FFFFFF),
          ],
          stops: [0.0, 0.32, 0.5, 0.68, 1.0],
        ).createShader(bandRect);
      canvas.drawRect(bandRect, sheenPaint);
      canvas.restore();
    }
    canvas.restore();

    // 3. Кончик ручки: маленькая яркая точка с тонким ореолом.
    if (penPos != null) {
      double pen;
      if (t < _writeEnd) {
        pen = penAlpha * (t / 0.02).clamp(0.0, 1.0);
      } else {
        pen = (1.0 - (t - _writeEnd) / 0.06).clamp(0.0, 1.0);
      }
      pen *= fade;
      if (pen > 0.01) {
        canvas.drawCircle(
          penPos,
          strokeWidth * 2.4,
          Paint()
            ..color = _cyan.withValues(alpha: 0.20 * pen)
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, h * 0.020),
        );
        canvas.drawCircle(
          penPos,
          strokeWidth * 0.62,
          Paint()..color = _white.withValues(alpha: 0.96 * pen),
        );
        canvas.drawCircle(
          penPos,
          strokeWidth * 0.26,
          Paint()..color = Colors.white.withValues(alpha: pen),
        );
      }
    }

    _paintCaption(canvas, size, h, fade);
  }

  void _paintCaption(Canvas canvas, Size size, double h, double fade) {
    final label = caption;
    if (label == null || label.isEmpty) return;
    final style = TextStyle(
      fontSize: h * 0.06,
      fontWeight: FontWeight.w600,
      letterSpacing: h * 0.06,
      color: Colors.white.withValues(alpha: 0.38 * fade),
    );
    final tpCap = _layout(label.toUpperCase(), style);
    final capOrigin = Offset(
      (size.width - tpCap.width) / 2,
      h * 0.78,
    );
    tpCap.paint(canvas, capOrigin);
  }

  @override
  bool shouldRepaint(_NeoPenPainter oldDelegate) =>
      oldDelegate.caption != caption || oldDelegate.animation != animation;
}
