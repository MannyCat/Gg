import 'package:flutter/material.dart';

import '../settings.dart';

/// MediaQuery-билдер всего приложения: единый размер шрифта из настроек
/// поверх системного масштаба.
Widget neoAppTextScaleBuilder(BuildContext context, Widget? child) {
  final mq = MediaQuery.of(context);
  return MediaQuery(
    data: mq.copyWith(textScaler: AppSettings.textScalerFor(mq.textScaler)),
    child: child ?? const SizedBox.shrink(),
  );
}

/// Системный масштаб шрифта без ограничений конкретных Material-виджетов.
TextScaler neoSystemTextScaler(BuildContext context) =>
    MediaQueryData.fromView(View.of(context)).textScaler;

/// Сбрасывает ограничение масштаба текста, установленное Material-виджетом
/// (AppBar, NavigationBar и т. п.), и применяет размер шрифта Neo.
class NeoFullTextScale extends StatelessWidget {
  const NeoFullTextScale({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final data = MediaQuery.of(context);
    return MediaQuery(
      data: data.copyWith(
        textScaler: AppSettings.textScalerFor(neoSystemTextScaler(context)),
      ),
      child: child,
    );
  }
}

/// Заголовок AppBar, который масштабируется вместе со всем приложением,
/// не упираясь в ограничение Material (1.34).
class NeoAppBarTitle extends StatelessWidget {
  const NeoAppBarTitle(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return NeoFullTextScale(
      child: Text(
        text,
        style: style,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}
