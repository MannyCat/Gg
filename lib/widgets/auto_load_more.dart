import 'package:flutter/material.dart';

/// Невидимая обёртка над вертикальным прокручиваемым списком: сама
/// запрашивает следующую страницу, когда пользователь приближается к концу
/// списка или когда контента пока меньше экрана. Заменяет кнопку
/// «Показать ещё» в лентах.
class AutoLoadMore extends StatefulWidget {
  const AutoLoadMore({
    super.key,
    required this.hasMore,
    required this.loading,
    required this.onLoadMore,
    required this.builder,
    this.threshold = 600,
  });

  final bool hasMore;
  final bool loading;
  final VoidCallback onLoadMore;

  /// Строит прокручиваемый список; переданный [ScrollController] нужно
  /// назначить его `controller`.
  final Widget Function(BuildContext context, ScrollController controller)
      builder;

  /// На каком расстоянии до конца списка (в логических пикселях) начинать
  /// догрузку следующей страницы.
  final double threshold;

  @override
  State<AutoLoadMore> createState() => _AutoLoadMoreState();
}

class _AutoLoadMoreState extends State<AutoLoadMore> {
  final _controller = ScrollController();
  bool _pending = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _check() {
    if (!mounted || _pending || !widget.hasMore || widget.loading) return;
    if (!_controller.hasClients) return;
    final pos = _controller.position;
    if (!pos.hasContentDimensions || !pos.hasViewportDimension) return;
    if (pos.axis != Axis.vertical) return;
    if (pos.maxScrollExtent - pos.pixels <= widget.threshold) {
      _pending = true;
      widget.onLoadMore();
    }
  }

  void _scheduleCheck() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _check();
    });
  }

  bool _onScroll(ScrollNotification notification) {
    // Только внешний вертикальный список: горизонтальные ленты фото и
    // вложенные прокрутки внутри карточек не должны запускать догрузку.
    if (notification.depth == 0 &&
        notification.metrics.axis == Axis.vertical) {
      _check();
    }
    return false;
  }

  bool _onMetrics(ScrollMetricsNotification notification) {
    if (notification.depth == 0 &&
        notification.metrics.axis == Axis.vertical) {
      _scheduleCheck();
    }
    return false;
  }

  @override
  void didUpdateWidget(covariant AutoLoadMore oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hasMore != widget.hasMore ||
        oldWidget.loading != widget.loading) {
      if (!widget.loading) _pending = false;
      _scheduleCheck();
    }
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: _onMetrics,
      child: NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: widget.builder(context, _controller),
      ),
    );
  }
}
