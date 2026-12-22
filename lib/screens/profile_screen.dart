import 'package:flutter/material.dart';

import '../api.dart';
import '../util.dart';
import '../widgets/neo_loader.dart';
import '../widgets/post_card.dart';
import 'chat_screen.dart';

/// Профиль другого пользователя: подписка, закладка, блокировка, чат,
/// списки подписчиков и публикации.
class PublicProfile extends StatefulWidget {
  const PublicProfile({super.key, required this.nickname});

  final String nickname;

  @override
  State<PublicProfile> createState() => _PublicProfileState();
}

class _PublicProfileState extends State<PublicProfile> {
  Map<String, dynamic>? profile;
  String? error;
  String? myId;
  bool loading = true;
  bool busy = false;
  bool following = false;
  bool blocked = false;
  bool favorite = false;
  bool isMe = false;
  static const _postsPageSize = 12;
  final List<Map<String, dynamic>> posts = [];
  bool loadingPosts = false;
  bool loadingMorePosts = false;
  bool hasMorePosts = false;
  String? postsError;
  int _postsSeq = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  bool _readFollowing(Map<String, dynamic> u) {
    if (u['canFollow'] != null) {
      // На сайте canFollow == 1 — на пользователя ещё можно подписаться,
      // 0 — подписка уже оформлена.
      return text(u, ['canFollow']) == '0';
    }
    return truthy(pick(u, ['is_follow', 'followed', 'following', 'is_following']));
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        loading = true;
        error = null;
      });
    }
    try {
      try {
        final me = await Api.me();
        myId = pick(me, ['id', 'user_id'])?.toString();
      } catch (_) {
        // Профиль откроется и без своего id.
      }
      final u = await Api.user(widget.nickname);
      if (!mounted) return;
      final id = pick(u, ['id', 'user_id'])?.toString();
      setState(() {
        profile = u;
        following = _readFollowing(u);
        blocked = truthy(u['blocked']);
        favorite = truthy(pick(u, ['favorite', 'is_favorite']));
        isMe = myId != null && id == myId;
      });
      await _loadPosts(reset: true);
    } catch (e) {
      if (mounted) setState(() => error = cleanError(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  /// Публикации профиля: как на сайте, GET /posts?id_user=...&limit&offset.
  Future<void> _loadPosts({bool reset = false}) async {
    final u = profile;
    final id = u == null ? null : pick(u, ['id', 'user_id']);
    if (id == null) return;
    if (!reset && (loadingMorePosts || !hasMorePosts)) return;
    final seq = ++_postsSeq;
    if (mounted) {
      setState(() {
        if (reset) {
          loadingPosts = true;
          loadingMorePosts = false;
          postsError = null;
        } else {
          loadingMorePosts = true;
        }
      });
    }
    try {
      final raw = await Api.userPosts(
        id,
        limit: _postsPageSize,
        offset: reset ? 0 : posts.length,
      );
      final list = raw.whereType<Map>().map(asMap).toList();
      if (!mounted || seq != _postsSeq) return;
      setState(() {
        if (reset) {
          posts.clear();
          hasMorePosts = false;
        }
        final known = posts.map(postId).toSet();
        final fresh = list.where((p) => !known.contains(postId(p))).toList();
        posts.addAll(fresh);
        hasMorePosts = list.length >= _postsPageSize && fresh.isNotEmpty;
      });
    } catch (e) {
      if (!mounted || seq != _postsSeq) return;
      if (reset) {
        setState(() => postsError = cleanError(e));
      } else {
        snack(context, cleanError(e));
      }
    } finally {
      if (mounted && seq == _postsSeq) {
        setState(() {
          loadingPosts = false;
          loadingMorePosts = false;
        });
      }
    }
  }

  Future<void> _toggleFollow() async {
    final u = profile;
    if (u == null || busy) return;
    final id = pick(u, ['id', 'user_id']);
    if (id == null) {
      snack(context, 'В профиле нет ID пользователя.');
      return;
    }
    setState(() => busy = true);
    try {
      if (following) {
        await Api.unfollow(id);
      } else {
        await Api.follow(id);
      }
      if (mounted) {
        setState(() {
          following = !following;
          if (profile != null) {
            profile!['canFollow'] = following ? 0 : 1;
          }
        });
      }
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _toggleFavorite() async {
    final u = profile;
    if (u == null || busy) return;
    final id = pick(u, ['id', 'user_id']);
    if (id == null) return;
    setState(() => busy = true);
    try {
      if (favorite) {
        await Api.unfavoriteUser(id);
      } else {
        await Api.favoriteUser(id);
      }
      if (mounted) setState(() => favorite = !favorite);
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _toggleBlock() async {
    final u = profile;
    if (u == null || busy) return;
    final id = pick(u, ['id', 'user_id']);
    if (id == null) return;
    if (!blocked) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: panel,
          title: Text('Заблокировать @${text(u, ['nickname'], widget.nickname)}?'),
          content: const Text(
              'Пользователь больше не сможет писать вам и видеть ваш профиль.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Заблокировать'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    setState(() => busy = true);
    try {
      if (blocked) {
        await Api.unblockUser(id);
      } else {
        await Api.blockUser(id);
      }
      if (mounted) {
        setState(() => blocked = !blocked);
        snack(context, blocked ? 'Пользователь заблокирован.' : 'Пользователь разблокирован.');
        _load();
      }
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _complain() async {
    final u = profile;
    if (u == null) return;
    final id = pick(u, ['id', 'user_id']);
    if (id == null) return;
    final type = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: panel,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Пожаловаться на профиль',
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
      await Api.complaintUser(id, type: type);
      if (mounted) snack(context, 'Жалоба отправлена.');
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    }
  }

  void _openList(String title, Future<List<dynamic>> Function() loader) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => UserListScreen(title: title, loader: loader),
      ),
    );
  }

  void _openChat() {
    final u = profile;
    if (u == null) return;
    final id = pick(u, ['id', 'user_id']);
    final nick = text(u, ['nickname'], widget.nickname);
    final name = text(u, ['name'], nick);
    final circleId = text(u, ['id_circle'], '0');
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChatScreen(
          circleId: circleId.isNotEmpty && circleId != '0' ? circleId : 0,
          recipientId: circleId.isNotEmpty && circleId != '0' ? null : id,
          title: name.isEmpty ? nick : name,
          peerNickname: nick.isEmpty ? null : nick,
          peerName: name.isEmpty ? nick : name,
          peerAvatar: avatarUrl(u),
          onlineLabel: onlineCount(u) > 0 ? 'в сети' : null,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final u = profile;
    Widget body;
    if (u == null && loading) {
      body = const Center(child: NeoLoader(height: 108));
    } else if (u == null) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(error ?? 'Профиль не загрузился.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: muted)),
              const SizedBox(height: 12),
              OutlinedButton(onPressed: _load, child: const Text('Повторить')),
            ],
          ),
        ),
      );
    } else {
      body = _body(u);
    }
    return Scaffold(
      appBar: AppBar(
        title: Text('@${widget.nickname}'),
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

  Widget _statValue(Map<String, dynamic> u, List<String> keys) {
    final v = pick(u, keys);
    if (v == null) {
      return const Text('—',
          style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800));
    }
    if (v is List) {
      return Text('${v.length}',
          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800));
    }
    return Text(v.toString(),
        style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800));
  }

  Widget _body(Map<String, dynamic> u) {
    final nick = text(u, ['nickname'], widget.nickname);
    final name = text(u, ['name'], nick);
    final id = pick(u, ['id', 'user_id']);
    final about = text(u, ['about', 'bio']);
    final url = text(u, ['url']);
    final poem = asMap(u['poem']);
    final tags = tagsOf(u);
    final canWrite = !blocked && !isMe && text(u, ['can_write'], '1') != '0';
    final closed = truthy(u['privacy']);
    final inCircle = truthy(u['in_circle']);
    // Как на сайте: владелец кружка не может пожаловаться на участника
    // и заблокировать его из профиля.
    final owner = inCircle && text(u, ['user_role'], '0') == '0';

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(22, 18, 22, 40),
        children: [
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(error!,
                  style: const TextStyle(color: Colors.orangeAccent, fontSize: 12)),
            ),
          Center(
            child: avatar(name, radius: 46, fontSize: 30, url: avatarUrl(u)),
          ),
          const SizedBox(height: 14),
          Center(
            child: Text(
              name,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w800),
            ),
          ),
          Center(
            child: Text('@$nick', style: const TextStyle(color: muted)),
          ),
          if (about.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              about,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, height: 1.5),
            ),
          ],
          if (url.isNotEmpty) ...[
            const SizedBox(height: 8),
            Center(
              child: Text(
                url,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.lightBlueAccent,
                  fontSize: 12,
                ),
              ),
            ),
          ],
          if (tags.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: tags
                  .map((t) => Text('#$t',
                      style: const TextStyle(
                          color: Colors.lightBlueAccent, fontSize: 12)))
                  .toList(),
            ),
          ],
          const SizedBox(height: 22),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _statColumn('Подписчики', _statValue(u, ['followers', 'followers_count'])),
              _statColumn('Подписки',
                  _statValue(u, ['follow', 'follow_count', 'following_count'])),
              _statColumn('Публикации', _statValue(u, ['posts_count', 'posts'])),
            ],
          ),
          const SizedBox(height: 22),
          if (!isMe) ...[
            if (blocked)
              SizedBox(
                height: 50,
                child: OutlinedButton.icon(
                  onPressed: busy ? null : _toggleBlock,
                  icon: const Icon(Icons.lock_open_rounded, size: 18),
                  label: const Text('Разблокировать'),
                ),
              )
            else ...[
              SizedBox(
                height: 50,
                child: FilledButton(
                  onPressed: busy ? null : _toggleFollow,
                  style: FilledButton.styleFrom(
                    backgroundColor: following ? Colors.white12 : Colors.white,
                    foregroundColor: following ? Colors.white : Colors.black,
                  ),
                  child: Text(
                    busy
                        ? 'Подождите…'
                        : following
                            ? 'Отписаться'
                            : 'Подписаться',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              if (canWrite)
                SizedBox(
                  height: 48,
                  child: OutlinedButton.icon(
                    onPressed: _openChat,
                    icon: const Icon(Icons.mail_outline_rounded, size: 18),
                    label: Text(
                      closed || inCircle ? 'Написать в кружке' : 'Написать',
                    ),
                  ),
                ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: busy ? null : _toggleFavorite,
                      icon: Icon(
                        favorite
                            ? Icons.bookmark_rounded
                            : Icons.bookmark_border_rounded,
                        size: 18,
                      ),
                      label: Text(favorite ? 'В закладках' : 'В закладки'),
                    ),
                  ),
                  if (!owner) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: busy ? null : _toggleBlock,
                        icon: const Icon(Icons.block_rounded, size: 18),
                        label: const Text('Блокировать'),
                      ),
                    ),
                  ],
                ],
              ),
            ],
            if (!owner) ...[
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _complain,
                  icon: const Icon(Icons.flag_outlined, size: 16, color: muted),
                  label: const Text('Пожаловаться',
                      style: TextStyle(color: muted, fontSize: 12)),
                ),
              ),
            ],
          ],
          if (id != null) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => _openList('Подписчики', () => Api.followers(id)),
                    child: const Text('Подписчики'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => _openList('Подписки', () => Api.following(id)),
                    child: const Text('Подписки'),
                  ),
                ),
              ],
            ),
          ],
          if (poem.isNotEmpty && text(poem, ['poem']).isNotEmpty) ...[
            const SizedBox(height: 24),
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: panel,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (text(poem, ['title']).isNotEmpty)
                    Text(text(poem, ['title']),
                        style: const TextStyle(fontWeight: FontWeight.w800)),
                  if (text(poem, ['author']).isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(text(poem, ['author']),
                          style: const TextStyle(color: muted, fontSize: 12)),
                    ),
                  const SizedBox(height: 10),
                  Text(text(poem, ['poem']),
                      style: const TextStyle(height: 1.6, color: Colors.white70)),
                ],
              ),
            ),
          ],
          if (id != null) ...[
            const SizedBox(height: 24),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Публикации',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                ),
                if (loadingPosts && posts.isNotEmpty)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            ..._postsWidgets(),
          ],
        ],
      ),
    );
  }

  List<Widget> _postsWidgets() {
    final out = <Widget>[];
    if (loadingPosts && posts.isEmpty) {
      return const [
        Padding(
          padding: EdgeInsets.symmetric(vertical: 18),
          child: Center(child: NeoLoader(height: 84, caption: 'публикации')),
        ),
      ];
    }
    if (postsError != null && posts.isEmpty) {
      return [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: panel,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Публикации не загрузились',
                  style: TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              Text(postsError!,
                  style: const TextStyle(color: muted, fontSize: 12)),
              TextButton(
                onPressed: () => _loadPosts(reset: true),
                child: const Text('Повторить'),
              ),
            ],
          ),
        ),
      ];
    }
    if (posts.isEmpty) {
      return const [
        Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Text('Публикаций пока нет.', style: TextStyle(color: muted)),
        ),
      ];
    }
    for (final p in posts) {
      final pid = postId(p);
      out.add(PostCard(
        key: ValueKey('profile-$pid'),
        post: p,
        myId: myId,
        onDeleted: () {
          if (mounted) {
            setState(() => posts.removeWhere((x) => postId(x) == pid));
          }
        },
        onChanged: () {},
      ));
    }
    if (hasMorePosts) {
      out.add(Center(
        child: TextButton(
          onPressed: loadingMorePosts ? null : () => _loadPosts(),
          child: Text(loadingMorePosts ? 'Загружаем…' : 'Показать ещё'),
        ),
      ));
    }
    return out;
  }

  Widget _statColumn(String label, Widget value) => Column(
        children: [
          value,
          Text(label, style: const TextStyle(fontSize: 11, color: muted)),
        ],
      );
}

