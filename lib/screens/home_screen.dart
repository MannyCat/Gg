import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';

import '../api.dart';
import '../app_info.dart';
import '../outbox.dart';
import '../realtime.dart';
import '../updates.dart';
import '../util.dart';
import '../widgets/app_spinner.dart';
import '../widgets/post_card.dart';
import '../widgets/update_ui.dart';
import 'chat_screen.dart';
import 'circles_screen.dart';
import 'edit_profile_screen.dart';
import 'login_screen.dart';
import 'posts_list_screen.dart';
import 'profile_screen.dart';
import 'search_screen.dart';
import 'secrets_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const pageSize = 20;
  static const feedTabs = <MapEntry<String, String>>[
    MapEntry('warm', 'Тёплое'),
    MapEntry('new', 'Новое'),
    MapEntry('own', 'Моё'),
    MapEntry('hell', 'Неизведанное'),
    MapEntry('grustober', 'Грустябрь'),
  ];

  /// Грустные названия месяцев для строки рядом с «neo.».
  /// Порядок строго по номерам месяцев: январь … декабрь.
  static const sadMonths = <String>[
    'Леньварь',
    'Депресняль',
    'Мрарт',
    'Сопрель',
    'Рыдай',
    'Плакунь',
    'Грустюль',
    'Августь',
    'Грустябрь',
    'Плактябрь',
    'Грустноябрь',
    'Отчаябрь',
  ];

  int tab = 0;
  String feedTab = 'warm';

  Map<String, dynamic>? me;
  String? meError;
  bool loadingMe = true;

  List<Map<String, dynamic>> posts = [];
  Object? cursor;
  bool loadingFeed = true;
  bool loadingMore = false;
  bool hasMore = false;
  String? feedError;

  static const profilePageSize = 12;
  final List<Map<String, dynamic>> profilePosts = [];
  bool loadingProfilePosts = false;
  bool loadingMoreProfilePosts = false;
  bool hasMoreProfilePosts = false;
  String? profilePostsError;
  int _profilePostsSeq = 0;

  List<Map<String, dynamic>> events = [];
  bool loadingEvents = false;

  final secretsKey = GlobalKey<SecretsTabState>();

  NeoRelease? availableUpdate;
  bool _updateDismissed = false;
  bool _updatePromptShown = false;
  bool _checkingUpdates = false;

  String? get myId =>
      me == null ? null : pick(me!, ['id', 'user_id'])?.toString();

  Timer? _monthTimer;
  Timer? _outboxTimer;
  VoidCallback? _inboxUnsub;
  String? _inboxUserId;
  String _lastNotificationKey = '';
  DateTime _lastNotificationAt = DateTime.fromMillisecondsSinceEpoch(0);

  String _sadMonthLabel() {
    final month = DateTime.now().month;
    return sadMonths[month - 1];
  }

  void _scheduleMonthSwitch() {
    _monthTimer?.cancel();
    final now = DateTime.now();
    final next = DateTime(now.year, now.month + 1);
    // Запас в секунду, чтобы после полуночи наступил уже новый месяц.
    final wait = next.difference(now) + const Duration(seconds: 1);
    _monthTimer = Timer(wait, () {
      if (!mounted) return;
      setState(() {});
      _scheduleMonthSwitch();
    });
  }

  @override
  void initState() {
    super.initState();
    _scheduleMonthSwitch();
    _refreshFeed();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _checkUpdates(silent: true);
    });
    // Очередь офлайн-отправки: пробуем отправить при запуске и периодически.
    Outbox.flush().then((sent) {
      if (sent > 0 && mounted) _refreshFeed();
    });
    _outboxTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (neoOutboxCount.value > 0) {
        Outbox.flush().then((sent) {
          if (sent > 0 && mounted) _refreshFeed();
        });
      }
    });
  }

  @override
  void dispose() {
    _monthTimer?.cancel();
    _outboxTimer?.cancel();
    _inboxUnsub?.call();
    super.dispose();
  }

  // ---------- realtime и уведомления о новых сообщениях ----------

  void _bindInbox() {
    final id = myId;
    if (id == null || id.isEmpty || _inboxUserId == id) return;
    _inboxUnsub?.call();
    _inboxUserId = id;
    _inboxUnsub = Realtime.instance.watchInbox(id, _onInboxMessage);
    Realtime.instance.start();
  }

  void _onInboxMessage(Map<String, dynamic> data) {
    if (!mounted) return;
    if (truthy(data['my'])) return;
    final circleId = text(
      data,
      ['id_circle', 'circle_id', 'chat_id', 'dialog_id'],
    );
    if (circleId.isNotEmpty && neoActiveChatId.value == circleId) {
      // Эта беседа уже открыта — её обновит сам чат.
      return;
    }
    final user = asMap(data['user']);
    final nick = text(data, ['nickname'], text(user, ['nickname']));
    final name = text(data, ['name'], text(user, ['name']));
    final body = text(data, ['message', 'text'])
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final avatar = avatarUrl(user.isNotEmpty ? user : data);
    final key = '$circleId|$nick|$body';
    final now = DateTime.now();
    if (key == _lastNotificationKey &&
        now.difference(_lastNotificationAt).inSeconds < 3) {
      return;
    }
    _lastNotificationKey = key;
    _lastNotificationAt = now;
    _showMessageNotification(
      circleId: circleId,
      nick: nick,
      name: name,
      body: body,
      avatar: avatar,
    );
  }

  void _showMessageNotification({
    required String circleId,
    required String nick,
    required String name,
    required String body,
    String? avatar,
  }) {
    final messenger = neoMessengerKey.currentState;
    if (messenger == null) return;
    final who = nick.isNotEmpty
        ? (name.isNotEmpty ? '$name (@$nick)' : '@$nick')
        : (name.isNotEmpty ? name : 'Новое сообщение');
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 5),
        behavior: SnackBarBehavior.floating,
        content: Row(
          children: [
            const Icon(Icons.chat_bubble_outline_rounded, size: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    who,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                  Text(
                    body.isEmpty ? 'Пришло новое сообщение' : body,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        ),
        action: circleId.isEmpty
            ? null
            : SnackBarAction(
                label: 'Открыть',
                onPressed: () => _openChatFromNotification(
                  circleId: circleId,
                  nick: nick,
                  name: name,
                  avatar: avatar,
                ),
              ),
      ),
    );
  }

  void _openChatFromNotification({
    required String circleId,
    required String nick,
    required String name,
    String? avatar,
  }) {
    if (neoActiveChatId.value == circleId) return;
    final personal = nick.isNotEmpty || name.isNotEmpty;
    _push(ChatScreen(
      circleId: circleId,
      title: name.isNotEmpty ? name : (nick.isNotEmpty ? '@$nick' : 'Беседа'),
      peerNickname: personal && nick.isNotEmpty ? nick : null,
      peerName: personal && name.isNotEmpty ? name : null,
      peerAvatar: personal ? avatar : null,
      circleChat: !personal,
    ));
  }

  void _push(Widget page) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => page));

  // ---------- загрузка данных ----------

  Future<void> _loadMe() async {
    if (mounted) setState(() => meError = null);
    try {
      final u = await Api.me();
      if (mounted) setState(() => me = u);
      _bindInbox();
      await _loadProfilePosts(reset: true);
    } on ApiException catch (e) {
      if (e.isAuth) {
        await _logout();
        return;
      }
      if (mounted) setState(() => meError = cleanError(e));
    } catch (e) {
      if (mounted) setState(() => meError = cleanError(e));
    } finally {
      if (mounted) setState(() => loadingMe = false);
    }
  }

  Future<void> _loadFeed({bool reset = false}) async {
    if (reset) {
      if (mounted) {
        setState(() {
          loadingFeed = true;
          feedError = null;
        });
      }
    } else {
      if (loadingMore || !hasMore) return;
      setState(() => loadingMore = true);
    }
    try {
      final raw = await Api.feed(
        limit: pageSize,
        tab: feedTab,
        offsetPostId: reset ? null : cursor,
      );
      final list = raw.whereType<Map>().map(asMap).toList();
      if (!mounted) return;
      setState(() {
        if (reset) {
          posts = [];
          cursor = null;
        }
        final known = posts.map(postId).toSet();
        final fresh = list.where((p) => !known.contains(postId(p))).toList();
        posts.addAll(fresh);
        hasMore = list.length >= pageSize && fresh.isNotEmpty;
        if (list.isNotEmpty) cursor = postId(list.last);
      });
    } on ApiException catch (e) {
      if (e.isAuth) {
        await _logout();
        return;
      }
      if (mounted) setState(() => feedError = cleanError(e));
    } catch (e) {
      if (mounted) setState(() => feedError = cleanError(e));
    } finally {
      if (mounted) {
        setState(() {
          loadingFeed = false;
          loadingMore = false;
        });
      }
    }
  }

  /// Свои публикации для вкладки «Профиль»: GET /posts?id_user=...
  Future<void> _loadProfilePosts({bool reset = false}) async {
    final id = myId;
    if (id == null) return;
    if (!reset && (loadingMoreProfilePosts || !hasMoreProfilePosts)) return;
    final seq = ++_profilePostsSeq;
    if (mounted) {
      setState(() {
        if (reset) {
          loadingProfilePosts = true;
          loadingMoreProfilePosts = false;
          profilePostsError = null;
        } else {
          loadingMoreProfilePosts = true;
        }
      });
    }
    try {
      final raw = await Api.userPosts(
        id,
        limit: profilePageSize,
        offset: reset ? 0 : profilePosts.length,
      );
      final list = raw.whereType<Map>().map(asMap).toList();
      if (!mounted || seq != _profilePostsSeq) return;
      setState(() {
        if (reset) {
          profilePosts.clear();
          hasMoreProfilePosts = false;
        }
        final known = profilePosts.map(postId).toSet();
        final fresh = list.where((p) => !known.contains(postId(p))).toList();
        profilePosts.addAll(fresh);
        hasMoreProfilePosts =
            list.length >= profilePageSize && fresh.isNotEmpty;
      });
    } catch (e) {
      if (!mounted || seq != _profilePostsSeq) return;
      if (e is ApiException && e.isAuth) {
        await _logout();
        return;
      }
      if (reset) {
        setState(() => profilePostsError = cleanError(e));
      } else {
        snack(context, cleanError(e));
      }
    } finally {
      if (mounted && seq == _profilePostsSeq) {
        setState(() {
          loadingProfilePosts = false;
          loadingMoreProfilePosts = false;
        });
      }
    }
  }

  Future<void> _loadEvents() async {
    if (mounted) setState(() => loadingEvents = true);
    try {
      final raw = await Api.notifications(limit: 50);
      if (!mounted) return;
      setState(() => events = raw.whereType<Map>().map(asMap).toList());
    } on ApiException catch (e) {
      if (e.isAuth) await _logout();
      // Ошибку уведомлений не показываем поверх ленты — не критично.
    } catch (_) {
      // Нет сети — события просто останутся прежними.
    } finally {
      if (mounted) setState(() => loadingEvents = false);
    }
  }

  Future<void> _refreshFeed() async {
    await Future.wait([
      _loadMe(),
      _loadFeed(reset: true),
      _loadEvents(),
    ]);
  }

  Future<void> _logout() async {
    _inboxUnsub?.call();
    _inboxUnsub = null;
    _inboxUserId = null;
    Realtime.instance.stop();
    await Api.logout();
    if (!mounted) return;
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (_) => false,
    );
  }

  void _selectFeedTab(String value) {
    if (feedTab == value) return;
    setState(() => feedTab = value);
    _loadFeed(reset: true);
  }

  // ---------- обновления ----------

  /// Проверка обновлений через GitHub Releases.
  /// [silent] — фоновая проверка при запуске: без диалогов об ошибках
  /// и без сообщения «обновлений нет».
  Future<void> _checkUpdates({required bool silent}) async {
    if (_checkingUpdates) return;
    if (!UpdateService.configured) {
      if (!silent && mounted) {
        snack(context, 'Проверка обновлений не настроена в этой сборке.');
      }
      return;
    }
    setState(() => _checkingUpdates = true);
    try {
      final release = await UpdateService.fetchLatest();
      if (!mounted) return;
      if (UpdateService.isNewer(release.version, neoVersion)) {
        setState(() {
          availableUpdate = release;
          _updateDismissed = false;
        });
        if (!silent || !_updatePromptShown) {
          _updatePromptShown = true;
          showUpdateDialog(context, release: release);
        }
      } else if (!silent) {
        showUpToDateDialog(context, release);
      }
    } on UpdateException catch (e) {
      if (!silent && mounted) showUpdateErrorDialog(context, e.message);
    } catch (_) {
      if (!silent && mounted) {
        showUpdateErrorDialog(
          context,
          'Не удалось проверить обновления. Попробуйте позже.',
        );
      }
    } finally {
      if (mounted) setState(() => _checkingUpdates = false);
    }
  }

  Widget _updateBanner(NeoRelease release) => Container(
        margin: const EdgeInsets.only(bottom: 14),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFF15171E), Color(0xFF101116)],
          ),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: const Color(0xFF27E8FF).withValues(alpha: 0.35),
          ),
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () => showUpdateDialog(context, release: release),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.system_update_rounded,
                      color: Color(0xFF27E8FF),
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Доступно обновление ${release.version}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 14,
                          ),
                        ),
                        const SizedBox(height: 2),
                        const Text(
                          'Нажмите, чтобы скачать новую версию',
                          style: TextStyle(color: muted, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Скрыть',
                    onPressed: () => setState(() => _updateDismissed = true),
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: muted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

  // ---------- каркас ----------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              'neo.',
              style: GoogleFonts.manrope(
                fontWeight: FontWeight.w900,
                fontSize: 29,
                letterSpacing: -2.5,
              ),
            ),
            const SizedBox(width: 9),
            Flexible(
              child: Text(
                _sadMonthLabel(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.manrope(
                  fontWeight: FontWeight.w700,
                  fontSize: 15,
                  color: muted,
                  letterSpacing: 0.1,
                ),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            onPressed: () => _push(const SearchScreen()),
            icon: const Icon(Icons.search_rounded),
          ),
          IconButton(
            onPressed: _refreshCurrent,
            icon: const Icon(Icons.refresh_rounded),
          ),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'logout') _logout();
              if (v == 'settings') _push(const SettingsScreen());
              if (v == 'updates') _checkUpdates(silent: false);
              if (v == 'about') {
                showAboutDialog(
                  context: context,
                  applicationName: 'Grustnogram Neo',
                  applicationVersion: neoVersion,
                  children: const [
                    Text('Неофициальный премиальный клиент Грустнограма.'),
                  ],
                );
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'settings',
                child: Text('Настройки'),
              ),
              PopupMenuItem(
                value: 'updates',
                child: Text('Проверить обновления'),
              ),
              PopupMenuItem(value: 'about', child: Text('О приложении')),
              PopupMenuItem(value: 'logout', child: Text('Выйти')),
            ],
          ),
        ],
      ),
      body: IndexedStack(
          index: tab,
          children: [
            _feed(),
            SecretsTab(key: secretsKey, myId: myId),
            _events(),
            const CirclesTab(),
            _profile(),
          ],
        ),
        floatingActionButton: tab == 0
            ? FloatingActionButton(
                onPressed: _composePost,
                backgroundColor: Colors.white,
                foregroundColor: Colors.black,
                child: const Icon(Icons.add_rounded),
              )
            : tab == 1
                ? FloatingActionButton(
                    onPressed: _composeSecret,
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black,
                    child: const Icon(Icons.lock_outline_rounded),
                  )
                : null,
        bottomNavigationBar: NavigationBar(
          backgroundColor: const Color(0xFF111111),
          indicatorColor: Colors.white12,
          selectedIndex: tab,
          onDestinationSelected: (v) {
            setState(() => tab = v);
            if (v == 1) secretsKey.currentState?.reload();
            if (v == 2) _loadEvents();
            if (v == 4 && profilePosts.isEmpty && !loadingProfilePosts) {
              _loadProfilePosts(reset: true);
            }
          },
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.dynamic_feed_outlined),
              selectedIcon: Icon(Icons.dynamic_feed),
              label: 'Лента',
            ),
            NavigationDestination(
              icon: Icon(Icons.lock_outline),
              selectedIcon: Icon(Icons.lock),
              label: 'Секреты',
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
  }

  Future<void> _refreshCurrent() async {
    if (tab == 0 || tab == 4) {
      await _refreshFeed();
    } else if (tab == 1) {
      await secretsKey.currentState?.reload();
    } else if (tab == 2) {
      await _loadEvents();
    } else {
      setState(() {});
    }
  }

  // ---------- лента ----------

  Widget _feed() => RefreshIndicator(
        onRefresh: _refreshFeed,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 100),
          children: [
            const Text(
              'Лента',
              style: TextStyle(fontSize: 23, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            const Text(
              'Тише. Честнее. Ближе.',
              style: TextStyle(color: muted, fontSize: 12),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 38,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: feedTabs
                    .map((entry) => Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(entry.value),
                            selected: feedTab == entry.key,
                            onSelected: (_) => _selectFeedTab(entry.key),
                          ),
                        ))
                    .toList(),
              ),
            ),
            const SizedBox(height: 16),
            if (availableUpdate != null && !_updateDismissed)
              _updateBanner(availableUpdate!),
            if (loadingFeed && posts.isEmpty)
              const Padding(
                padding: EdgeInsets.all(30),
                child: AppSpinner(),
              ),
            if (feedError != null)
              Container(
                margin: const EdgeInsets.only(bottom: 16),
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
                    const Text('Лента не загрузилась',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 7),
                    Text(feedError!,
                        style: const TextStyle(color: muted, fontSize: 12)),
                    TextButton(
                      onPressed: () => _loadFeed(reset: true),
                      child: const Text('Повторить'),
                    ),
                  ],
                ),
              ),
            if (!loadingFeed && feedError == null && posts.isEmpty)
              const Padding(
                padding: EdgeInsets.all(30),
                child: Text(
                  'Здесь пока тихо.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: muted),
                ),
              ),
            ...posts.map((p) {
              final id = postId(p);
              return PostCard(
                key: ValueKey('feed-$feedTab-$id-${posts.indexOf(p)}'),
                post: p,
                myId: myId,
                onDeleted: () {
                  if (mounted) {
                    setState(() => posts.removeWhere((x) => postId(x) == id));
                  }
                },
              );
            }),
            if (hasMore && feedError == null)
              Center(
                child: TextButton(
                  onPressed: loadingMore ? null : () => _loadFeed(),
                  child: Text(loadingMore ? 'Загружаем…' : 'Показать ещё'),
                ),
              ),
          ],
        ),
      );

  // ---------- события ----------

  Widget _events() => RefreshIndicator(
        onRefresh: _loadEvents,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 100),
          children: [
            const Text(
              'События',
              style: TextStyle(fontSize: 23, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 16),
            if (loadingEvents && events.isEmpty)
              const Padding(
                padding: EdgeInsets.all(30),
                child: AppSpinner(),
              )
            else if (events.isEmpty)
              const Padding(
                padding: EdgeInsets.all(30),
                child: Text(
                  'Событий пока нет. Здесь появятся подписки, лайки и ответы.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: muted),
                ),
              )
            else
              ...events.map(_eventTile),
          ],
        ),
      );

  Widget _eventTile(Map<String, dynamic> item) {
    final d = asMap(item['data']);
    final readRaw = item['read'];
    final unread = readRaw != null && !truthy(readRaw);
    final nick = text(d, ['nickname'], text(item, ['nickname']));
    final postUrl = text(d, ['url']);
    final when = timeAgo(item['created_at'] ?? item['created']);
    final label = eventLabel(item);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(16),
      ),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: Colors.white10,
          child: Icon(eventIcon(item), color: Colors.white70),
        ),
        title: Text(label, style: const TextStyle(height: 1.4)),
        subtitle: when.isEmpty
            ? null
            : Text(when, style: const TextStyle(color: Colors.white38, fontSize: 11)),
        trailing: unread
            ? const CircleAvatar(radius: 4, backgroundColor: Colors.white)
            : null,
        onTap: () {
          if (postUrl.isNotEmpty) {
            _push(PostDetailScreen(url: postUrl, myId: myId));
          } else if (nick.isNotEmpty) {
            _push(PublicProfile(nickname: nick));
          }
        },
      ),
    );
  }

  // ---------- профиль ----------

  Widget _profile() {
    final u = me;
    if (u == null) {
      if (meError != null) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(meError!, textAlign: TextAlign.center,
                    style: const TextStyle(color: muted)),
                const SizedBox(height: 10),
                OutlinedButton(
                  onPressed: () {
                    setState(() => loadingMe = true);
                    _loadMe();
                  },
                  child: const Text('Повторить'),
                ),
              ],
            ),
          ),
        );
      }
      return const AppSpinner();
    }
    final name = text(u, ['name', 'nickname'], 'Мой профиль');
    final nick = text(u, ['nickname']);
    final about = text(u, ['about', 'bio']);
    final id = pick(u, ['id', 'user_id']);
    final followers = pick(u, ['followers', 'followers_count']);
    final following = pick(u, ['follow', 'follow_count', 'following_count']);
    final postsCount = pick(u, ['posts_count', 'posts']);
    return RefreshIndicator(
      onRefresh: _refreshFeed,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(22, 20, 22, 100),
        children: [
          Center(
            child: avatar(name, radius: 48, fontSize: 32, url: avatarUrl(u)),
          ),
          const SizedBox(height: 14),
          Center(
            child: Text(
              name,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w800),
            ),
          ),
          if (nick.isNotEmpty)
            Center(child: Text('@$nick', style: const TextStyle(color: muted))),
          if (about.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              about,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, height: 1.5),
            ),
          ],
          const SizedBox(height: 22),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              statColumn('Подписчики', followers),
              statColumn('Подписки', following),
              statColumn('Публикации', postsCount),
            ],
          ),
          const SizedBox(height: 24),
          OutlinedButton.icon(
            onPressed: () async {
              final saved = await Navigator.push<bool>(
                context,
                MaterialPageRoute(builder: (_) => EditProfileScreen(me: u)),
              );
              if (saved == true) {
                if (mounted) snack(context, 'Профиль сохранён.');
                await _refreshFeed();
              }
            },
            icon: const Icon(Icons.edit_outlined),
            label: const Text('Редактировать профиль'),
          ),
          const SizedBox(height: 26),
          const Text(
            'Мои публикации',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          ..._profilePostsWidgets(),
          const SizedBox(height: 22),
          OutlinedButton.icon(
            onPressed: () => _push(
              PostsListScreen(
                title: 'Закладки',
                myId: myId,
                loader: (offset) => Api.favoritePosts(limit: pageSize, offset: offset),
              ),
            ),
            icon: const Icon(Icons.bookmark_border_rounded),
            label: const Text('Закладки'),
          ),
          if (id != null) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _push(
                      UserListScreen(
                        title: 'Подписчики',
                        loader: () => Api.followers(id),
                      ),
                    ),
                    icon: const Icon(Icons.people_outline, size: 18),
                    label: const Text('Подписчики'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _push(
                      UserListScreen(
                        title: 'Подписки',
                        loader: () => Api.following(id),
                      ),
                    ),
                    icon: const Icon(Icons.person_add_alt_outlined, size: 18),
                    label: const Text('Подписки'),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () => _push(
              UserListScreen(
                title: 'Заблокированные',
                loader: () => Api.blockedUsers(),
              ),
            ),
            icon: const Icon(Icons.block_rounded),
            label: const Text('Заблокированные пользователи'),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () => _push(const SearchScreen()),
            icon: const Icon(Icons.search),
            label: const Text('Найти человека'),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _logout,
            icon: const Icon(Icons.logout_rounded),
            label: const Text('Выйти из аккаунта'),
          ),
        ],
      ),
    );
  }

  List<Widget> _profilePostsWidgets() {
    final out = <Widget>[];
    if (loadingProfilePosts && profilePosts.isEmpty) {
      return const [
        Padding(
          padding: EdgeInsets.symmetric(vertical: 18),
          child: AppSpinner(),
        ),
      ];
    }
    if (profilePostsError != null && profilePosts.isEmpty) {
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
              Text(profilePostsError!,
                  style: const TextStyle(color: muted, fontSize: 12)),
              TextButton(
                onPressed: () => _loadProfilePosts(reset: true),
                child: const Text('Повторить'),
              ),
            ],
          ),
        ),
      ];
    }
    if (profilePosts.isEmpty) {
      return const [
        Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Text('Публикаций пока нет.', style: TextStyle(color: muted)),
        ),
      ];
    }
    if (profilePostsError != null) {
      out.add(Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
          profilePostsError!,
          style: const TextStyle(color: Colors.orangeAccent, fontSize: 12),
        ),
      ));
    }
    for (final p in profilePosts) {
      final pid = postId(p);
      out.add(PostCard(
        key: ValueKey('my-profile-$pid'),
        post: p,
        myId: myId,
        onDeleted: () {
          if (mounted) {
            setState(() =>
                profilePosts.removeWhere((x) => postId(x) == pid));
          }
        },
        onChanged: () {},
      ));
    }
    if (hasMoreProfilePosts) {
      out.add(Center(
        child: TextButton(
          onPressed: loadingMoreProfilePosts ? null : () => _loadProfilePosts(),
          child: Text(loadingMoreProfilePosts ? 'Загружаем…' : 'Показать ещё'),
        ),
      ));
    }
    return out;
  }

  // ---------- публикация поста ----------

  Future<void> _composePost() async {
    final caption = TextEditingController();
    XFile? photo;
    final result = await showModalBottomSheet<Map<String, Object?>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: panel,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheet) {
            Future<void> pickPhoto() async {
              final picked = await ImagePicker().pickImage(
                source: ImageSource.gallery,
                imageQuality: 90,
              );
              if (picked != null) setSheet(() => photo = picked);
            }

            return Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                20,
                20,
                MediaQuery.of(ctx).viewInsets.bottom + 22,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Новая публикация',
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 14),
                    if (photo != null) ...[
                      Stack(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(16),
                            child: Image.file(
                              File(photo!.path),
                              height: 220,
                              width: double.infinity,
                              fit: BoxFit.cover,
                            ),
                          ),
                          Positioned(
                            right: 8,
                            top: 8,
                            child: Material(
                              color: Colors.black54,
                              shape: const CircleBorder(),
                              child: InkWell(
                                customBorder: const CircleBorder(),
                                onTap: () => setSheet(() => photo = null),
                                child: const Padding(
                                  padding: EdgeInsets.all(6),
                                  child: Icon(Icons.close, size: 18),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                    ],
                    OutlinedButton.icon(
                      onPressed: pickPhoto,
                      icon: const Icon(Icons.image_outlined, size: 18),
                      label: Text(photo == null
                          ? 'Добавить фото (необязательно)'
                          : 'Заменить фото'),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: caption,
                      maxLines: 4,
                      maxLength: 500,
                      decoration: dec('О чём вы думаете?'),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: FilledButton(
                        onPressed: () {
                          final body = caption.text.trim();
                          if (body.isEmpty && photo == null) {
                            snack(ctx, 'Добавьте текст или фото.');
                            return;
                          }
                          Navigator.pop(ctx, <String, Object?>{
                            'text': body,
                            'photo': photo,
                          });
                        },
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: Colors.black,
                        ),
                        child: const Text('ОПУБЛИКОВАТЬ',
                            style: TextStyle(fontWeight: FontWeight.w800)),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    caption.dispose();
    if (result == null || !mounted) return;
    final body = (result['text'] as String?) ?? '';
    final rawPhoto = result['photo'];
    final picked = rawPhoto is XFile ? rawPhoto : null;
    try {
      final images = <String>[];
      if (picked != null) {
        final url = await Api.uploadPhoto(picked);
        images.add(url);
      }
      await Api.publish(text: body, images: images, filter: 0);
      if (!mounted) return;
      snack(context, 'Публикация опубликована.');
      await _loadFeed(reset: true);
      await _loadProfilePosts(reset: true);
    } catch (e) {
      if (mounted) {
        snack(context, 'Не удалось опубликовать: ${cleanError(e)}');
      }
    }
  }

  Future<void> _composeSecret() async {
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(builder: (_) => const ComposeSecretScreen()),
    );
    if (result == null || !mounted) return;
    await secretsKey.currentState?.reload();
    final url = text(result, ['url']);
    if (url.isNotEmpty && mounted) {
      _push(SecretDetailScreen(url: url));
    }
  }
}
