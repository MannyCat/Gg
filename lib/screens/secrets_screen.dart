import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api.dart';
import '../util.dart';
import '../widgets/app_spinner.dart';
import '../widgets/app_text_scale.dart';
import '../widgets/linkified_text.dart';
import '../widgets/share_sheet.dart';
import 'comments_sheet.dart';

/// Вкладка «Секреты»: GET /secrets с фильтрами «Не все», «Все», «Сохранённые».
class SecretsTab extends StatefulWidget {
  const SecretsTab({super.key, this.myId});

  final String? myId;

  @override
  State<SecretsTab> createState() => SecretsTabState();
}

class SecretsTabState extends State<SecretsTab> {
  final tagController = TextEditingController();
  static const pageSize = 20;

  int filter = 0; // 0 — не все (notall=1), 1 — все (notall=0), 2 — сохранённые
  String tag = '';
  List<Map<String, dynamic>> items = [];
  Object? cursor;
  bool loading = true;
  bool loadingMore = false;
  bool hasMore = false;
  String? error;
  final Set<String> busy = {};

  @override
  void initState() {
    super.initState();
    reload();
  }

  @override
  void dispose() {
    tagController.dispose();
    super.dispose();
  }

  Future<void> reload() async {
    if (mounted) {
      setState(() {
        loading = true;
        error = null;
      });
    }
    try {
      final List<dynamic> raw;
      if (filter == 2) {
        raw = await Api.favoriteSecrets(limit: pageSize, offset: 0);
      } else {
        raw = await Api.secrets(
          limit: pageSize,
          q: tag.isEmpty ? null : '#$tag',
          notall: filter == 0 ? 1 : 0,
        );
      }
      if (!mounted) return;
      final list = raw.whereType<Map>().map(asMap).toList();
      setState(() {
        items = list;
        cursor = list.isEmpty ? null : _idOf(list.last);
        hasMore = list.length >= pageSize;
      });
    } catch (e) {
      if (mounted) setState(() => error = cleanError(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> loadMore() async {
    if (loadingMore || !hasMore) return;
    setState(() => loadingMore = true);
    try {
      final List<dynamic> raw;
      if (filter == 2) {
        raw = await Api.favoriteSecrets(limit: pageSize, offset: items.length);
      } else {
        raw = await Api.secrets(
          limit: pageSize,
          offsetPostId: cursor,
          q: tag.isEmpty ? null : '#$tag',
          notall: filter == 0 ? 1 : 0,
        );
      }
      final fresh = raw.whereType<Map>().map(asMap).toList();
      final known = items.map(_idOf).toSet();
      final added = fresh.where((s) => !known.contains(_idOf(s))).toList();
      if (!mounted) return;
      setState(() {
        items.addAll(added);
        if (fresh.isNotEmpty) cursor = _idOf(fresh.last);
        hasMore = fresh.length >= pageSize && added.isNotEmpty;
      });
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    } finally {
      if (mounted) setState(() => loadingMore = false);
    }
  }

  String _idOf(Map<String, dynamic> m) => text(m, ['id']);

  Future<void> openCompose() async {
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(builder: (_) => const ComposeSecretScreen()),
    );
    if (result == null || !mounted) return;
    await reload();
    final url = text(result, ['url']);
    if (url.isNotEmpty && mounted) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => SecretDetailScreen(url: url)),
      );
    }
  }

  Future<void> _applyTag(String value) async {
    setState(() => tag = value.trim().replaceFirst(RegExp(r'^#'), ''));
    tagController.text = tag;
    await reload();
  }

