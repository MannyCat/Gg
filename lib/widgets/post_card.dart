import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api.dart';
import '../screens/comments_sheet.dart';
import '../screens/profile_screen.dart';
import '../util.dart';
import '../vk_video.dart';
import 'image_viewer.dart';
import 'linkified_text.dart';
import 'app_spinner.dart';
import 'app_text_scale.dart';
import 'share_sheet.dart';
import 'video_view.dart';

class PostCard extends StatefulWidget {
  const PostCard({
    super.key,
    required this.post,
    required this.myId,
    required this.onDeleted,
    this.detail = false,
    this.onChanged,
    this.onReposted,
  });

  final Map<String, dynamic> post;
  final String? myId;
  final VoidCallback onDeleted;

  /// В подробном экране карточка не открывает сама себя и вызывает view.
  final bool detail;

  /// Вызывается после изменения закладки/лайка/репоста/редактирования.
  final VoidCallback? onChanged;

  /// Вызывается после успешного репоста: лента может перезагрузиться,
  /// чтобы новая запись сразу появилась в ней.
  final VoidCallback? onReposted;

  @override
  State<PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<PostCard> {
  late Map<String, dynamic> post;
  late bool liked;
  late bool favorite;
  late int likes;
  late int comments;
  bool busyLike = false;
  bool busyFavorite = false;
  bool busyOther = false;

  String get id => postId(post);
  bool get isRepost => truthy(post['repost']);
  Map<String, dynamic> get author => asMap(post['user']);
  Map<String, dynamic> get repostAuthor => asMap(post['repost_user']);

  String get nickname => text(
        post,
        ['nickname'],
        text(author, ['nickname']),
      );

  String get title => text(
        author,
        ['name'],
        text(post, ['name'], nickname.isEmpty ? 'Пользователь' : nickname),
      );

  String get caption => text(post, ['text', 'caption']);

  Object? get authorId =>
      pick(author, ['id', 'user_id']) ?? pick(post, ['user_id', 'id_user']);

  String get _myId => widget.myId ?? '';
  bool get hasMyId => _myId.isNotEmpty;

  Object? get repostAuthorId => pick(repostAuthor, ['id', 'user_id']);

  /// Автор оригинала (для репоста — `user`, для обычной записи — он же).
  bool get isOriginalOwner =>
      hasMyId && authorId != null && authorId.toString() == _myId;

  /// Автор репоста (только для записей с `repost == 1`).
  bool get isRepostOwner =>
      isRepost && hasMyId && repostAuthorId != null &&
      repostAuthorId.toString() == _myId;

  /// Удалить репост может только его автор (на сайте — `repostDelete`).
  bool get canDeleteRepost =>
      isRepost && (isRepostOwner || truthy(post['canDelete']));

  /// Удалить оригинал может его автор (или если сервер разрешил canDelete).
  bool get canDeleteOriginal =>
      !isRepost && (isOriginalOwner || truthy(post['canDelete']));

  /// Редактировать можно только оригинал и только его автору.
  bool get canEdit =>
      !isRepost && (isOriginalOwner || truthy(post['canEdit']));

  /// Жаловаться на репост может любой, кроме автора репоста; на обычную
  /// запись — если это не своя запись и сервер не дал прав на удаление.
  bool get canComplain => isRepost
      ? !isRepostOwner
      : !isOriginalOwner && !truthy(post['canDelete']);

  @override
  void initState() {
    super.initState();
    _adopt(widget.post);
  }

  @override
  void didUpdateWidget(covariant PostCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final recordChanged =
        postRecordKey(oldWidget.post) != postRecordKey(widget.post);
    if (recordChanged) {
      _adopt(widget.post);
    } else if (!identical(oldWidget.post, widget.post) ||
        oldWidget.myId != widget.myId) {
      final newLiked = truthy(
          pick(widget.post, ['liked', 'is_liked', 'my_like']));
      final newFavorite = truthy(pick(widget.post,
          ['favorite', 'is_favorite', 'bookmarked', 'is_booked']));
      post = Map<String, dynamic>.from(widget.post);
      liked = newLiked;
      favorite = newFavorite;
      likes = likesCount(post);
      comments = commentsCount(post);
    }
  }

  void _adopt(Map<String, dynamic> source) {
    post = Map<String, dynamic>.from(source);
    liked = truthy(pick(post, ['liked', 'is_liked', 'my_like']));
    favorite = truthy(
        pick(post, ['favorite', 'is_favorite', 'bookmarked', 'is_booked']));
    likes = likesCount(post);
    comments = commentsCount(post);
  }

  // ---------- действия ----------

  Future<void> _toggleLike() async {
    if (id.isEmpty || busyLike) return;
    final wasLiked = liked;
    final wasCount = likes;
    setState(() {
      busyLike = true;
      liked = !wasLiked;
      likes = wasLiked ? (likes > 0 ? likes - 1 : 0) : likes + 1;
    });
    try {
      if (wasLiked) {
        await Api.unlikePost(id);
      } else {
        await Api.likePost(id);
      }
      widget.onChanged?.call();
    } catch (e) {
      if (mounted) {
        setState(() {
          liked = wasLiked;
          likes = wasCount;
        });
        snack(context, cleanError(e));
      }
    } finally {
      if (mounted) setState(() => busyLike = false);
    }
  }

  Future<void> _toggleFavorite() async {
    if (id.isEmpty || busyFavorite) return;
    final was = favorite;
    setState(() {
      busyFavorite = true;
      favorite = !was;
    });
    try {
      if (was) {
        await Api.unfavoritePost(id);
      } else {
        await Api.favoritePost(id);
      }
      widget.onChanged?.call();
    } catch (e) {
      if (mounted) {
        setState(() => favorite = was);
        snack(context, cleanError(e));
      }
    } finally {
      if (mounted) setState(() => busyFavorite = false);
    }
  }

  Future<void> _repost() async {
    if (id.isEmpty || busyOther) return;
    final pick = await showShareSheet(context);
    if (pick == null || !mounted) return;
    if (pick.action == ShareAction.copyLink) {
      await _copyLink();
      return;
    }
    if (pick.action == ShareAction.dialog) {
      final dialog = pick.dialog;
      if (dialog == null) return;
      await openSharedInDialog(context, dialog, sharedPostAttachment(post));
      return;
    }
    final controller = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: panel,
        title: const Text('В своей ленте'),
        content: TextField(
          controller: controller,
          maxLength: 255,
          maxLines: 3,
          decoration: dec('Напишите свой комментарий'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Поделиться'),
          ),
        ],
      ),
    );
    final comment = controller.text.trim();
    controller.dispose();
    if (ok != true || !mounted) return;
    setState(() => busyOther = true);
    try {
      await Api.repostPost(id, comment: comment);
      if (mounted) {
        snack(context, 'Репост опубликован в вашей ленте.');
        widget.onChanged?.call();
        widget.onReposted?.call();
      }
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    } finally {
      if (mounted) setState(() => busyOther = false);
    }
  }

  Future<void> _edit() async {
    if (id.isEmpty || busyOther) return;
    final controller = TextEditingController(text: caption);
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: panel,
        title: const Text('Редактировать публикацию'),
        content: TextField(
          controller: controller,
          maxLength: 500,
          maxLines: 5,
          decoration: dec('Текст публикации'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value == null || value.isEmpty || !mounted) return;
    setState(() => busyOther = true);
    try {
      await Api.editPost(id, value);
      if (mounted) {
        setState(() => post['text'] = value);
        snack(context, 'Публикация обновлена.');
        widget.onChanged?.call();
      }
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    } finally {
      if (mounted) setState(() => busyOther = false);
    }
  }

  Future<void> _delete() async {
    if (id.isEmpty || busyOther) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: panel,
        title: Text(isRepost ? 'Удалить репост?' : 'Удалить публикацию?'),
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
    if (confirmed != true || !mounted) return;
    setState(() => busyOther = true);
    try {
      // Для репоста сайт удаляет запись по repost_id.
      final target = isRepost ? postRepostId(post) : id;
      if (target.isEmpty) return;
      await Api.deletePost(target);
      if (!mounted) return;
      snack(context, isRepost ? 'Репост удалён.' : 'Публикация удалена.');
      widget.onDeleted();
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    } finally {
      if (mounted) setState(() => busyOther = false);
    }
  }

  Future<void> _complain() async {
    if (id.isEmpty) return;
    final type = await showComplaintSheet(context);
    if (type == null || !mounted) return;
    try {
      final target = isRepost ? postRepostId(post) : id;
      if (target.isEmpty) return;
      await Api.complaintPost(target, type: type);
      if (mounted) snack(context, 'Жалоба отправлена.');
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    }
  }

  Future<void> _copyLink() async {
    final url = text(post, ['url']);
    final link = url.isEmpty ? Api.site : '${Api.site}/p/$url';
    await Clipboard.setData(ClipboardData(text: link));
    if (mounted) snack(context, 'Ссылка скопирована.');
  }

  void _openComments() {
    if (id.isEmpty) return;
    showCommentsSheet(
      context,
      targetId: id,
      secret: false,
      myId: widget.myId,
      onChanged: widget.onChanged,
    );
  }

  void _openDetail() {
    if (widget.detail) return;
    final url = text(post, ['url']);
    if (url.isEmpty) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PostDetailScreen(
          url: url,
          initial: post,
          myId: widget.myId,
        ),
      ),
    );
  }

  void _openProfile(String nick) {
    final value = nick.replaceFirst(RegExp(r'^@'), '').trim();
    if (value.isEmpty) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => PublicProfile(nickname: value)),
    );
  }

  void _openAuthor() => _openProfile(nickname);

  void _openRepostAuthor() => _openProfile(text(repostAuthor, ['nickname']));

  // ---------- построение ----------

  @override
  Widget build(BuildContext context) {
    final images = postMedia(post);
    final thumb = postThumb(post);
    final isVideo = thumb != null && isVideoUrl(thumb);
    final videoLinks = extractPlayableVideoLinks(caption);
    final shownCaption =
        videoLinks.isEmpty ? caption : stripLinks(caption, videoLinks);
    final date = timeAgo(post['created_at']);
    final repostComment = text(post, ['repost_comment']);
    final repostNick = text(repostAuthor, ['nickname']);
    final repostName = text(
      repostAuthor,
      ['name'],
      repostNick.isEmpty ? 'Пользователь' : repostNick,
    );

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
          if (isRepost)
            Padding(
              padding: const EdgeInsets.fromLTRB(15, 12, 15, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GestureDetector(
                    onTap: _openRepostAuthor,
                    child: avatar(
                      repostName,
                      radius: 15,
                      fontSize: 12,
                      url: avatarUrl(repostAuthor),
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: GestureDetector(
                      onTap: _openRepostAuthor,
                      behavior: HitTestBehavior.opaque,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.repeat_rounded,
                                  size: 14, color: muted),
                              const SizedBox(width: 5),
                              Expanded(
                                child: Text.rich(
                                  TextSpan(
                                    children: [
                                      if (repostNick.isNotEmpty)
                                        TextSpan(
                                          text: '@$repostNick',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w700,
                                            fontSize: 12,
                                          ),
                                        ),
                                      TextSpan(
                                        text: repostNick.isEmpty
                                            ? 'Репост'
                                            : ' поделился записью',
                                        style: const TextStyle(
                                          color: muted,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                          if (repostComment.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 5),
                              child: LinkifiedText(
                                repostComment,
                                maxLines: 4,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  height: 1.45,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(15, 14, 4, 12),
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
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        if (nickname.isNotEmpty)
                          Text(
                            '@$nickname',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11, color: muted),
                          ),
                      ],
                    ),
                  ),
                ),
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_horiz, color: muted),
                  onSelected: (v) {
                    switch (v) {
                      case 'open':
                        _openDetail();
                      case 'comments':
                        _openComments();
                      case 'copy':
                        _copyLink();
                      case 'favorite':
                        _toggleFavorite();
                      case 'repost':
                        _repost();
                      case 'edit':
                        _edit();
                      case 'delete':
                        _delete();
                      case 'complain':
                        _complain();
                    }
                  },
                  itemBuilder: (_) => [
                    if (!widget.detail)
                      const PopupMenuItem(
                        value: 'open',
                        child: Text('Открыть публикацию'),
                      ),
                    const PopupMenuItem(
                      value: 'comments',
                      child: Text('Комментарии'),
                    ),
                    const PopupMenuItem(
                      value: 'copy',
                      child: Text('Скопировать ссылку'),
                    ),
                    PopupMenuItem(
                      value: 'favorite',
                      child: Text(favorite
                          ? 'Убрать из закладок'
                          : 'Добавить в закладки'),
                    ),
                    const PopupMenuItem(
                      value: 'repost',
                      child: Text('Поделиться (репост)'),
                    ),
                    if (canEdit)
                      const PopupMenuItem(
                        value: 'edit',
                        child: Text('Редактировать'),
                      ),
                    if (canDeleteRepost)
                      const PopupMenuItem(
                        value: 'delete',
                        child: Text('Удалить репост'),
                      ),
                    if (canDeleteOriginal)
                      const PopupMenuItem(
                        value: 'delete',
                        child: Text('Удалить'),
                      ),
                    if (canComplain)
                      const PopupMenuItem(
                        value: 'complain',
                        child: Text('Пожаловаться'),
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (thumb != null && thumb.isNotEmpty)
            isVideo
                ? Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: VideoView(url: thumb),
                  )
                : GestureDetector(
                    onTap: () {
                      if (widget.detail) {
                        ImageViewer.open(
                          context,
                          images.isEmpty ? thumb : images.first,
                        );
                      } else {
                        _openDetail();
                      }
                    },
                    child: Image.network(
                      thumb,
                      width: double.infinity,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(
                        height: 220,
                        color: const Color(0xFF202020),
                        child: const Center(
                          child:
                              Icon(Icons.broken_image_outlined, color: muted),
                        ),
                      ),
                      loadingBuilder: (c, child, progress) => progress == null
                          ? child
                          : Container(
                              height: 260,
                              color: const Color(0xFF202020),
                              child: const Center(
                                child: CircularProgressIndicator(
                                  strokeWidth: 1.5,
                                ),
                              ),
                            ),
                    ),
                  ),
          InkWell(
            onTap: widget.detail ? null : _openDetail,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (shownCaption.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: LinkifiedText(
                        shownCaption,
                        maxLines: widget.detail ? null : 6,
                        overflow: widget.detail ? null : TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14, height: 1.55),
                      ),
                    ),
                  ...videoLinks.map(
                    (link) => Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: VideoView(url: link, compact: true),
                    ),
                  ),
                  if (tagsOf(post).isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: tagsOf(post)
                            .take(10)
                            .map((tag) => Text(
                                  '#$tag',
                                  style: const TextStyle(
                                    color: Colors.lightBlueAccent,
                                    fontSize: 12,
                                  ),
                                ))
                            .toList(),
                      ),
                    ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      _action(
                        icon: liked
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        color: liked ? Colors.redAccent : muted,
                        label: likes > 0 ? formatCount(likes) : '',
                        onTap: busyLike ? null : _toggleLike,
                      ),
                      const SizedBox(width: 8),
                      _action(
                        icon: Icons.mode_comment_outlined,
                        color: muted,
                        label: comments > 0 ? formatCount(comments) : '',
                        onTap: _openComments,
                      ),
                      const SizedBox(width: 8),
                      _action(
                        icon: Icons.repeat_rounded,
                        color: muted,
                        label: '',
                        onTap: busyOther ? null : _repost,
                      ),
                      const Spacer(),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: busyFavorite ? null : _toggleFavorite,
                        icon: Icon(
                          favorite
                              ? Icons.bookmark_rounded
                              : Icons.bookmark_border_rounded,
                          color: favorite ? Colors.white : muted,
                          size: 20,
                        ),
                      ),
                      if (date.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(left: 2),
                          child: Text(
                            date,
                            style: const TextStyle(
                              color: Colors.white30,
                              fontSize: 10,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _action({
    required IconData icon,
    required Color color,
    required String label,
    VoidCallback? onTap,
  }) =>
      InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color, size: 20),
              if (label.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Text(
                    label,
                    style: const TextStyle(color: muted, fontSize: 12),
                  ),
                ),
            ],
          ),
        ),
      );
}

/// Общий диалог выбора причины жалобы. Возвращает тип или null.
Future<int?> showComplaintSheet(BuildContext context) {
  const options = <MapEntry<int, String>>[
    MapEntry(1, 'Спам или реклама'),
    MapEntry(2, 'Оскорбление или травля'),
    MapEntry(3, 'Запрещённый контент'),
    MapEntry(4, 'Заблокировать автора'),
  ];
  return showModalBottomSheet<int>(
    context: context,
    backgroundColor: panel,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'Пожаловаться',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
          ),
          ...options.map(
            (o) => ListTile(
              title: Text(o.value),
              onTap: () => Navigator.pop(ctx, o.key),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Подробный экран публикации: GET /p/{url}, просмотр и комментарии.
class PostDetailScreen extends StatefulWidget {
  const PostDetailScreen({
    super.key,
    required this.url,
    this.initial,
    this.myId,
    this.openComments = false,
    this.commentId,
  });

  final String url;
  final Map<String, dynamic>? initial;
  final String? myId;
  final bool openComments;
  final String? commentId;

  @override
  State<PostDetailScreen> createState() => _PostDetailScreenState();
}

class _PostDetailScreenState extends State<PostDetailScreen> {
  Map<String, dynamic>? post;
  String? myId;
  String? error;
  bool loading = true;
  bool viewed = false;
  bool _commentsOpened = false;

  @override
  void initState() {
    super.initState();
    post = widget.initial;
    myId = widget.myId;
    _load();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    if (myId == null) {
      try {
        final me = await Api.me();
        myId = pick(me, ['id', 'user_id'])?.toString();
      } catch (_) {
        // Просмотр и действия работают и без id (ориентируемся на canDelete).
      }
    }
    if (widget.url.trim().isEmpty) {
      if (post != null) _markViewed();
      if (mounted) setState(() => loading = false);
      return;
    }
    try {
      final fresh = await Api.postByUrl(widget.url);
      if (!mounted) return;
      setState(() => post = fresh);
      _markViewed();
    } catch (e) {
      if (mounted && post == null) setState(() => error = cleanError(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _markViewed() async {
    if (viewed) return;
    final current = post;
    if (current == null) return;
    final id = postId(current);
    if (id.isEmpty) return;
    viewed = true;
    try {
      await Api.viewPost(id);
    } catch (_) {
      // Просмотр не критичен для интерфейса.
    }
  }

  /// Открывает комментарии один раз, если запись пришла из уведомления
  /// о комментарии/упоминании. Целевой комментарий подсвечивается в ленте.
  void _openCommentsFromNotification(Map<String, dynamic> post) {
    if (_commentsOpened) return;
    if (!widget.openComments &&
        (widget.commentId == null || widget.commentId!.isEmpty)) {
      return;
    }
    final targetId = postId(post);
    if (targetId.isEmpty) return;
    _commentsOpened = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      showCommentsSheet(
        context,
        targetId: targetId,
        myId: myId,
        onChanged: _load,
        focusCommentId: widget.commentId,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = post;
    Widget body;
    if (p == null && loading) {
      body = const AppSpinner();
    } else if (p == null) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                error ?? 'Публикация не загрузилась.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: muted),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: _load,
                child: const Text('Повторить'),
              ),
            ],
          ),
        ),
      );
    } else {
      _openCommentsFromNotification(p);
      body = RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
          children: [
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  error!,
                  style:
                      const TextStyle(color: Colors.orangeAccent, fontSize: 12),
                ),
              ),
            PostCard(
              post: p,
              myId: myId,
              detail: true,
              onDeleted: () {
                if (mounted) Navigator.pop(context, true);
              },
              onChanged: () {},
              onReposted: _load,
            ),
          ],
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const NeoAppBarTitle('Публикация'),
        actions: [
          IconButton(
            onPressed: loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: body,
    );
  }
}
