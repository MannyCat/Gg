import 'package:flutter/material.dart';

import '../api.dart';
import '../util.dart';
import '../widgets/app_spinner.dart';
import '../widgets/linkified_text.dart';

Future<void> showCommentsSheet(
  BuildContext context, {
  required String targetId,
  bool secret = false,
  String? myId,
  VoidCallback? onChanged,
  String? focusCommentId,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: panel,
    builder: (_) => CommentsSheet(
      targetId: targetId,
      secret: secret,
      myId: myId,
      onChanged: onChanged,
      focusCommentId: focusCommentId,
    ),
  );
}

class CommentsSheet extends StatefulWidget {
  const CommentsSheet({
    super.key,
    required this.targetId,
    this.secret = false,
    this.myId,
    this.onChanged,
    this.focusCommentId,
  });

  final String targetId;
  final bool secret;
  final String? myId;
  final VoidCallback? onChanged;
  final String? focusCommentId;

  @override
  State<CommentsSheet> createState() => _CommentsSheetState();
}

class _CommentsSheetState extends State<CommentsSheet> {
  final input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final Map<String, GlobalKey> _commentKeys = {};
  List<Map<String, dynamic>> rows = [];
  final Map<String, List<Map<String, dynamic>>> extraReplies = {};
  final Set<String> loadingReplies = {};
  bool loading = true;
  bool sending = false;
  bool loadingMore = false;
  bool noMore = false;
  String? error;
  Map<String, dynamic>? replyTo;
  String? _highlightId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  String _idOf(Map<String, dynamic> m) => text(m, ['id']);

  Future<List<Map<String, dynamic>>> _fetch({
    Object? lastCommentId,
  }) async {
    final raw = widget.secret
        ? await Api.secretComments(widget.targetId,
            lastCommentId: lastCommentId)
        : await Api.comments(widget.targetId, lastCommentId: lastCommentId);
    return raw.whereType<Map>().map(asMap).toList();
  }

  /// Вложенные ответы, которые пришли вместе с комментарием.
  ///
  /// Важно вернуть те же самые словари, что лежат в `m['replys']`, а не их
  /// копии: иначе отметка «нравится», правка и другие изменения в ответе
  /// меняют только временную копию, и после перерисовки состояние кнопки
  /// возвращается к прежнему (лайк с ответа не убирается, пока не
  /// перезагрузить комментарии).
  List<Map<String, dynamic>> _inlineReplies(Map<String, dynamic> m) {
    final raw = m['replys'];
    if (raw is! List) return [];
    final out = <Map<String, dynamic>>[];
    for (var i = 0; i < raw.length; i++) {
      final item = raw[i];
      if (item is Map<String, dynamic>) {
        out.add(item);
      } else if (item is Map) {
        final converted = Map<String, dynamic>.from(item);
        raw[i] = converted;
        out.add(converted);
      }
    }
    return out;
  }