  Future<void> _toggleLike(Map<String, dynamic> s) async {
    final id = _idOf(s);
    if (id.isEmpty || busy.contains('like$id')) return;
    final was = truthy(s['liked']);
    final wasCount = likesCount(s);
    setState(() {
      busy.add('like$id');
      s['liked'] = was ? 0 : 1;
      if (s['likes'] is Map) {
        s['likes'] = {
          ...asMap(s['likes']),
          'count': was ? (wasCount > 0 ? wasCount - 1 : 0) : wasCount + 1
        };
      } else if (s['likes'] != null) {
        s['likes'] = was ? (wasCount > 0 ? wasCount - 1 : 0) : wasCount + 1;
      }
    });
    try {
      if (was) {
        await Api.unlikeSecret(id);
      } else {
        await Api.likeSecret(id);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          s['liked'] = was ? 1 : 0;
          if (s['likes'] is Map) {
            s['likes'] = {...asMap(s['likes']), 'count': wasCount};
          } else if (s['likes'] != null) {
            s['likes'] = wasCount;
          }
        });
        snack(context, cleanError(e));
      }
    } finally {
      if (mounted) setState(() => busy.remove('like$id'));
    }
  }

  Future<void> _toggleFavorite(Map<String, dynamic> s) async {
    final id = _idOf(s);
    if (id.isEmpty || busy.contains('fav$id')) return;
    final was = truthy(s['favorite']);
    setState(() {
      busy.add('fav$id');
      s['favorite'] = was ? 0 : 1;
    });
    try {
      if (was) {
        await Api.unfavoriteSecret(id);
      } else {
        await Api.favoriteSecret(id);
      }
    } catch (e) {
      if (mounted) {
        setState(() => s['favorite'] = was ? 1 : 0);
        snack(context, cleanError(e));
      }
    } finally {
      if (mounted) setState(() => busy.remove('fav$id'));
    }
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: reload,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 100),
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Секреты',
                  style: TextStyle(fontSize: 23, fontWeight: FontWeight.w800),
                ),
              ),
              TextButton.icon(
                onPressed: openCompose,
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: const Text('Написать'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'То, что не скажешь вслух. Здесь можно остаться анонимным.',
            style: TextStyle(color: muted, fontSize: 12),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Не все'),
                selected: filter == 0,
                onSelected: (_) {
                  if (filter == 0) return;
                  setState(() => filter = 0);
                  reload();
                },
              ),
              ChoiceChip(
                label: const Text('Все'),
                selected: filter == 1,
                onSelected: (_) {
                  if (filter == 1) return;
                  setState(() => filter = 1);
                  reload();
                },
              ),
              ChoiceChip(
                label: const Text('Сохранённые'),
                selected: filter == 2,
                onSelected: (_) {
                  if (filter == 2) return;
                  setState(() => filter = 2);
                  reload();
                },
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: tagController,
            textInputAction: TextInputAction.search,
            onSubmitted: _applyTag,
            decoration: dec('Фильтр по тегу').copyWith(
              prefixIcon: const Icon(Icons.tag_rounded, color: muted),
              suffixIcon: tag.isEmpty
                  ? null
                  : IconButton(
                      onPressed: () => _applyTag(''),
                      icon: const Icon(Icons.close, color: muted),
                    ),
            ),
          ),
          const SizedBox(height: 16),
          if (loading && items.isEmpty)
            const Padding(
              padding: EdgeInsets.all(30),
              child: AppSpinner(),
            ),
          if (error != null && items.isEmpty) _errorBox(error!, reload),
          if (!loading && error == null && items.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Секретов пока нет. Напишите первый.',
                textAlign: TextAlign.center,
                style: TextStyle(color: muted),
              ),
            ),
          ...items.map(_card),
          if (hasMore)
            Center(
              child: TextButton(
                onPressed: loadingMore ? null : loadMore,
                child: Text(loadingMore ? 'Загружаем…' : 'Показать ещё'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _errorBox(String message, VoidCallback retry) => Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(17),
        decoration: BoxDecoration(
          color: soft,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Секреты не загрузились',
                style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 7),
            Text(message, style: const TextStyle(color: muted, fontSize: 12)),
            TextButton(onPressed: retry, child: const Text('Повторить')),
          ],
        ),
      );

  Widget _card(Map<String, dynamic> s) {
    final body = text(s, ['secret', 'text']);
    final tags = tagsOf(s);
    final liked = truthy(s['liked']);
    final favorite = truthy(s['favorite']);
    final likes = likesCount(s);
    final comments = commentsCount(s);
    final commentsOff = truthy(s['comment_off']);
    final when = timeAgo(s['created_at']);
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(20),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () {
              final url = text(s, ['url']);
              if (url.isEmpty) return;
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => SecretDetailScreen(url: url, initial: s),
                ),
              );
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.lock_outline, size: 15, color: muted),
                      const SizedBox(width: 6),
                      const Expanded(
                        child: Text(
                          'Секрет',
                          style: TextStyle(
                            color: muted,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (when.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Text(
                            when,
                            style: const TextStyle(
                              color: Colors.white38,
                              fontSize: 10,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: LinkifiedText(
                      body,
                      maxLines: 10,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15, height: 1.5),
                    ),
                  ),
                  if (tags.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: tags
                            .take(12)
                            .map((t) => InkWell(
                                  onTap: () => _applyTag(t),
                                  child: Text(
                                    '#$t',
                                    style: const TextStyle(
                                      color: Colors.lightBlueAccent,
                                      fontSize: 12,
                                    ),
                                  ),
                                ))
                            .toList(),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
            child: Row(
              children: [
                _btn(
                  icon: liked
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  color: liked ? Colors.redAccent : muted,
                  label: likes > 0 ? formatCount(likes) : '',
                  onTap: () => _toggleLike(s),
                ),
                _btn(
                  icon: favorite
                      ? Icons.bookmark_rounded
                      : Icons.bookmark_border_rounded,
                  color: favorite ? Colors.white : muted,
                  label: '',
                  onTap: () => _toggleFavorite(s),
                ),
                _btn(
                  icon: Icons.repeat_rounded,
                  color: muted,
                  label: '',
                  onTap: () => _repostSecret(s),
                ),
                if (!commentsOff)
                  _btn(
                    icon: Icons.mode_comment_outlined,
                    color: muted,
                    label: comments > 0 ? formatCount(comments) : '',
                    onTap: () => _openComments(s),
                  ),
                if (commentsOff)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6),
                    child: Text(
                      'Комментарии отключены',
                      style: TextStyle(color: Colors.white38, fontSize: 10),
                    ),
                  ),
                const Spacer(),
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_horiz, color: muted, size: 20),
                  onSelected: (v) {
                    switch (v) {
                      case 'open':
                        final url = text(s, ['url']);
                        if (url.isNotEmpty) {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) =>
                                  SecretDetailScreen(url: url, initial: s),
                            ),
                          );
                        }
                      case 'copy':
                        _copySecretLink(s);
                      case 'complain':
                        _complainSecret(s);
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'open', child: Text('Открыть')),
                    PopupMenuItem(
                        value: 'copy', child: Text('Скопировать ссылку')),
                    PopupMenuItem(
                        value: 'complain', child: Text('Пожаловаться')),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _btn({
    required IconData icon,
    required Color color,
    required String label,
    VoidCallback? onTap,
  }) =>
      InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color, size: 19),
              if (label.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Text(
                    label,
                    style: const TextStyle(color: muted, fontSize: 11),
                  ),
                ),
            ],
          ),
        ),
      );

  Future<void> _repostSecret(Map<String, dynamic> s) async {
    final id = _idOf(s);
    if (id.isEmpty) return;
    final pick = await showShareSheet(context);
    if (pick == null || !mounted) return;
    if (pick.action == ShareAction.copyLink) {
      await _copySecretLink(s);
      return;
    }
    if (pick.action == ShareAction.dialog) {
      final dialog = pick.dialog;
      if (dialog == null) return;
      await openSharedInDialog(context, dialog, sharedSecretAttachment(s));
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
    try {
      await Api.repostSecret(id, comment: comment);
      if (mounted) {
        snack(context, 'Репост опубликован в вашей ленте.');
        reload();
      }
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    }
  }

  void _openComments(Map<String, dynamic> s) {
    final id = _idOf(s);
    if (id.isEmpty) return;
    showCommentsSheet(
      context,
      targetId: id,
      secret: true,
      myId: widget.myId,
      onChanged: reload,
    );
  }

  Future<void> _copySecretLink(Map<String, dynamic> s) async {
    final url = text(s, ['url']);
    final link = url.isEmpty ? Api.site : '${Api.site}/s/$url';
    await Clipboard.setData(ClipboardData(text: link));
    if (mounted) snack(context, 'Ссылка скопирована.');
  }

  Future<void> _complainSecret(Map<String, dynamic> s) async {
    final id = _idOf(s);
    if (id.isEmpty) return;
    final type = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: panel,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Пожаловаться на секрет',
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
    );
    if (type == null || !mounted) return;
    try {
      await Api.complaintSecret(id, type: type);
      if (mounted) snack(context, 'Жалоба отправлена.');
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    }
  }
}

