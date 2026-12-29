import 'dart:async';

import 'package:flutter/material.dart';

import '../util.dart';

/// Всплывающее уведомление в верхней части экрана (например, о новом
/// сообщении). Появляется поверх любого открытого экрана, через [duration]
/// само скрывается. Закрытие и действие сообщаются через [onClosed] и
/// [onAction]; владелец сам удаляет запись из Overlay в [onClosed].
class TopNotice extends StatefulWidget {
  const TopNotice({
    super.key,
    required this.title,
    required this.body,
    required this.onClosed,
    this.overline,
    this.icon = Icons.chat_bubble_outline_rounded,
    this.avatarLabel,
    this.avatarUrl,
    this.actionLabel,
    this.onAction,
    this.duration = const Duration(seconds: 5),
  });

  final String title;
  final String body;
  final String? overline;
  final IconData icon;
  final String? avatarLabel;
  final String? avatarUrl;
  final String? actionLabel;
  final VoidCallback? onAction;
  final VoidCallback onClosed;
  final Duration duration;

  @override
  State<TopNotice> createState() => _TopNoticeState();
}

class _TopNoticeState extends State<TopNotice>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<Offset> _slide;
  late final Animation<double> _fade;
  Timer? _timer;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    );
    final curve = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _slide = Tween<Offset>(
      begin: const Offset(0, -1.15),
      end: Offset.zero,
    ).animate(curve);
    _fade = CurvedAnimation(parent: _controller, curve: Curves.easeOut);
    _controller.forward();
    _timer = Timer(widget.duration, _close);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _close({bool runAction = false}) async {
    if (_closing) return;
    _closing = true;
    _timer?.cancel();
    _timer = null;
    final action = runAction ? widget.onAction : null;
    if (_controller.status != AnimationStatus.dismissed) {
      await _controller.reverse();
    }
    if (!mounted) return;
    widget.onClosed();
    action?.call();
  }

  Widget _leading() {
    final label = widget.avatarLabel ?? widget.title;
    final url = widget.avatarUrl;
    if (url != null && url.startsWith('http')) {
      return avatar(label, radius: 19, fontSize: 14, url: url);
    }
    return Container(
      width: 38,
      height: 38,
      decoration: const BoxDecoration(
        color: Colors.white12,
        shape: BoxShape.circle,
      ),
      child: Icon(widget.icon, size: 19, color: Colors.white70),
    );
  }

  @override
  Widget build(BuildContext context) {
    final overline = widget.overline;
    final actionLabel = widget.actionLabel;
    return SlideTransition(
      position: _slide,
      child: FadeTransition(
        opacity: _fade,
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Semantics(
                  liveRegion: true,
                  container: true,
                  label: [
                    if (overline != null && overline.isNotEmpty) overline,
                    widget.title,
                    widget.body,
                  ].join('. '),
                  child: Material(
                    color: soft,
                    elevation: 10,
                    shadowColor: Colors.black,
                    clipBehavior: Clip.antiAlias,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                      side: BorderSide(
                        color: Colors.white.withValues(alpha: 0.12),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
                      child: Row(
                        children: [
                          _leading(),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (overline != null && overline.isNotEmpty)
                                  Text(
                                    overline,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white54,
                                      letterSpacing: 0.3,
                                    ),
                                  ),
                                Text(
                                  widget.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13,
                                  ),
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  widget.body,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Colors.white70,
                                    height: 1.3,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (actionLabel != null && actionLabel.isNotEmpty)
                            TextButton(
                              onPressed: _closing
                                  ? null
                                  : () => _close(runAction: true),
                              style: TextButton.styleFrom(
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                minimumSize: const Size(0, 36),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text(
                                actionLabel,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          IconButton(
                            onPressed: _closing ? null : _close,
                            tooltip: 'Закрыть',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints.tightFor(
                              width: 30,
                              height: 30,
                            ),
                            iconSize: 16,
                            color: Colors.white54,
                            icon: const Icon(Icons.close_rounded),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