Widget statColumn(String label, dynamic value) => Column(
      children: [
        Text(
          value is List ? '${value.length}' : (value?.toString() ?? '—'),
          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
        ),
        Text(label, style: const TextStyle(fontSize: 11, color: muted)),
      ],
    );

/// Список пользователей (подписчики / подписки / заблокированные).
class UserListScreen extends StatefulWidget {
  const UserListScreen({super.key, required this.title, required this.loader});

  final String title;
  final Future<List<dynamic>> Function() loader;

  @override
  State<UserListScreen> createState() => _UserListScreenState();
}

class _UserListScreenState extends State<UserListScreen> {
  List<Map<String, dynamic>> users = [];
  bool loading = true;
  String? error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        loading = true;
        error = null;
      });
    }
    try {
      final raw = await widget.loader();
      if (!mounted) return;
      setState(() {
        users = raw
            .whereType<Map>()
            .map((item) => asMap(item['user'] is Map ? item['user'] : item))
            .toList();
      });
    } catch (e) {
      if (mounted) setState(() => error = cleanError(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (loading) {
      body = const Center(child: NeoLoader(height: 108));
    } else if (error != null) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(error!, textAlign: TextAlign.center,
                  style: const TextStyle(color: muted)),
              const SizedBox(height: 10),
              OutlinedButton(onPressed: _load, child: const Text('Повторить')),
            ],
          ),
        ),
      );
    } else if (users.isEmpty) {
      body = const Center(
        child: Text('Здесь пока никого.', style: TextStyle(color: muted)),
      );
    } else {
      body = RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: users.map((u) {
            final nick = text(u, ['nickname']);
            final name = text(u, ['name'], nick.isEmpty ? 'Пользователь' : nick);
            return ListTile(
              leading: avatar(name, url: avatarUrl(u)),
              title: Text(name),
              subtitle: nick.isEmpty
                  ? null
                  : Text('@$nick', style: const TextStyle(color: muted)),
              onTap: nick.isEmpty
                  ? null
                  : () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => PublicProfile(nickname: nick),
                        ),
                      ),
            );
          }).toList(),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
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