/// Экран секрета: GET /s/{url}, просмотр, лайк, закладка, репост, жалоба.
class SecretDetailScreen extends StatefulWidget {
  const SecretDetailScreen({super.key, required this.url, this.initial});

  final String url;
  final Map<String, dynamic>? initial;

  @override
  State<SecretDetailScreen> createState() => _SecretDetailScreenState();
}

class _SecretDetailScreenState extends State<SecretDetailScreen> {
  Map<String, dynamic>? secret;
  String? myId;
  String? error;
  bool loading = true;
  bool busy = false;
  bool viewed = false;

  @override
  void initState() {
    super.initState();
    secret = widget.initial == null
        ? null
        : Map<String, dynamic>.from(widget.initial!);
    _load();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final me = await Api.me();
      myId = pick(me, ['id', 'user_id'])?.toString();
    } catch (_) {
      // Не критично: для комментариев используем поле my из ответа.
    }
    if (widget.url.trim().isEmpty) {
      if (secret != null) _view();
      if (mounted) setState(() => loading = false);
      return;
    }
    try {
      var fresh = await Api.secretByUrl(widget.url);
      if (fresh['secret'] is Map && fresh['id'] == null) {
        fresh = asMap(fresh['secret']);
      }
      if (!mounted) return;
      setState(() => secret = Map<String, dynamic>.from(fresh));
      _view();
    } catch (e) {
      if (mounted && secret == null) setState(() => error = cleanError(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _view() async {
    if (viewed) return;
    final s = secret;
    if (s == null) return;
    final id = text(s, ['id']);
    if (id.isEmpty) return;
    viewed = true;
    try {
      await Api.viewSecret(id);
    } catch (_) {
      // Просмотр не должен ломать экран.
    }
  }

  Future<void> _toggleLike() async {
    final s = secret;
    if (s == null || busy) return;
    final id = text(s, ['id']);
    if (id.isEmpty) return;
    final was = truthy(s['liked']);
    final wasCount = likesCount(s);
    setState(() {
      busy = true;
      s['liked'] = was ? 0 : 1;
      if (s['likes'] is Map) {
        s['likes'] = {
          ...asMap(s['likes']),
          'count': was ? (wasCount > 0 ? wasCount - 1 : 0) : wasCount + 1
        };
      } else if (s['likes'] != null) {
        s['likes'] = was ? (wasCount > 0 ? wasCount - 1 : 0) : wasCount + 1;
      }
    });
    try {
      if (was) {
        await Api.unlikeSecret(id);
      } else {
        await Api.likeSecret(id);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          s['liked'] = was ? 1 : 0;
          if (s['likes'] is Map) {
            s['likes'] = {...asMap(s['likes']), 'count': wasCount};
          } else if (s['likes'] != null) {
            s['likes'] = wasCount;
          }
        });
        snack(context, cleanError(e));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _toggleFavorite() async {
    final s = secret;
    if (s == null || busy) return;
    final id = text(s, ['id']);
    if (id.isEmpty) return;
    final was = truthy(s['favorite']);
    setState(() {
      busy = true;
      s['favorite'] = was ? 0 : 1;
    });
    try {
      if (was) {
        await Api.unfavoriteSecret(id);
      } else {
        await Api.favoriteSecret(id);
      }
    } catch (e) {
      if (mounted) {
        setState(() => s['favorite'] = was ? 1 : 0);
        snack(context, cleanError(e));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _repost() async {
    final s = secret;
    if (s == null || busy) return;
    final id = text(s, ['id']);
    if (id.isEmpty) return;
    final pick = await showShareSheet(context);
    if (pick == null || !mounted) return;
    if (pick.action == ShareAction.copyLink) {
      await _copyLink();
      return;
    }
    if (pick.action == ShareAction.dialog) {
      final dialog = pick.dialog;
      if (dialog == null) return;
      await openSharedInDialog(context, dialog, sharedSecretAttachment(s));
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
    setState(() => busy = true);
    try {
      await Api.repostSecret(id, comment: comment);
      if (mounted) snack(context, 'Репост опубликован в вашей ленте.');
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _copyLink() async {
    final s = secret;
    if (s == null) return;
    final url = text(s, ['url'], widget.url);
    await Clipboard.setData(ClipboardData(text: '${Api.site}/s/$url'));
    if (mounted) snack(context, 'Ссылка скопирована.');
  }

  Future<void> _complain() async {
    final s = secret;
    if (s == null) return;
    final id = text(s, ['id']);
    if (id.isEmpty) return;
    final type = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: panel,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Пожаловаться на секрет',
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
    );
    if (type == null || !mounted) return;
    try {
      await Api.complaintSecret(id, type: type);
      if (mounted) snack(context, 'Жалоба отправлена.');
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    }
  }

  void _comments() {
    final s = secret;
    if (s == null) return;
    final id = text(s, ['id']);
    if (id.isEmpty) return;
    showCommentsSheet(
      context,
      targetId: id,
      secret: true,
      myId: myId,
      onChanged: _load,
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = secret;
    Widget body;
    if (s == null && loading) {
      body = const AppSpinner();
    } else if (s == null) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(error ?? 'Секрет не найден.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: muted)),
              const SizedBox(height: 12),
              OutlinedButton(onPressed: _load, child: const Text('Повторить')),
            ],
          ),
        ),
      );
    } else {
      final bodyText = text(s, ['secret', 'text']);
      final tags = tagsOf(s);
      final liked = truthy(s['liked']);
      final favorite = truthy(s['favorite']);
      final likes = likesCount(s);
      final comments = commentsCount(s);
      final commentsOff = truthy(s['comment_off']);
      final when = fullDate(parseTime(s['created_at']) ?? DateTime.now());
      body = RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 40),
          children: [
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(error!,
                    style: const TextStyle(
                        color: Colors.orangeAccent, fontSize: 12)),
              ),
            Row(
              children: [
                const Icon(Icons.lock_outline, size: 16, color: muted),
                const SizedBox(width: 6),
                const Text('Секрет',
                    style:
                        TextStyle(color: muted, fontWeight: FontWeight.w700)),
                const Spacer(),
                Text(when,
                    style:
                        const TextStyle(color: Colors.white38, fontSize: 11)),
              ],
            ),
            const SizedBox(height: 16),
            LinkifiedText(
              bodyText,
              selectable: true,
              style: const TextStyle(fontSize: 18, height: 1.55),
            ),
            if (tags.isNotEmpty) ...[
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: tags
                    .map((t) => Text('#$t',
                        style: const TextStyle(
                            color: Colors.lightBlueAccent, fontSize: 13)))
                    .toList(),
              ),
            ],
            const SizedBox(height: 22),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              decoration: BoxDecoration(
                color: panel,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Row(
                children: [
                  IconButton(
                    onPressed: busy ? null : _toggleLike,
                    icon: Icon(
                      liked
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      color: liked ? Colors.redAccent : muted,
                    ),
                  ),
                  if (likes > 0)
                    Text(formatCount(likes),
                        style: const TextStyle(color: muted, fontSize: 12)),
                  const SizedBox(width: 6),
                  IconButton(
                    onPressed: busy ? null : _toggleFavorite,
                    icon: Icon(
                      favorite
                          ? Icons.bookmark_rounded
                          : Icons.bookmark_border_rounded,
                      color: favorite ? Colors.white : muted,
                    ),
                  ),
                  IconButton(
                    onPressed: busy ? null : _repost,
                    icon: const Icon(Icons.repeat_rounded, color: muted),
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: _copyLink,
                    icon: const Icon(Icons.link_rounded, color: muted),
                  ),
                  IconButton(
                    onPressed: _complain,
                    icon: const Icon(Icons.flag_outlined, color: muted),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            if (commentsOff)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  'Автор отключил комментарии к этому секрету.',
                  style: TextStyle(color: muted),
                ),
              )
            else
              SizedBox(
                height: 52,
                child: FilledButton.icon(
                  onPressed: _comments,
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black,
                  ),
                  icon: const Icon(Icons.mode_comment_outlined),
                  label: Text(
                    comments > 0
                        ? 'Комментарии (${formatCount(comments)})'
                        : 'Комментировать',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
          ],
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const NeoAppBarTitle('Секрет'),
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

/// Написание секрета: 32–6000 символов, теги, отключение комментариев.
class ComposeSecretScreen extends StatefulWidget {
  const ComposeSecretScreen({super.key});

  @override
  State<ComposeSecretScreen> createState() => _ComposeSecretScreenState();
}

class _ComposeSecretScreenState extends State<ComposeSecretScreen> {
  final textController = TextEditingController();
  final tagController = TextEditingController();
  final Set<String> selected = {};
  List<String> suggestions = [];
  bool commentOff = false;
  bool sending = false;
  bool loadingTags = false;
  String? error;

  @override
  void initState() {
    super.initState();
    _loadTags();
  }

  @override
  void dispose() {
    textController.dispose();
    tagController.dispose();
    super.dispose();
  }

  Future<void> _loadTags() async {
    setState(() => loadingTags = true);
    try {
      final raw = await Api.secretTags();
      final out = <String>[];
      for (final item in raw) {
        final t = item is Map
            ? text(item, ['tag', 'title', 'name', 'text'])
            : (item?.toString() ?? '');
        final clean = t.replaceFirst(RegExp(r'^#'), '').trim();
        if (clean.isNotEmpty && !out.contains(clean)) out.add(clean);
      }
      if (mounted) setState(() => suggestions = out.take(30).toList());
    } catch (_) {
      // Подсказки тегов необязательны — теги можно ввести руками.
    } finally {
      if (mounted) setState(() => loadingTags = false);
    }
  }

  List<String> _manualTags() {
    final raw = tagController.text
        .split(RegExp(r'[,\s]+'))
        .map((s) => s.replaceFirst(RegExp(r'^#'), '').trim())
        .where((s) => s.isNotEmpty);
    return raw.toList();
  }

  Future<void> _publish() async {
    if (sending) return;
    final body = textController.text.trim();
    if (body.length < 32) {
      snack(context, 'Секрет должен быть не короче 32 символов.');
      return;
    }
    if (body.length > 6000) {
      snack(context, 'Секрет не должен быть длиннее 6000 символов.');
      return;
    }
    final tags = <String>[];
    for (final t in [...selected, ..._manualTags()]) {
      if (!tags.contains(t)) tags.add(t);
    }
    if (tags.length > 20) {
      snack(context, 'Можно указать не больше 20 тегов.');
      return;
    }
    setState(() {
      sending = true;
      error = null;
    });
    try {
      final result = await Api.publishSecret(
        body,
        commentOff: commentOff,
        tags: tags,
      );
      if (!mounted) return;
      Navigator.pop(context, result);
    } catch (e) {
      if (mounted) {
        setState(() => error = cleanError(e));
        snack(context, error!);
      }
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final length = textController.text.trim().length;
    return Scaffold(
      appBar: AppBar(
        title: const NeoAppBarTitle('Новый секрет'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: TextButton(
              onPressed: sending ? null : _publish,
              child: Text(sending ? 'Публикуем…' : 'Опубликовать'),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 40),
        children: [
          TextField(
            controller: textController,
            minLines: 8,
            maxLines: 20,
            maxLength: 6000,
            onChanged: (_) => setState(() {}),
            decoration: dec('Напишите то, что не можете сказать вслух…'),
          ),
          const SizedBox(height: 4),
          Text(
            '$length из 6000 · минимум 32 символа',
            style: TextStyle(
              color: length >= 32 ? muted : Colors.orangeAccent,
              fontSize: 11,
            ),
          ),
          const SizedBox(height: 18),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: commentOff,
            onChanged: (v) => setState(() => commentOff = v),
            title: const Text('Отключить комментарии'),
            subtitle: const Text(
              'Секрет нельзя будет обсудить.',
              style: TextStyle(color: muted, fontSize: 12),
            ),
          ),
          const SizedBox(height: 14),
          const Text('Теги',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          const SizedBox(height: 4),
          const Text(
            'До 20 тегов. Выберите из подсказок или введите свои через запятую.',
            style: TextStyle(color: muted, fontSize: 11),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: tagController,
            decoration: dec('Например: грусть, ночь, музыка'),
          ),
          if (loadingTags)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else if (suggestions.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: suggestions
                  .map((tag) => FilterChip(
                        label: Text('#$tag'),
                        selected: selected.contains(tag),
                        onSelected: (v) => setState(() {
                          if (v) {
                            selected.add(tag);
                          } else {
                            selected.remove(tag);
                          }
                        }),
                      ))
                  .toList(),
            ),
          ],
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(error!,
                  style: const TextStyle(color: Colors.orangeAccent)),
            ),
        ],
      ),
    );
  }
}
