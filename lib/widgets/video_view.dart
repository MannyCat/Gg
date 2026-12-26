import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import '../media_saver.dart';
import '../util.dart';
import '../vk_video.dart';

/// Воспроизводимый видеоблок: понимает прямые MP4-ссылки и страницы VK.
///
/// Сначала показывает постер с кнопкой воспроизведения, затем по нажатию
/// инициализирует плеер. Для VK прямая ссылка получается на устройстве.
class VideoView extends StatefulWidget {
  const VideoView({
    super.key,
    required this.url,
    this.title,
    this.compact = false,
    this.autoPlay = false,
    this.initialSource,
    this.allowFullscreen = true,
  });

  final String url;
  final String? title;
  final bool compact;
  final bool autoPlay;
  final VideoSource? initialSource;
  final bool allowFullscreen;

  @override
  State<VideoView> createState() => _VideoViewState();
}

class _VideoViewState extends State<VideoView> {
  VideoSource? _source;
  Object? _resolveError;
  bool _resolving = false;
  VideoPlayerController? _controller;
  bool _initializing = false;
  String? _playerError;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialSource;
    if (initial != null) {
      _source = initial;
      if (widget.autoPlay) _startPlayback();
    } else {
      _resolve();
    }
  }

  @override
  void didUpdateWidget(covariant VideoView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.initialSource?.directUrl != widget.initialSource?.directUrl) {
      _disposeController();
      _source = widget.initialSource;
      _resolveError = null;
      _playerError = null;
      _initializing = false;
      if (_source != null) {
        if (widget.autoPlay) _startPlayback();
      } else {
        _resolve();
      }
    }
  }

  @override
  void dispose() {
    _disposeController();
    super.dispose();
  }

  void _disposeController() {
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      controller.removeListener(_onPlayerTick);
      controller.dispose();
    }
  }

  Future<void> _resolve() async {
    if (mounted) {
      setState(() {
        _resolving = true;
        _resolveError = null;
      });
    }
    try {
      final source = await resolveVideoSource(widget.url);
      if (!mounted) return;
      setState(() {
        _source = source;
        _resolving = false;
      });
      if (widget.autoPlay) await _startPlayback();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _resolveError = e;
        _resolving = false;
      });
    }
  }

  void _onPlayerTick() {
    if (!mounted) return;
    final controller = _controller;
    if (controller == null) return;
    final value = controller.value;
    if (value.hasError && _playerError == null) {
      setState(() => _playerError = 'Ошибка воспроизведения видео.');
      return;
    }
    if (value.isInitialized) setState(() {});
  }

  Future<void> _startPlayback() async {
    final source = _source;
    if (source == null || _initializing) return;
    final existing = _controller;
    if (existing != null) {
      if (existing.value.isInitialized && !existing.value.isPlaying) {
        await existing.play();
        if (mounted) setState(() {});
      }
      return;
    }
    setState(() {
      _initializing = true;
      _playerError = null;
    });
    final controller = VideoPlayerController.networkUrl(
      Uri.parse(source.directUrl),
      httpHeaders: source.httpHeaders,
    );
    _controller = controller;
    controller.addListener(_onPlayerTick);
    try {
      await controller.initialize();
      if (!mounted) return;
      await controller.play();
      if (mounted) setState(() => _initializing = false);
    } catch (_) {
      if (!mounted) return;
      try {
        await controller.dispose();
      } catch (_) {}
      if (_controller == controller) _controller = null;
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _playerError = 'Не удалось запустить видео.';
      });
    }
  }

  Future<void> _togglePlay() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      await _startPlayback();
      return;
    }
    if (controller.value.isPlaying) {
      await controller.pause();
    } else {
      final value = controller.value;
      if (value.duration > Duration.zero && value.position >= value.duration) {
        await controller.seekTo(Duration.zero);
      }
      await controller.play();
    }
    if (mounted) setState(() {});
  }

  Future<void> _toggleMute() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    await controller.setVolume(controller.value.volume > 0 ? 0 : 1);
    if (mounted) setState(() {});
  }

  Future<void> _retry() async {
    if (_resolveError != null) {
      _source = null;
      setState(() {
        _resolveError = null;
        _playerError = null;
      });
      await _resolve();
      return;
    }
    _disposeController();
    if (mounted) {
      setState(() {
        _playerError = null;
        _initializing = false;
      });
    }
    await _startPlayback();
  }

  Future<void> _openExternal() async {
    final uri = Uri.tryParse(_source?.pageUrl ?? widget.url);
    if (uri == null) return;
    var ok = false;
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      ok = false;
    }
    if (!ok && mounted) snack(context, 'Не удалось открыть ссылку.');
  }

  Future<void> _openFullscreen() async {
    final source = _source;
    if (source == null) return;
    final controller = _controller;
    if (controller != null && controller.value.isPlaying) {
      await controller.pause();
    }
    if (!mounted) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => _FullscreenVideoPage(
          source: source,
          title: widget.title ?? source.title,
        ),
      ),
    );
  }

  String _fmt(Duration value) {
    final total = value.inSeconds < 0 ? 0 : value.inSeconds;
    final minutes = total ~/ 60;
    final seconds = (total % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  Widget _loading() => Container(
        color: const Color(0xFF181818),
        alignment: Alignment.center,
        child: const SizedBox(
          width: 26,
          height: 26,
          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white70),
        ),
      );

  Widget _errorCard() {
    final resolveError = _resolveError;
    final message = _playerError ??
        (resolveError is VkVideoException
            ? resolveError.message
            : resolveError != null
                ? 'Не удалось загрузить видео.'
                : 'Видео недоступно.');
    return Container(
      color: const Color(0xFF181818),
      padding: const EdgeInsets.all(14),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.videocam_off_outlined, color: muted, size: 30),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(color: muted, fontSize: 12, height: 1.35),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            alignment: WrapAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: _retry,
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Повторить'),
              ),
              TextButton.icon(
                onPressed: _openExternal,
                icon: const Icon(Icons.open_in_new, size: 16),
                label: const Text('Открыть'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _posterOverlay(VideoSource source) {
    final poster = source.posterUrl;
    final title = widget.title ?? source.title;
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _startPlayback,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (poster != null && poster.isNotEmpty)
              Image.network(
                poster,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => Container(
                  color: const Color(0xFF181818),
                ),
              )
            else
              Container(color: const Color(0xFF181818)),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.black26, Colors.black87],
                ),
              ),
            ),
            Center(
              child: _initializing
                  ? const SizedBox(
                      width: 28,
                      height: 28,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : Container(
                      width: 56,
                      height: 56,
                      decoration: const BoxDecoration(
                        color: Colors.black54,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 38,
                      ),
                    ),
            ),
            if (source.isVk)
              Positioned(
                top: 8,
                left: 8,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Text(
                    'VK Видео',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            if (title != null && title.trim().isNotEmpty)
              Positioned(
                left: 10,
                right: 10,
                bottom: 8,
                child: Text(
                  title.trim(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _playerView(VideoPlayerController controller) {
    final value = controller.value;
    final position = value.position;
    final duration = value.duration;
    return AspectRatio(
      aspectRatio: value.aspectRatio > 0 ? value.aspectRatio : 16 / 9,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _togglePlay,
        child: Stack(
          fit: StackFit.expand,
          children: [
            VideoPlayer(controller),
            if (!value.isPlaying)
              Center(
                child: IgnorePointer(
                  child: Container(
                    width: 54,
                    height: 54,
                    decoration: const BoxDecoration(
                      color: Colors.black54,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 36,
                    ),
                  ),
                ),
              ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.fromLTRB(2, 16, 2, 0),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Colors.black87],
                  ),
                ),
                child: Row(
                  children: [
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      iconSize: 22,
                      color: Colors.white,
                      onPressed: _togglePlay,
                      icon: Icon(
                        value.isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                      ),
                    ),
                    Expanded(
                      child: VideoProgressIndicator(
                        controller,
                        allowScrubbing: true,
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        colors: const VideoProgressColors(
                          playedColor: Colors.white,
                          bufferedColor: Colors.white30,
                          backgroundColor: Colors.white12,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text(
                        '${_fmt(position)} / ${_fmt(duration)}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      iconSize: 20,
                      color: Colors.white,
                      onPressed: _toggleMute,
                      icon: Icon(
                        value.volume == 0
                            ? Icons.volume_off_rounded
                            : Icons.volume_up_rounded,
                      ),
                    ),
                    if (widget.allowFullscreen)
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        iconSize: 20,
                        color: Colors.white,
                        onPressed: _openFullscreen,
                        icon: const Icon(Icons.fullscreen_rounded),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final source = _source;
    final controller = _controller;
    final initialized = controller != null && controller.value.isInitialized;
    Widget body;
    if (_playerError != null || _resolveError != null) {
      body = _errorCard();
    } else if (source == null || _resolving) {
      body = AspectRatio(aspectRatio: 16 / 9, child: _loading());
    } else if (initialized) {
      body = _playerView(controller);
    } else {
      body = _posterOverlay(source);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.compact ? 12 : 16),
      child: Container(
        width: double.infinity,
        color: const Color(0xFF181818),
        child: body,
      ),
    );
  }
}

class _FullscreenVideoPage extends StatelessWidget {
  const _FullscreenVideoPage({required this.source, this.title});

  final VideoSource source;
  final String? title;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(
          (title ?? source.title ?? 'Видео').trim(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            tooltip: 'Сохранить в галерею',
            onPressed: () => MediaSaver.saveUrl(
              context,
              source.directUrl,
              video: true,
            ),
            icon: const Icon(Icons.download_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: VideoView(
            url: source.pageUrl,
            initialSource: source,
            autoPlay: true,
            allowFullscreen: false,
            compact: true,
          ),
        ),
      ),
    );
  }
}
