import 'package:flutter/material.dart';

import '../api.dart';
import '../util.dart';
import '../widgets/app_text_scale.dart';
import '../widgets/post_card.dart';
import 'profile_screen.dart';
import 'secrets_screen.dart';

/// Глобальный поиск: люди (`GET /users?q=`), публикации (`GET /posts?q=`)
/// и секреты (`GET /secrets?q=`). Если сервер не нашёл человека по части
/// имени, пробуем точный запрос `GET /users/{nickname}`.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final controller = TextEditingController();
  List<Map<String, dynamic>> people = [];
  List<Map<String, dynamic>> posts = [];
  List<Map<String, dynamic>> secrets = [];
  bool busy = false;
  bool searched = false;
  String? error;
  String? myId;

  @override
  void initState() {
    super.initState();
    _loadMe();
  }

  Future<void> _loadMe() async {
    try {
      final u = await Api.me();
      if (mounted) myId = pick(u, ['id', 'user_id'])?.toString();
    } catch (_) {
      // Поиск и открытие карточек работают и без id.
    }
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final raw = controller.text.trim();
    if (raw.isEmpty || busy) return;
    FocusScope.of(context).unfocus();
    final userQuery = raw.replaceFirst(RegExp(r'^@'), '');
    setState(() {
      busy = true;
      error = null;
      searched = false;
      people = [];
      posts = [];
      secrets = [];
    });
    var users = <Map<String, dynamic>>[];
    var foundPosts = <Map<String, dynamic>>[];
    var foundSecrets = <Map<String, dynamic>>[];
    String? usersError;
    String? postsError;
    String? secretsError;
    await Future.wait([
      () async {
        try {
          final list = await Api.searchUsers(userQuery);
          users = list.whereType<Map>().map(asMap).toList();
        } catch (e) {
          usersError = cleanError(e);
        }
        if (users.isEmpty && userQuery.isNotEmpty) {
          try {
            final u = await Api.user(userQuery);
            if (u.isNotEmpty) users = [u];
          } catch (_) {
            // Если и точный поиск не сработал, покажем исходную ошибку.
          }
        }
      }(),
      () async {
        try {
          final list = await Api.searchPosts(raw, limit: 30);
          foundPosts = list.whereType<Map>().map(asMap).toList();
        } catch (e) {
          postsError = cleanError(e);
        }
      }(),
      () async {
        try {
          final list = await Api.secrets(q: raw, limit: 30);
          foundSecrets = list.whereType<Map>().map(asMap).toList();
        } catch (e) {
          secretsError = cleanError(e);
        }
      }(),
    ]);
    if (!mounted) return;
    final allEmpty =
        users.isEmpty && foundPosts.isEmpty && foundSecrets.isEmpty;
    setState(() {
      people = users;
      posts = foundPosts;
      secrets = foundSecrets;
      error = allEmpty
          ? (usersError ?? postsError ?? secretsError)
          : null;
      searched = true;
      busy = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final hasResults = people.isNotEmpty || posts.isNotEmpty || secrets.isNotEmpty;
    return Scaffold(
      appBar: AppBar(title: const NeoAppBarTitle('Поиск')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: controller,
                    autocorrect: false,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _search(),
                    decoration: dec('Люди, публикации, секреты…'),
                  ),
                ),
                IconButton(
                  onPressed: busy ? null : _search,
                  icon: const Icon(Icons.search),
                ),
              ],
            ),
          ),
          if (busy) const LinearProgressIndicator(),
          Expanded(
            child: !searched
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'Введите имя или ник, слово из публикации или секрета — '
                        'найдём людей, записи и секреты.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: muted, height: 1.5),
                      ),
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: _search,
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.only(bottom: 32),
                      children: [
                        if (!hasResults)
                          Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              error ?? 'Ничего не нашли. Попробуйте другое слово.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: error == null
                                    ? muted
                                    : Colors.orangeAccent,
                                height: 1.5,
                              ),
                            ),
                          ),
                        if (people.isNotEmpty) ...[
                          _header('Люди', people.length),
                          ...people.map(_personTile),
                        ],
                        if (posts.isNotEmpty) ...[
                          _header('Публикации', posts.length),
                          ...posts.map(_postTile),
                        ],
                        if (secrets.isNotEmpty) ...[
                          _header('Секреты', secrets.length),
                          ...secrets.map(_secretTile),
                        ],
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _header(String title, int count) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
        child: Row(
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '$count',
              style: const TextStyle(
                color: muted,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      );

  Widget _personTile(Map<String, dynamic> u) {
    final nick = text(u, ['nickname']);
    final name = text(
      u,
      ['name'],
      nick.isEmpty ? 'Пользователь' : nick,
    );
    return ListTile(
      leading: avatar(name, url: avatarUrl(u)),
      title: Text(name),
      subtitle: nick.isEmpty
          ? null
          : Text('@$nick', style: const TextStyle(color: muted)),
      trailing: const Icon(Icons.chevron_right),
      onTap: nick.isEmpty
          ? null
          : () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => PublicProfile(nickname: nick),
                ),
              ),
    );
  }

  Widget _postTile(Map<String, dynamic> post) {
    final author = asMap(post['user']);
    final nick = text(post, ['nickname'], text(author, ['nickname']));
    final name = text(
      author,
      ['name'],
      text(post, ['name'], nick.isEmpty ? 'Пользователь' : nick),
    );
    final body = text(post, ['text', 'caption']);
    final slug = text(post, ['url']);
    final likes = likesCount(post);
    return ListTile(
      leading: avatar(name, url: avatarUrl(author)),
      title: Text(
        nick.isEmpty ? name : '$name · @$nick',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
      ),
      subtitle: body.isEmpty
          ? null
          : Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                body,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(height: 1.35),
              ),
            ),
      trailing: likes > 0
          ? Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.favorite_border_rounded, size: 16, color: muted),
                const SizedBox(height: 2),
                Text(
                  formatCount(likes),
                  style: const TextStyle(fontSize: 11, color: muted),
                ),
              ],
            )
          : null,
      onTap: slug.isEmpty
          ? null
          : () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => PostDetailScreen(
                    url: slug,
                    initial: post,
                    myId: myId,
                  ),
                ),
              ),
    );
  }

  Widget _secretTile(Map<String, dynamic> s) {
    final body = text(s, ['secret', 'text', 'message']);
    final slug = text(s, ['url']);
    final author = asMap(s['user']);
    final nick = text(author, ['nickname'], text(s, ['nickname']));
    final likes = likesCount(s);
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: soft,
        child: const Icon(Icons.lock_outline_rounded, size: 18, color: muted),
      ),
      title: Text(
        body.isEmpty ? 'Секрет' : body,
        maxLines: 4,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 14, height: 1.35),
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
          [
            if (nick.isNotEmpty) '@$nick',
            if (likes > 0) '♥ $likes',
          ].join(' · '),
          style: const TextStyle(color: muted, fontSize: 11),
        ),
      ),
      onTap: slug.isEmpty
          ? null
          : () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => SecretDetailScreen(
                    url: slug,
                    initial: s,
                  ),
                ),
              ),
    );
  }
}
