import 'package:flutter/material.dart';

import '../api.dart';
import '../util.dart';

/// Профиль другого пользователя: подписка, отписка, списки.
class PublicProfile extends StatefulWidget {
  const PublicProfile({super.key, required this.nickname});

  final String nickname;

  @override
  State<PublicProfile> createState() => _PublicProfileState();
}

class _PublicProfileState extends State<PublicProfile> {
  Map<String, dynamic>? profile;
  String? error;
  bool busy = false;
  bool following = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final u = await Api.user(widget.nickname);
      if (!mounted) return;
      setState(() {
        profile = u;
        following = truthy(
          pick(u, ['is_follow', 'followed', 'following', 'is_following']),
        );
      });
    } catch (e) {
      if (mounted) setState(() => error = cleanError(e));
    }
  }

  Future<void> _toggleFollow() async {
    final id = pick(profile!, ['id', 'user_id']);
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
      if (mounted) setState(() => following = !following);
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    } finally {
      if (mounted) setState(() => busy = false);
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

  @override
  Widget build(BuildContext context) {
    final u = profile;
    return Scaffold(
      appBar: AppBar(title: Text('@${widget.nickname}')),
      body: u == null
          ? Center(
              child: Text(
                error ?? 'Загружаем профиль…',
                style: const TextStyle(color: muted),
              ),
            )
          : _body(u),
    );
  }

  Widget _body(Map<String, dynamic> u) {
    final name = text(u, ['name'], widget.nickname);
    final id = pick(u, ['id', 'user_id']);
    final poem = asMap(u['poem']);
    return ListView(
      padding: const EdgeInsets.all(22),
      children: [
        Center(child: avatar(name, radius: 45, fontSize: 30, url: avatarUrl(u))),
        const SizedBox(height: 16),
        Center(
          child: Text(name,
              style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w800)),
        ),
        Center(
          child: Text('@${text(u, ['nickname'], widget.nickname)}',
              style: const TextStyle(color: muted)),
        ),
        const SizedBox(height: 16),
        Text(text(u, ['about', 'bio']),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70, height: 1.5)),
        const SizedBox(height: 22),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            statColumn('Подписчики', u['followers']),
            statColumn('Подписки', u['follow']),
            statColumn('Публикации', u['posts_count']),
          ],
        ),
        const SizedBox(height: 22),
        FilledButton(
          onPressed: busy ? null : _toggleFollow,
          style: FilledButton.styleFrom(
            backgroundColor: following ? panel : Colors.white,
            foregroundColor: following ? Colors.white : Colors.black,
          ),
          child: Text(busy
              ? 'Подождите…'
              : following
                  ? 'Отписаться'
                  : 'Подписаться'),
        ),
        if (id != null) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () =>
                      _openList('Подписчики', () => Api.followers(id)),
                  child: const Text('Подписчики'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton(
                  onPressed: () =>
                      _openList('Подписки', () => Api.following(id)),
                  child: const Text('Подписки'),
                ),
              ),
            ],
          ),
        ],
        if (poem.isNotEmpty && text(poem, ['poem']).isNotEmpty) ...[
          const SizedBox(height: 26),
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: panel,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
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
      ],
    );
  }
}

Widget statColumn(String label, dynamic value) => Column(
      children: [
        Text(value?.toString() ?? '—',
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
        Text(label, style: const TextStyle(fontSize: 11, color: muted)),
      ],
    );

/// Список пользователей (подписчики / подписки).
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
      body = const Center(child: CircularProgressIndicator());
    } else if (error != null) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(error!, style: const TextStyle(color: muted)),
        ),
      );
    } else if (users.isEmpty) {
      body = const Center(
        child: Text('Здесь пока никого.', style: TextStyle(color: muted)),
      );
    } else {
      body = ListView(
        children: users.map((u) {
          final nick = text(u, ['nickname']);
          final name = text(u, ['name'], nick);
          return ListTile(
            leading: avatar(name, url: avatarUrl(u)),
            title: Text(name),
            subtitle: Text('@$nick', style: const TextStyle(color: muted)),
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
      );
    }
    return Scaffold(appBar: AppBar(title: Text(widget.title)), body: body);
  }
}
