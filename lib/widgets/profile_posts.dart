import 'package:flutter/material.dart';

import '../settings.dart';
import '../util.dart';
import '../vk_video.dart';
import 'linkified_text.dart';
import 'post_card.dart';

/// Переключатель вида записей в профиле: «лентой» или «плитками».
/// Выбор хранится в [AppSettings.profilePostsGrid] и переживает перезапуск.
class PostsViewToggle extends StatelessWidget {
  const PostsViewToggle({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: AppSettings.profilePostsGrid,
      builder: (context, grid, _) => Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: panel,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _ToggleButton(
              icon: Icons.view_agenda_outlined,
              tooltip: 'Показать лентой',
              selected: !grid,
              onTap: () => AppSettings.setProfilePostsGrid(false),
            ),
            const SizedBox(width: 2),
            _ToggleButton(
              icon: Icons.grid_view_rounded,
              tooltip: 'Показать плитками',
              selected: grid,
              onTap: () => AppSettings.setProfilePostsGrid(true),
            ),
          ],
        ),
      ),
    );
  }
}

class _ToggleButton extends StatelessWidget {
  const _ToggleButton({
    required this.icon,
    required this.tooltip,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        selected: selected,
        label: tooltip,
        child: Material(
          color: selected ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          child: InkWell(
            borderRadius: BorderRadius.circular(9),
            onTap: onTap,
            child: SizedBox(
              width: 38,
              height: 34,
              child: Icon(
                icon,
                size: 19,
                color: selected ? Colors.black : muted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Сетка записей профиля (3 колонки, квадратные превью).
class ProfilePostsGrid extends StatelessWidget {
  const ProfilePostsGrid({
    super.key,
    required this.posts,
    required this.keyPrefix,
    this.myId,
  });

  final List<Map<String, dynamic>> posts;
  final String keyPrefix;
  final String? myId;

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: posts.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 5,
        crossAxisSpacing: 5,
      ),
      itemBuilder: (context, index) {
        final p = posts[index];
        return ProfilePostTile(
          key: ValueKey('$keyPrefix-${postRecordKey(p)}'),
          post: p,
          myId: myId,
        );
      },
    );
  }
}

/// Одна плитка записи: превью медиа или текста, значки репоста/видео.
class ProfilePostTile extends StatelessWidget {
  const ProfilePostTile({super.key, required this.post, this.myId});

  final Map<String, dynamic> post;
  final String? myId;

  void _open(BuildContext context) {
    final url = text(post, ['url']);
    if (url.isEmpty) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PostDetailScreen(
          url: url,
          initial: post,
          myId: myId,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final thumb = postThumb(post);
    final images = postMedia(post);
    final caption = text(post, ['text', 'caption', 'repost_comment']);
    final isRepost = truthy(post['repost']);
    final videoLinks = extractPlayableVideoLinks(caption);
    final thumbIsVideo = thumb != null && isVideoUrl(thumb);
    final isVideo = thumbIsVideo || videoLinks.isNotEmpty;
    final hasImage = thumb != null && thumb.isNotEmpty && !thumbIsVideo;

    Widget fallback() {
      if (caption.trim().isNotEmpty) {
        return Padding(
          padding: const EdgeInsets.all(9),
          child: LinkifiedText(
            caption.trim(),
            maxLines: 5,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 11,
              height: 1.35,
            ),
          ),
        );
      }
      return const Center(
        child: Icon(Icons.notes_rounded, color: muted, size: 26),
      );
    }

    return GestureDetector(
      onTap: () => _open(context),
      behavior: HitTestBehavior.opaque,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: ColoredBox(
          color: soft,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (hasImage)
                Image.network(
                  thumb,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => fallback(),
                  loadingBuilder: (c, child, progress) =>
                      progress == null ? child : ColoredBox(color: soft),
                )
              else
                fallback(),
              if (isVideo)
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(7),
                    decoration: const BoxDecoration(
                      color: Colors.black54,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 26,
                    ),
                  ),
                ),
              if (isRepost)
                Positioned(
                  top: 5,
                  left: 5,
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(
                      Icons.repeat_rounded,
                      color: Colors.white,
                      size: 13,
                    ),
                  ),
                ),
              if (images.length > 1 && !isVideo)
                Positioned(
                  top: 5,
                  right: 5,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.collections_rounded,
                          color: Colors.white,
                          size: 11,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          '${images.length}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
