import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'dart:io';

import '../api.dart';
import '../util.dart';
import '../widgets/post_card.dart';
import 'circles_screen.dart';
import 'edit_profile_screen.dart';
import 'login_screen.dart';
import 'profile_screen.dart';
import 'search_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const pageSize = 20;

  int tab = 0;
  int limit = pageSize;
  Map<String, dynamic>? me;
  List<dynamic> posts = [];
  List<dynamic> events = [];
  bool loading = true;
  String? feedError;

  String? get myId => me == null ? null : pick(me!, ['id', 'user_id'])?.toString();

  @override
  void initState() {
    super.initState();
    refresh();
  }

  /// Профиль, лента и уведомления грузятся независимо: сбой одного
  /// маршрута не ломает остальные.
  Future<void> refresh({bool keepLimit = false}) async {
    if (!keepLimit) limit = pageSize;
    setState(() {
      loading = true;
      feedError = null;
    });
    try {
      final u = await Api.me();
      if (mounted) setState(() => me = u);
    } catch (e) {
      if (e is ApiException && e.isAuth) {
        await _logout();
        return;
      }
    }
    try {
      final f = await Api.feed(limit: limit);
      if (mounted) setState(() => posts = f);
    } catch (e) {
      if (mounted) setState(() => feedError = cleanError(e));
    }
    try {
      final n = await Api.notifications();
      if (mounted) setState(() => events = n);
    } catch (_) {
      // Уведомления вторичны — молча оставляем прежний список.
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> _logout() async {
    await Api.logout();
    if (!mounted) return;
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (_) => false,
    );
  }

  void _push(Widget page) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(
            'neo.',
            style: GoogleFonts.manrope(
              fontWeight: FontWeight.w900,
              fontSize: 29,
              letterSpacing: -2.5,
            ),
          ),
          actions: [
            IconButton(
              onPressed: () => _push(const SearchScreen()),
              icon: const Icon(Icons.search_rounded),
            ),
            IconButton(
              onPressed: refresh,
              icon: const Icon(Icons.refresh_rounded),
            ),
            PopupMenuButton<String>(
              onSelected: (v) {
                if (v == 'logout') _logout();
                if (v == 'about') {
                  showAboutDialog(
                    context: context,
                    applicationName: 'Grustnogram Neo',
                    applicationVersion: '0.6.0',
                    children: const [
                      Text('Неофициальный независимый клиент Grustnogram.'),
                    ],
                  );
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'about', child: Text('О приложении')),
                PopupMenuItem(value: 'logout', child: Text('Выйти')),
              ],
            ),
          ],
        ),
        body: IndexedStack(
          index: tab,
          children: [_feed(), _events(), const CirclesTab(), _profile()],
        ),
        floatingActionButton: FloatingActionButton(
          onPressed: _compose,
          backgroundColor: Colors.white,
          foregroundColor: Colors.black,
          child: const Icon(Icons.add_rounded),
        ),
        bottomNavigationBar: NavigationBar(
          backgroundColor: const Color(0xFF111111),
          indicatorColor: Colors.white12,
          selectedIndex: tab,
          onDestinationSelected: (v) => setState(() => tab = v),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.dynamic_feed_outlined),
              selectedIcon: Icon(Icons.dynamic_feed),
              label: 'Лента',
            ),
            NavigationDestination(
              icon: Icon(Icons.notifications_none),
              selectedIcon: Icon(Icons.notifications),
              label: 'События',
            ),
            NavigationDestination(
              icon: Icon(Icons.forum_outlined),
              selectedIcon: Icon(Icons.forum),
              label: 'Кружки',
            ),
            NavigationDestination(
              icon: Icon(Icons.person_outline),
              selectedIcon: Icon(Icons.person),
              label: 'Профиль',
            ),
          ],
        ),
      );

  // ---------- лента ----------

  Widget _feed() => RefreshIndicator(
        onRefresh: refresh,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 100),
          children: [
            const Text('Место, где можно быть собой.',
                style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
            const SizedBox(height: 5),
            const Text('Без лишнего шума.', style: TextStyle(color: muted)),
            const SizedBox(height: 22),
            if (loading && posts.isEmpty)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(30),
                  child: CircularProgressIndicator(),
                ),
              ),
            if (feedError != null)
              _errorCard('Лента не загрузилась', feedError!, refresh),
            if (!loading && feedError == null && posts.isEmpty)
              const Padding(
                padding: EdgeInsets.all(30),
                child: Text('Пока здесь тихо.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: muted)),
              ),
            ...posts.whereType<Map>().map((raw) {
              final p = Map<String, dynamic>.from(raw);
              final id = postId(p);
              return PostCard(
                key: ValueKey(id.isEmpty ? p.hashCode : id),
                post: p,
                myId: myId,
                onDeleted: () => setState(() => posts.removeWhere(
                    (x) => x is Map && postId(x) == id)),
              );
            }),
            if (posts.length >= limit && feedError == null)
              Center(
                child: TextButton(
                  onPressed: loading
                      ? null
                      : () {
                          limit += pageSize;
                          refresh(keepLimit: true);
                        },
                  child: const Text('Показать ещё'),
                ),
              ),
          ],
        ),
      );

  // ---------- события ----------

  Widget _events() => RefreshIndicator(
        onRefresh: refresh,
        child: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            const Text('События',
                style: TextStyle(fontSize: 25, fontWeight: FontWeight.w800)),
            const SizedBox(height: 18),
            if (events.isEmpty)
              const Padding(
                padding: EdgeInsets.all(28),
                child: Text('Пока никаких новостей.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: muted)),
              ),
            ...events.map(_eventTile),
          ],
        ),
      );

  Widget _eventTile(dynamic raw) {
    final item = asMap(raw);
    final d = asMap(item['data']);
    final type = text(item, ['type']);
    final nick = text(d, ['nickname'], 'Кто-то');
    final follow = type == 'follow';
    final label = follow
        ? '$nick теперь подписан на тебя'
        : type == 'like'
            ? '$nick разбил сердечко твоей публикации'
            : 'Новое событие от $nick';
    final unread = text(d, ['read'], '1') == '0';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(16),
      ),
      child: InkWell(
        onTap: d['nickname'] == null
            ? null
            : () => _push(PublicProfile(nickname: nick)),
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: Colors.white10,
              child: Icon(
                  follow ? Icons.person_add_alt_1 : Icons.heart_broken_outlined),
            ),
            const SizedBox(width: 12),
            Expanded(child: Text(label, style: const TextStyle(height: 1.4))),
            if (unread) const CircleAvatar(radius: 4, backgroundColor: Colors.white),
          ],
        ),
      ),
    );
  }

  // ---------- профиль ----------

  Widget _profile() {
    final u = me;
    if (u == null) return const Center(child: CircularProgressIndicator());
    final name = text(u, ['name', 'nickname'], 'Мой профиль');
    final id = pick(u, ['id', 'user_id']);
    return ListView(
      padding: const EdgeInsets.all(22),
      children: [
        const SizedBox(height: 25),
        Center(child: avatar(name, radius: 48, fontSize: 32, url: avatarUrl(u))),
        const SizedBox(height: 16),
        Center(
          child: Text(name,
              style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w800)),
        ),
        Center(
          child: Text('@${text(u, ['nickname'])}',
              style: const TextStyle(color: muted)),
        ),
        const SizedBox(height: 14),
        Text(text(u, ['about', 'bio']),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70, height: 1.5)),
        const SizedBox(height: 24),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            statColumn('Подписчики', u['followers']),
            statColumn('Подписки', u['follow']),
            statColumn('Публикации', u['posts_count']),
          ],
        ),
        const SizedBox(height: 28),
        OutlinedButton.icon(
          onPressed: () async {
            final saved = await Navigator.push<bool>(
              context,
              MaterialPageRoute(builder: (_) => EditProfileScreen(me: u)),
            );
            if (saved == true) {
              if (mounted) snack(context, 'Профиль сохранён.');
              await refresh();
            }
          },
          icon: const Icon(Icons.edit_outlined),
          label: const Text('Редактировать профиль'),
        ),
        if (id != null) ...[
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () => _push(UserListScreen(
              title: 'Подписчики',
              loader: () => Api.followers(id),
            )),
            icon: const Icon(Icons.people_outline),
            label: const Text('Мои подписчики'),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () => _push(UserListScreen(
              title: 'Подписки',
              loader: () => Api.following(id),
            )),
            icon: const Icon(Icons.person_add_alt_outlined),
            label: const Text('Мои подписки'),
          ),
        ],
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: () => _push(const SearchScreen()),
          icon: const Icon(Icons.search),
          label: const Text('Найти человека'),
        ),
      ],
    );
  }

  Widget _errorCard(String title, String message, VoidCallback retry) =>
      Container(
        padding: const EdgeInsets.all(17),
        decoration: BoxDecoration(
          color: panel,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.info_outline, color: muted),
            const SizedBox(height: 10),
            Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 7),
            Text(message, style: const TextStyle(color: muted, fontSize: 12)),
            TextButton(onPressed: retry, child: const Text('Повторить')),
          ],
        ),
      );

  // ---------- новая публикация ----------

  Future<void> _compose() async {
    final photo = await ImagePicker()
        .pickImage(source: ImageSource.gallery, imageQuality: 90);
    if (photo == null || !mounted) return;
    final caption = TextEditingController();
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: panel,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          20,
          20,
          MediaQuery.of(ctx).viewInsets.bottom + 22,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Новая публикация',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Image.file(
                File(photo.path),
                height: 230,
                width: double.infinity,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: caption,
              maxLines: 4,
              maxLength: 500,
              decoration: dec('О чём молчишь сегодня?'),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: Colors.black,
                ),
                child: const Text('ОПУБЛИКОВАТЬ'),
              ),
            ),
          ],
        ),
      ),
    );
    final text0 = caption.text.trim();
    caption.dispose();
    if (ok != true || !mounted) return;
    snack(context, 'Загружаем фотографию…');
    try {
      final url = await Api.uploadPhoto(photo);
      await Api.publish(url, text0);
      await refresh();
      if (mounted) snack(context, 'Публикация отправлена.');
    } catch (e) {
      if (mounted) snack(context, 'Не удалось опубликовать: ${cleanError(e)}');
    }
  }
}
