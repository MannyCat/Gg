import 'package:flutter/material.dart';

/// Глитч-прелоадер «NEO»: белая надпись с хроматическим расслоением,
/// рваными горизонтальными срезами и бегущей полосой загрузки.
/// Рисуется на [CustomPaint], без внешних ассетов и шрифтов.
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
    duration: const Duration(milliseconds: 2100),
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
              painter: _NeoGlitchPainter(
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

class _NeoGlitchPainter extends CustomPainter {
  _NeoGlitchPainter({required this.animation, required this.caption})
      : super(repaint: animation);

  final Animation<double> animation;
  final String? caption;

  static const _white = Color(0xFFF4F4F6);
  static const _cyan = Color(0xFF27E8FF);
  static const _magenta = Color(0xFFFF2E88);
  static const _void = Color(0xFF0B0C10);

  /// Детерминированный «шум» 0..1 по номеру кадра и соли.
  static double _rand(int frame, int salt) {
    var x = (frame * 374761393 + salt * 668265263 + 1013904223) & 0x3fffffff;
    x = ((x ^ (x >> 13)) * 1274126177) & 0x3fffffff;
    x ^= x >> 16;
    return (x & 0xffff) / 65535.0;
  }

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
    final frame = (animation.value * 66).floor();
    // Короткие серии «сбоев»: примерно половина кадров с активным глитчем.
    final glitch =
        _rand(frame ~/ 2, 7) > 0.55 || _rand(frame, 19) > 0.93;
    final jitter = glitch ? 1.0 : 0.35;

    final fontSize = h * 0.60;
    final baseStyle = TextStyle(
      fontSize: fontSize,
      fontWeight: FontWeight.w900,
      height: 1.0,
      letterSpacing: fontSize * 0.08,
      color: _white,
    );
    final tpWhite = _layout('NEO', baseStyle);
    final tpCyan = _layout(
      'NEO',
      baseStyle.copyWith(color: _cyan.withValues(alpha: 0.9)),
    );
    final tpMagenta = _layout(
      'NEO',
      baseStyle.copyWith(color: _magenta.withValues(alpha: 0.9)),
    );

    final origin = Offset(
      (size.width - tpWhite.width) / 2,
      h * 0.41 - tpWhite.height / 2,
    );

    // Хроматическое расслоение: в спокойном режиме едва заметно,
    // в момент сбоя разъезжается и дёргается по вертикали.
    final split = 1.2 + (glitch ? 5.5 : 0.0) * (_rand(frame, 3) + 0.35);
    final dyCyan =
        glitch ? (_rand(frame, 5) - 0.5) * h * 0.045 : 0.0;
    final dyMagenta =
        glitch ? (_rand(frame, 6) - 0.5) * h * 0.045 : 0.0;

    tpCyan.paint(canvas, origin + Offset(-split, dyCyan));
    tpMagenta.paint(canvas, origin + Offset(split, dyMagenta));
    tpWhite.paint(
      canvas,
      origin +
          Offset(glitch ? (_rand(frame, 8) - 0.5) * 2 : 0, 0),
    );

    // Рваные горизонтальные срезы поверх надписи.
    if (glitch) {
      final slices = 2 + (_rand(frame, 23) * 4).floor();
      for (var i = 0; i < slices; i++) {
        final top =
            origin.dy + _rand(frame + i * 11, 29) * tpWhite.height;
        final band =
            tpWhite.height * (0.05 + _rand(frame + i * 5, 31) * 0.14);
        final shift = (_rand(frame + i * 3, 37) - 0.5) * size.width * 0.30;
        final rect = Rect.fromLTWH(0, top, size.width, band);
        canvas.save();
        canvas.clipRect(rect);
        // Тёмная подложка, чтобы разрез читался как отдельный фрагмент.
        canvas.drawRect(rect, Paint()..color = _void);
        tpCyan.paint(canvas, origin + Offset(shift - split * 1.6, dyCyan));
        tpMagenta.paint(
            canvas, origin + Offset(shift + split * 1.6, dyMagenta));
        tpWhite.paint(canvas, origin + Offset(shift, 0));
        canvas.restore();
      }
      // Одиночные тонкие полосы-помехи.
      final noise = 1 + (_rand(frame, 43) * 3).floor();
      for (var i = 0; i < noise; i++) {
        final y = origin.dy + _rand(frame + i * 9, 47) * tpWhite.height;
        final x = _rand(frame + i * 4, 53) * size.width * 0.8;
        final w = size.width * (0.04 + _rand(frame + i * 6, 59) * 0.16);
        final color = i.isEven ? _cyan : _magenta;
        canvas.drawRect(
          Rect.fromLTWH(x, y, w, 1.4),
          Paint()..color = color.withValues(alpha: 0.55),
        );
      }
    }

    // Линия загрузки с бегущим сегментом.
    final lineY = origin.dy + tpWhite.height + h * 0.08;
    final lineLeft = origin.dx + tpWhite.width * 0.04;
    final lineWidth = tpWhite.width * 0.92;
    canvas.drawLine(
      Offset(lineLeft, lineY),
      Offset(lineLeft + lineWidth, lineY),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.12)
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );
    final runWidth = lineWidth * 0.28;
    final runLeft = lineLeft + (lineWidth - runWidth) * animation.value;
    canvas.drawRect(
      Rect.fromLTWH(runLeft, lineY - 1.5, runWidth, 3),
      Paint()..color = _white,
    );
    canvas.drawRect(
      Rect.fromLTWH(
          runLeft - 4 * jitter - 2, lineY - 1, runWidth * 0.4, 2),
      Paint()..color = _cyan.withValues(alpha: 0.75),
    );
    canvas.drawRect(
      Rect.fromLTWH(
          runLeft + runWidth * 0.6 + 4 * jitter + 2, lineY, runWidth * 0.4, 2),
      Paint()..color = _magenta.withValues(alpha: 0.75),
    );

    // Подпись.
    final label = caption;
    if (label != null && label.isNotEmpty) {
      final capStyle = TextStyle(
        fontSize: h * 0.07,
        fontWeight: FontWeight.w700,
        letterSpacing: h * 0.035,
        color: Colors.white.withValues(alpha: glitch ? 0.7 : 0.42),
      );
      final tpCap = _layout(label.toUpperCase(), capStyle);
      final capOrigin = Offset(
        (size.width - tpCap.width) / 2,
        lineY + h * 0.07,
      );
      if (glitch) {
        tpCap.paint(
          canvas,
          capOrigin + Offset(-1.5 - 2 * _rand(frame, 61), 0),
        );
      }
      tpCap.paint(canvas, capOrigin);
    }
  }

  @override
  bool shouldRepaint(_NeoGlitchPainter oldDelegate) =>
      oldDelegate.caption != caption || oldDelegate.animation != animation;
}