  int _repliesTotal(Map<String, dynamic> m) {
    final n = int.tryParse(text(m, ['replys_count']));
    if (n != null) return n;
    return _inlineReplies(m).length;
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        loading = true;
        error = null;
      });
    }
    try {
      final data = await _fetch();
      if (!mounted) return;
      setState(() {
        rows = data;
        extraReplies.clear();
        noMore = data.isEmpty;
      });
      _focusComment();
    } catch (e) {
      if (mounted) setState(() => error = cleanError(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void _focusComment() {
    final target = widget.focusCommentId;
    if (target == null || target.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final ctx = _commentKeys[target]?.currentContext;
      if (ctx == null) return;
      setState(() => _highlightId = target);
      await Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
        alignment: 0.35,
      );
      await Future<void>.delayed(const Duration(seconds: 2));
      if (mounted) setState(() => _highlightId = null);
    });
  }

  Future<void> _loadMoreTop() async {
    if (loadingMore || rows.isEmpty) return;
    setState(() => loadingMore = true);
    try {
      final data = await _fetch(lastCommentId: _idOf(rows.last));
      final known = rows.map(_idOf).toSet();
      final fresh = data.where((c) => !known.contains(_idOf(c))).toList();
      if (mounted) {
        setState(() {
          rows.addAll(fresh);
          if (fresh.isEmpty) noMore = true;
        });
      }
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    } finally {
      if (mounted) setState(() => loadingMore = false);
    }
  }

  Future<void> _loadReplies(Map<String, dynamic> parent) async {
    final pid = _idOf(parent);
    if (pid.isEmpty || loadingReplies.contains(pid)) return;
    final shown = <Map<String, dynamic>>[
      ..._inlineReplies(parent),
      if (extraReplies[pid] != null) ...extraReplies[pid]!,
    ];
    setState(() => loadingReplies.add(pid));
    try {
      final data = widget.secret
          ? await Api.secretCommentReplies(
              widget.targetId,
              pid,
              lastCommentId: shown.isEmpty ? null : _idOf(shown.last),
            )
          : await Api.commentReplies(
              widget.targetId,
              pid,
              lastCommentId: shown.isEmpty ? null : _idOf(shown.last),
            );
      final known = shown.map(_idOf).toSet();
      final fresh = data
          .whereType<Map>()
          .map(asMap)
          .where((r) => !known.contains(_idOf(r)))
          .toList();
      if (!mounted) return;
      setState(() {
        final list = extraReplies.putIfAbsent(pid, () => []);
        list.addAll(fresh);
      });
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    } finally {
      if (mounted) setState(() => loadingReplies.remove(pid));
    }
  }

  Future<void> _send() async {
    final body = input.text.trim();
    if (body.isEmpty || sending) return;
    setState(() => sending = true);
    try {
      final replyId = replyTo == null ? 0 : text(replyTo!, ['id'], '0');
      if (widget.secret) {
        await Api.addSecretComment(widget.targetId, body, replyTo: replyId);
      } else {
        await Api.addComment(widget.targetId, body, replyTo: replyId);
      }
      input.clear();
      if (mounted) setState(() => replyTo = null);
      widget.onChanged?.call();
      await _load();
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> _toggleLike(Map<String, dynamic> c) async {
    final id = _idOf(c);
    if (id.isEmpty) return;
    final wasLiked = truthy(c['liked']);
    final wasCount = int.tryParse(text(c, ['likes'])) ?? 0;
    c['liked'] = wasLiked ? 0 : 1;
    c['likes'] = wasLiked ? (wasCount > 0 ? wasCount - 1 : 0) : wasCount + 1;
    if (mounted) setState(() {});
    try {
      if (wasLiked) {
        if (widget.secret) {
          await Api.unlikeSecretComment(id);
        } else {
          await Api.unlikeComment(id);
        }
      } else {
        if (widget.secret) {
          await Api.likeSecretComment(id);
        } else {
          await Api.likeComment(id);
        }
      }
      widget.onChanged?.call();
    } catch (e) {
      c['liked'] = wasLiked ? 1 : 0;
      c['likes'] = wasCount;
      if (mounted) {
        setState(() {});
        snack(context, cleanError(e));
      }
    }
  }

  Future<void> _delete(Map<String, dynamic> c, {String? parentId}) async {
    final id = _idOf(c);
    if (id.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: panel,
        title: const Text('Удалить комментарий?'),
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
    try {
      if (widget.secret) {
        await Api.deleteSecretComment(id);
      } else {
        await Api.deleteComment(id);
      }
      if (!mounted) return;
      final keepParent = parentId;
      setState(() {
        if (keepParent == null) {
          rows.removeWhere((r) => _idOf(r) == id);
        } else {
          final parent = rows.firstWhere(
            (r) => _idOf(r) == keepParent,
            orElse: () => <String, dynamic>{},
          );
          final inline = _inlineReplies(parent);
          inline.removeWhere((r) => _idOf(r) == id);
          if (parent.isNotEmpty) parent['replys'] = inline;
          extraReplies[keepParent]?.removeWhere((r) => _idOf(r) == id);
        }
      });
      widget.onChanged?.call();
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    }
  }

  Future<void> _edit(Map<String, dynamic> c) async {
    final id = _idOf(c);
    if (id.isEmpty) return;
    final controller =
        TextEditingController(text: text(c, ['comment', 'text']));
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: panel,
        title: const Text('Редактировать комментарий'),
        content: TextField(
          controller: controller,
          maxLength: 500,
          maxLines: 4,
          decoration: dec('Комментарий'),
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
    try {
      if (widget.secret) {
        await Api.editSecretComment(id, value);
      } else {
        await Api.editComment(id, value);
      }
      if (!mounted) return;
      setState(() {
        c['comment'] = value;
        c['edited'] = 1;
      });
      widget.onChanged?.call();
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    }
  }

  Future<void> _complain(Map<String, dynamic> c) async {
    final id = _idOf(c);
    if (id.isEmpty) return;
    final type = await _askComplaintType(context);
    if (type == null || !mounted) return;
    try {
      if (widget.secret) {
        await Api.complaintSecretComment(id, type: type);
      } else {
        await Api.complaintComment(id, type: type);
      }
      if (mounted) snack(context, 'Жалоба отправлена.');
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    }
  }

  Future<int?> _askComplaintType(BuildContext context) =>
      showModalBottomSheet<int>(
        context: context,
        backgroundColor: panel,
        isScrollControlled: true,
        builder: (ctx) => SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('Пожаловаться на комментарий',
                      style: TextStyle(fontWeight: FontWeight.w800)),
                ),
                ListTile(
                  title: const Text('Спам или реклама'),
                  onTap: () => Navigator.pop(ctx, 1),
                ),
                ListTile(
                  title: const Text('Оскорбление или травля'),
                  onTap: () => Navigator.pop(ctx, 2),
                ),
                ListTile(
                  title: const Text('Запрещённый контент'),
                  onTap: () => Navigator.pop(ctx, 3),
                ),
              ],
            ),
          ),
        ),
      );

  Future<void> _openActions(Map<String, dynamic> c, {String? parentId}) async {
    final own = truthy(c['my']) ||
        (widget.myId != null &&
            text(c, ['user_id']).isNotEmpty &&
            text(c, ['user_id']) == widget.myId) ||
        text(asMap(c['user']), ['id']) == widget.myId;
    final canDelete = truthy(c['canDelete']) || own;
    final canEdit = own;
    final liked = truthy(c['liked']);
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: panel,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.reply_rounded),
                title: const Text('Ответить'),
                onTap: () => Navigator.pop(ctx, 'reply'),
              ),
              ListTile(
                leading: Icon(liked
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded),
                title: Text(liked ? 'Убрать отметку' : 'Нравится'),
                onTap: () => Navigator.pop(ctx, 'like'),
              ),
              ListTile(
                leading: const Icon(Icons.flag_outlined),
                title: const Text('Пожаловаться'),
                onTap: () => Navigator.pop(ctx, 'complain'),
              ),
              if (canEdit)
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('Редактировать'),
                  onTap: () => Navigator.pop(ctx, 'edit'),
                ),
              if (canDelete)
                ListTile(
                  leading: const Icon(Icons.delete_outline),
                  title: const Text('Удалить'),
                  onTap: () => Navigator.pop(ctx, 'delete'),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'reply':
        setState(() => replyTo = c);
      case 'like':
        await _toggleLike(c);
      case 'complain':
        await _complain(c);
      case 'edit':
        await _edit(c);
      case 'delete':
        await _delete(c, parentId: parentId);
    }
  }

  String _authorName(Map<String, dynamic> c) {
    final direct = text(c, ['nickname', 'poet_user_nickname']);
    if (direct.isNotEmpty) return direct;
    return text(asMap(c['user']), ['nickname', 'name'], 'Аноним');
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.of(context).size.height * 0.82;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SizedBox(
        height: height,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 18, 10, 8),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Комментарии',
                      style:
                          TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
                    ),
                  ),
                  IconButton(
                    onPressed: _load,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Expanded(child: _listBody()),
            if (replyTo != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 4, 10, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Ответ для @${_authorName(replyTo!)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: muted, fontSize: 12),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: () => setState(() => replyTo = null),
                      icon: const Icon(Icons.close, size: 18, color: muted),
                    ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 8, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: input,
                      minLines: 1,
                      maxLines: 4,
                      maxLength: 500,
                      buildCounter: (
                        BuildContext context, {
                        required int currentLength,
                        required bool isFocused,
                        required int? maxLength,
                      }) =>
                          null,
                      decoration: dec('Написать комментарий…'),
                    ),
                  ),
                  IconButton(
                    onPressed: sending ? null : _send,
                    icon: sending
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.send_rounded),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _listBody() {
    if (loading && rows.isEmpty) {
      return const AppSpinner();
    }
    if (error != null && rows.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: muted)),
              const SizedBox(height: 10),
              OutlinedButton(onPressed: _load, child: const Text('Повторить')),
            ],
          ),
        ),
      );
    }
    if (rows.isEmpty) {
      return const Center(
        child: Text('Комментариев пока нет.', style: TextStyle(color: muted)),
      );
    }
    return ListView(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
      children: [
        ...rows.map(_commentBlock),
        if (!noMore)
          Center(
            child: TextButton(
              onPressed: loadingMore ? null : _loadMoreTop,
              child: Text(loadingMore ? 'Загружаем…' : 'Показать ещё'),
            ),
          ),
      ],
    );
  }

  Widget _commentBlock(Map<String, dynamic> c) {
    final pid = _idOf(c);
    final inline = _inlineReplies(c);
    final extra = extraReplies[pid] ?? const <Map<String, dynamic>>[];
    final replies = [...inline, ...extra];
    final total = _repliesTotal(c);
    final shown = replies.length;
    final loadingMoreReplies = loadingReplies.contains(pid);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _commentTile(c, parentId: null),
          if (replies.isNotEmpty || total > 0)
            Padding(
              padding: const EdgeInsets.only(left: 44),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ...replies.map((r) => _commentTile(r, parentId: pid)),
                  if (total > shown)
                    TextButton(
                      onPressed:
                          loadingMoreReplies ? null : () => _loadReplies(c),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        minimumSize: const Size(0, 32),
                      ),
                      child: Text(
                        loadingMoreReplies
                            ? 'Загружаем ответы…'
                            : 'Показать ещё ответы (${total - shown})',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _commentTile(Map<String, dynamic> c, {String? parentId}) {
    final id = _idOf(c);
    final name = _authorName(c);
    final body = text(c, ['comment', 'text']);
    final when = timeAgo(c['created_at']);
    final edited = truthy(c['edited']);
    final liked = truthy(c['liked']);
    final likes = int.tryParse(text(c, ['likes'])) ?? 0;
    final nested = parentId != null;
    final highlighted = id.isNotEmpty && _highlightId == id;
    final tile = Container(
      margin: EdgeInsets.only(bottom: nested ? 6 : 8),
      padding: EdgeInsets.all(nested ? 10 : 12),
      decoration: BoxDecoration(
        color: highlighted
            ? const Color(0xFF243B66)
            : (nested ? soft : const Color(0xFF1A1A1A)),
        borderRadius: BorderRadius.circular(nested ? 12 : 16),
        border: highlighted
            ? Border.all(color: const Color(0xFF6E9CFF), width: 1)
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              avatar(name,
                  radius: nested ? 12 : 15,
                  fontSize: nested ? 11 : 13,
                  url: avatarUrl(c)),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: nested ? 12 : 13,
                      ),
                    ),
                    if (when.isNotEmpty || edited)
                      Text(
                        edited ? '$when · изменён' : when,
                        style: const TextStyle(
                            color: Colors.white38, fontSize: 10),
                      ),
                  ],
                ),
              ),
              InkWell(
                onTap: () => _openActions(c, parentId: parentId),
                borderRadius: BorderRadius.circular(16),
                child: const Padding(
                  padding: EdgeInsets.all(4),
                  child: Icon(Icons.more_horiz, color: muted, size: 18),
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          LinkifiedText(
            body,
            style: TextStyle(fontSize: nested ? 13 : 14, height: 1.45),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              InkWell(
                onTap: () => _toggleLike(c),
                borderRadius: BorderRadius.circular(14),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        liked
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        size: 16,
                        color: liked ? Colors.redAccent : muted,
                      ),
                      if (likes > 0)
                        Padding(
                          padding: const EdgeInsets.only(left: 4),
                          child: Text(
                            formatCount(likes),
                            style: const TextStyle(color: muted, fontSize: 11),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              InkWell(
                onTap: () => setState(() => replyTo = c),
                borderRadius: BorderRadius.circular(14),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                  child: Text(
                    'Ответить',
                    style: TextStyle(color: muted, fontSize: 11),
                  ),
                ),
              ),
              const Spacer(),
              if (id.isEmpty) const Text('…', style: TextStyle(color: muted)),
            ],
          ),
        ],
      ),
    );
    if (id.isEmpty) return tile;
    return KeyedSubtree(
      key: _commentKeys.putIfAbsent(id, () => GlobalKey()),
      child: tile,
    );
  }
}
