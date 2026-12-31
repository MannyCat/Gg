import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../util.dart';

const _linkColor = Color(0xFF8AB4FF);

final RegExp _linkPattern = RegExp(
  r'''(?:https?://|www\.)[^\s<>"']+''',
  caseSensitive: false,
);

/// Открывает ссылку во внешнем браузере. Ссылки без схемы (`www.…`)
/// дополняются `https://`.
Future<bool> openExternalLink(String raw) async {
  var value = raw.trim();
  if (value.isEmpty) return false;
  if (!value.contains('://')) value = 'https://$value';
  final uri = Uri.tryParse(value);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
    return false;
  }
  try {
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok) {
      neoMessengerKey.currentState?.showSnackBar(
        const SnackBar(content: Text('Не удалось открыть ссылку')),
      );
    }
    return ok;
  } catch (_) {
    neoMessengerKey.currentState?.showSnackBar(
      const SnackBar(content: Text('Не удалось открыть ссылку')),
    );
    return false;
  }
}

String _cleanUrl(String value) {
  var out = value;
  while (out.isNotEmpty) {
    final last = out[out.length - 1];
    if ('.,;:!?…»'.contains(last)) {
      out = out.substring(0, out.length - 1);
      continue;
    }
    if (last == ')' &&
        ')'.allMatches(out).length > '('.allMatches(out).length) {
      out = out.substring(0, out.length - 1);
      continue;
    }
    if (last == ']' &&
        ']'.allMatches(out).length > '['.allMatches(out).length) {
      out = out.substring(0, out.length - 1);
      continue;
    }
    if (last == '}' &&
        '}'.allMatches(out).length > '{'.allMatches(out).length) {
      out = out.substring(0, out.length - 1);
      continue;
    }
    break;
  }
  return out;
}

/// Разбивает текст на обычные фрагменты и ссылки (`url` заполнен только
/// у ссылок). Хвостовая пунктуация в ссылку не попадает.
List<({String text, String url})> splitLinks(String input) {
  final out = <({String text, String url})>[];
  var pos = 0;
  for (final match in _linkPattern.allMatches(input)) {
    final raw = _cleanUrl(match.group(0) ?? '');
    if (raw.isEmpty) continue;
    final start = match.start;
    if (start > pos) {
      out.add((text: input.substring(pos, start), url: ''));
    }
    out.add((text: raw, url: raw));
    pos = start + raw.length;
  }
  if (pos < input.length) {
    out.add((text: input.substring(pos), url: ''));
  }
  return out;
}

/// Текст, в котором ссылки (`http://`, `https://`, `www.…`) подсвечены,
/// подчёркнуты и открываются во внешнем браузере по нажатию.
class LinkifiedText extends StatefulWidget {
  const LinkifiedText(
    this.text, {
    super.key,
    this.style,
    this.linkStyle,
    this.maxLines,
    this.overflow,
    this.textAlign,
    this.selectable = false,
    this.forceLink = false,
  });

  final String text;
  final TextStyle? style;
  final TextStyle? linkStyle;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextAlign? textAlign;
  final bool selectable;

  /// Если в тексте не нашлось ссылки, считать ссылкой весь текст (для
  /// отдельного поля «сайт» в профиле или кружке).
  final bool forceLink;

  @override
  State<LinkifiedText> createState() => _LinkifiedTextState();
}

class _LinkifiedTextState extends State<LinkifiedText> {
  final List<TapGestureRecognizer> _recognizers = [];
  List<InlineSpan> _spans = const [];

  @override
  void initState() {
    super.initState();
    _rebuild();
  }

  @override
  void didUpdateWidget(covariant LinkifiedText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) _rebuild();
  }

  @override
  void dispose() {
    for (final r in _recognizers) {
      r.dispose();
    }
    super.dispose();
  }

  void _rebuild() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
    final style = widget.linkStyle ??
        const TextStyle(
          color: _linkColor,
          decoration: TextDecoration.underline,
          decorationColor: _linkColor,
        );
    _spans = [];
    var parts = splitLinks(widget.text);
    if (widget.forceLink &&
        !parts.any((p) => p.url.isNotEmpty) &&
        widget.text.trim().isNotEmpty) {
      parts = [(text: widget.text, url: widget.text.trim())];
    }
    for (final part in parts) {
      if (part.url.isEmpty) {
        _spans.add(TextSpan(text: part.text));
      } else {
        final recognizer = TapGestureRecognizer()
          ..onTap = () => openExternalLink(part.url);
        _recognizers.add(recognizer);
        _spans.add(TextSpan(
          text: part.text,
          style: style,
          recognizer: recognizer,
        ));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style.merge(widget.style);
    final span = TextSpan(style: base, children: _spans);
    if (widget.selectable) {
      return SelectableText.rich(
        span,
        maxLines: widget.maxLines,
        textAlign: widget.textAlign,
      );
    }
    return Text.rich(
      span,
      maxLines: widget.maxLines,
      overflow: widget.overflow,
      textAlign: widget.textAlign,
    );
  }
}
