import 'package:flutter/material.dart';

import '../api.dart';
import '../screens/comments_sheet.dart';
import '../screens/profile_screen.dart';
import '../util.dart';
import 'image_viewer.dart';

class PostCard extends StatefulWidget {
  const PostCard({
    super.key,
    required this.post,
    required this.myId,
    required this.onDeleted,
  });

  final Map<String, dynamic> post;
  final String? myId;
  final VoidCallback onDeleted;

  @override
  State<PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<PostCard> {
  late bool liked;
  late int likes;
  bool busy = false;

  Map<String, dynamic> get p => widget.post;
  String get id => postId(p);
  Map<String, dynamic> get author => asMap(p['user']);
  String get nickname =>
      text(p, ['nickname', 'user_nickname'], text(author, ['nickname'], 'пользователь'));
  String get title => text(p, ['name'], text(author, ['name'], nickname));

  bool get own {
    final ownerId = pick(p, ['user_id']) ?? pick(author, ['id', 'user_id']);
    final myId = widget.myId;
    return ownerId != null && myId != null && ownerId.toString() == myId;
  }

  @override
  void initState() {
    super.initState();
    liked = truthy(pick(p, ['liked', 'is_liked', 'my_like']));
    likes = int.tryParse(
          text(p, ['likes_count', 'hearts_count', 'broken_hearts', 'likes']),
        ) ??
        0;
  }

  Future<void> _toggleLike() async {
    if (id.isEmpty || busy) return;
    setState(() => busy = true);
    try {
      if (liked) {
        await Api.unlikePost(id);
        if (mounted) {
          setState(() {
            liked = false;
            likes = likes > 0 ? likes - 1 : 0;
          });
        }
      } else {
        await Api.likePost(id);
        if (mounted) {
          setState(() {
            liked = true;
            likes += 1;
          });
        }
      }
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _simple(Future<void> Function() action, String done) async {
    try {
      await action();
      if (mounted) snack(context, done);
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    }
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: panel,
        title: const Text('Удалить публикацию?'),
        content: const Text('Это действие нельзя отменить.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await Api.deletePost(id);
      if (!mounted) return;
      snack(context, 'Публикация удалена.');
      widget.onDeleted();
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    }
  }

  void _openAuthor() {
    if (nickname.isEmpty || nickname == 'пользователь') return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => PublicProfile(nickname: nickname)),
    );
  }

  void _openComments() {
    if (id.isEmpty) return;
    showCommentsSheet(context, id, widget.myId);
  }

  @override
  Widget build(BuildContext context) {
    final image = postImage(p);
    final caption = text(p, ['text']);
    final date = text(p, ['created_at']).replaceFirst('T', ' ').split('.').first;

    return Container(
      margin: const EdgeInsets.only(bottom: 20),
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(22),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(15, 14, 6, 12),
            child: Row(
              children: [
                GestureDetector(
                  onTap: _openAuthor,
                  child: avatar(title, url: avatarUrl(author)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: GestureDetector(
                    onTap: _openAuthor,
                    behavior: HitTestBehavior.opaque,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title,
                            style: const TextStyle(fontWeight: FontWeight.w700)),
                        Text('@$nickname',
                            style: const TextStyle(fontSize: 11, color: muted)),
                      ],
                    ),
                  ),
                ),
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_horiz, color: muted),
                  onSelected: (v) {
                    if (id.isEmpty) return;
                    switch (v) {
                      case 'comments':
                        _openComments();
                      case 'favorite':
                        _simple(() => Api.favoritePost(id), 'Добавлено в избранное.');
                      case 'repost':
                        _simple(() => Api.repostPost(id), 'Репост отправлен.');
                      case 'delete':
                        _delete();
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'comments', child: Text('Комментарии')),
                    const PopupMenuItem(value: 'favorite', child: Text('В избранное')),
                    const PopupMenuItem(value: 'repost', child: Text('Репост')),
                    if (own)
                      const PopupMenuItem(
                          value: 'delete', child: Text('Удалить публикацию')),
                  ],
                ),
              ],
            ),
          ),
          if (image != null && image != 'null')
            GestureDetector(
              onTap: () => ImageViewer.open(context, image),
              child: Image.network(
                image,
                width: double.infinity,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => Container(
                  height: 220,
                  color: const Color(0xFF202020),
                  child: const Center(
                    child: Icon(Icons.broken_image_outlined, color: muted),
                  ),
                ),
                loadingBuilder: (c, child, progress) => progress == null
                    ? child
                    : Container(
                        height: 260,
                        color: const Color(0xFF202020),
                        child: const Center(
                          child: CircularProgressIndicator(strokeWidth: 1.5),
                        ),
                      ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (caption.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(caption,
                        style: const TextStyle(fontSize: 14, height: 1.55)),
                  ),
                Row(
                  children: [
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: busy ? null : _toggleLike,
                      icon: Icon(
                        liked ? Icons.heart_broken : Icons.heart_broken_outlined,
                        color: liked ? Colors.white : muted,
                      ),
                    ),
                    Text('$likes',
                        style: const TextStyle(color: muted, fontSize: 12)),
                    const SizedBox(width: 14),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: _openComments,
                      icon: const Icon(Icons.mode_comment_outlined, color: muted),
                    ),
                    Text(text(p, ['comments_count']),
                        style: const TextStyle(color: muted, fontSize: 12)),
                    const Spacer(),
                    Text(date,
                        style: const TextStyle(color: Colors.white30, fontSize: 10)),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
