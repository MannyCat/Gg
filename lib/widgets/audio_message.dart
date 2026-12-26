import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../util.dart';

/// Плеер аудио-вложения и голосового сообщения в чате.
///
/// Использует уже подключённый `video_player` (ExoPlayer на Android),
/// поэтому отдельная аудио-зависимость не нужна.
class AudioMessagePlayer extends StatefulWidget {
  const AudioMessagePlayer({
    super.key,
    required this.url,
    this.mine = false,
    this.durationSeconds,
    this.voice = true,
  });

  final String url;
  final bool mine;
  final int? durationSeconds;
  final bool voice;

  @override
  State<AudioMessagePlayer> createState() => _AudioMessagePlayerState();
}

class _AudioMessagePlayerState extends State<AudioMessagePlayer> {
  VideoPlayerController? _controller;
  bool _initializing = false;
  bool _playing = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  String? _error;
  double _speed = 1.0;
  static const _speeds = [1.0, 1.5, 2.0];

  @override
  void initState() {
    super.initState();
    final seconds = widget.durationSeconds ?? 0;
    if (seconds > 0) _duration = Duration(seconds: seconds);
  }

  Future<void> _cycleSpeed() async {
    final current = _speeds.indexOf(_speed);
    final next = _speeds[(current + 1) % _speeds.length];
    setState(() => _speed = next);
    final controller = _controller;
    if (controller != null && controller.value.isInitialized) {
      try {
        await controller.setPlaybackSpeed(next);
      } catch (_) {}
    }
  }

  Future<void> _seekToFraction(double fraction) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    final total = _duration > Duration.zero
        ? _duration
        : controller.value.duration;
    if (total <= Duration.zero) return;
    final clamped = fraction.clamp(0.0, 1.0).toDouble();
    final target = Duration(
      milliseconds: (total.inMilliseconds * clamped).round(),
    );
    try {
      await controller.seekTo(target);
      if (mounted) setState(() => _position = target);
    } catch (_) {}
  }

  @override
  void dispose() {
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      controller.removeListener(_onTick);
      controller.dispose();
    }
    super.dispose();
  }

  void _onTick() {
    if (!mounted) return;
    final controller = _controller;
    if (controller == null) return;
    final value = controller.value;
    if (value.hasError) {
      setState(() {
        _error = 'Не удалось воспроизвести аудио.';
        _playing = false;
        _initializing = false;
      });
      return;
    }
    setState(() {
      _playing = value.isPlaying;
      _position = value.position;
      if (value.duration > Duration.zero) _duration = value.duration;
    });
  }

  Future<void> _ensureController() async {
    if (_controller != null || _initializing) return;
    setState(() {
      _initializing = true;
      _error = null;
    });
    final controller = VideoPlayerController.networkUrl(Uri.parse(widget.url));
    _controller = controller;
    controller.addListener(_onTick);
    try {
      await controller.initialize();
      if (!mounted) {
        if (_controller == controller) _controller = null;
        await controller.dispose();
        return;
      }
      if (controller.value.duration > Duration.zero) {
        _duration = controller.value.duration;
      }
      try {
        await controller.setPlaybackSpeed(_speed);
      } catch (_) {}
      await controller.play();
      if (mounted) {
        setState(() {
          _initializing = false;
          _playing = true;
        });
      }
    } catch (_) {
      if (!mounted) return;
      if (_controller == controller) _controller = null;
      try {
        await controller.dispose();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _playing = false;
        _error = 'Не удалось воспроизвести аудио.';
      });
    }
  }

  Future<void> _toggle() async {
    if (_initializing) return;
    if (_error != null) {
      final old = _controller;
      _controller = null;
      if (old != null) {
        old.removeListener(_onTick);
        try {
          await old.dispose();
        } catch (_) {}
      }
      if (mounted) {
        setState(() {
          _error = null;
          _position = Duration.zero;
        });
      }
      await _ensureController();
      return;
    }
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      await _ensureController();
      return;
    }
    final value = controller.value;
    if (value.isPlaying) {
      await controller.pause();
    } else {
      if (value.duration > Duration.zero && value.position >= value.duration) {
        await controller.seekTo(Duration.zero);
      }
      await controller.play();
    }
    if (mounted) setState(() {});
  }

  String _fmt(Duration value) {
    final total = value.inSeconds < 0 ? 0 : value.inSeconds;
    final minutes = total ~/ 60;
    final seconds = (total % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final fg = widget.mine ? Colors.black : Colors.white;
    final subtle = widget.mine ? Colors.black54 : muted;
    final total = _duration > Duration.zero
        ? _duration
        : Duration(seconds: widget.durationSeconds ?? 0);
    final progress = total.inMilliseconds > 0
        ? (_position.inMilliseconds / total.inMilliseconds)
            .clamp(0.0, 1.0)
            .toDouble()
        : 0.0;
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 190, maxWidth: 250),
      child: Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              onTap: _toggle,
              behavior: HitTestBehavior.opaque,
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: widget.mine ? Colors.black12 : Colors.white12,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: _initializing
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: fg,
                        ),
                      )
                    : Icon(
                        _error != null
                            ? Icons.refresh_rounded
                            : _playing
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                        color: fg,
                        size: 24,
                      ),
              ),
            ),
            const SizedBox(width: 9),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        widget.voice
                            ? Icons.mic_rounded
                            : Icons.audiotrack_rounded,
                        size: 14,
                        color: _error != null ? Colors.redAccent : subtle,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          _error ??
                              (widget.voice
                                  ? 'Голосовое сообщение'
                                  : 'Аудио'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: _error != null ? Colors.redAccent : subtle,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  LayoutBuilder(
                    builder: (_, constraints) {
                      final width = constraints.maxWidth;
                      void seekAt(Offset local) {
                        if (width <= 0) return;
                        _seekToFraction(local.dx / width);
                      }

                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapDown: (d) => seekAt(d.localPosition),
                        onHorizontalDragUpdate: (d) => seekAt(d.localPosition),
                        child: SizedBox(
                          height: 16,
                          child: Center(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(2),
                              child: LinearProgressIndicator(
                                value: progress,
                                minHeight: 4,
                                backgroundColor:
                                    subtle.withValues(alpha: 0.35),
                                valueColor: AlwaysStoppedAnimation<Color>(fg),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 1),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${_fmt(_position)} / ${_fmt(total)}',
                        style: TextStyle(fontSize: 10, color: subtle),
                      ),
                      const Spacer(),
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: _cycleSpeed,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: widget.mine
                                ? Colors.black12
                                : Colors.white12,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            _speed == 1.0
                                ? '1×'
                                : '${_speed.toStringAsFixed(1).replaceFirst('.0', '')}×',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: fg,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
