import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../util.dart';

/// Картинка реакции или стикера сайта.
///
/// Грустнограм отдаёт реакции в SVG (`/reactions/<id>.svg`), который
/// `Image.network` не умеет декодировать. SVG рисуется через flutter_svg
/// (с кэшем), а обычные растровые ссылки — через Image.network.
class ReactionImage extends StatelessWidget {
  const ReactionImage(
    this.url, {
    super.key,
    this.width,
    this.height,
    this.fit = BoxFit.contain,
    this.fallback,
  });

  final String url;
  final double? width;
  final double? height;
  final BoxFit fit;
  final Widget? fallback;

  bool get _isSvg {
    final path = (Uri.tryParse(url)?.path ?? url).toLowerCase();
    return path.endsWith('.svg') || path.endsWith('.svgz');
  }

  Widget _fallback() =>
      fallback ??
      SizedBox(
        width: width,
        height: height,
        child: const Icon(Icons.emoji_emotions_outlined, color: muted),
      );

  @override
  Widget build(BuildContext context) {
    if (url.isEmpty) return _fallback();
    if (_isSvg) {
      return SvgPicture.network(
        url,
        width: width,
        height: height,
        fit: fit,
        headers: const {'accept': 'image/svg+xml,image/*;q=0.8,*/*;q=0.5'},
        placeholderBuilder: (_) => _fallback(),
        errorBuilder: (_, __, ___) => _fallback(),
      );
    }
    return Image.network(
      url,
      width: width,
      height: height,
      fit: fit,
      errorBuilder: (_, __, ___) => _fallback(),
    );
  }
}
