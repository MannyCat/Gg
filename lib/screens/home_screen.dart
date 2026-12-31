import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';

import '../api.dart';
import '../app_info.dart';
import '../notifications.dart';
import '../outbox.dart';
import '../realtime.dart';
import '../settings.dart';
import '../updates.dart';
import '../util.dart';
import '../widgets/app_spinner.dart';
import '../widgets/app_text_scale.dart';
import '../widgets/auto_load_more.dart';
import '../widgets/post_card.dart';
import '../widgets/profile_posts.dart';
import '../widgets/top_notice.dart';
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

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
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
  final List<Map<String, dynamic>> profileReposts = [];
  Object? _profileRepostsCursor;
  bool loadingProfileReposts = false;
  bool loadingMoreProfileReposts = false;
  bool hasMoreProfileReposts = false;
  String? profileRepostsError;
  int _profileRepostsSeq = 0;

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
  String _inboxNick = '';
  String _lastNotificationKey = '';
  DateTime _lastNotificationAt = DateTime.fromMillisecondsSinceEpoch(0);
  OverlayEntry? _messageNotice;

  /// Системный запрос разрешения на уведомления делаем один раз за запуск.
  static bool _askedNotifyPermission = false;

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
    WidgetsBinding.instance.addObserver(this);
    _syncRealtimeForeground();
    _scheduleMonthSwitch();
    _refreshFeed();
    AppSettings.notificationsEnabled.addListener(_onNotifySettingsChanged);
    AppSettings.mutedChats.addListener(_onNotifySettingsChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _checkUpdates(silent: true);
      _consumeNotificationTap();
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
    WidgetsBinding.instance.removeObserver(this);
    _monthTimer?.cancel();
    _outboxTimer?.cancel();
    _inboxUnsub?.call();
    AppSettings.notificationsEnabled.removeListener(_onNotifySettingsChanged);
    AppSettings.mutedChats.removeListener(_onNotifySettingsChanged);
    _removeMessageNotice();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Сначала забираем у фоновой службы увиденные сообщения, чтобы
      // опрос не показал о них уведомление повторно, и только потом
      // возобновляем опрос в приложении.
      _handleResume();
    } else {
      _syncRealtimeForeground();
    }
  }

  Future<void> _handleResume() async {
    try {
      final seen = await NeoNotify.getSeen();
      if (seen.isNotEmpty) Realtime.instance.mergeSeen(seen);
    } catch (_) {}
    _syncRealtimeForeground();
    _syncNativeNotifications();
    await _consumeNotificationTap();
  }

  void _syncRealtimeForeground() {
    final state = WidgetsBinding.instance.lifecycleState;
    Realtime.instance.setForeground(
      state == null || state == AppLifecycleState.resumed,
    );
  }

  // ---------- системные уведомления ----------

  void _onNotifySettingsChanged() {
    _syncNativeNotifications();
  }

  /// Передаёт фоновой службе токен, пользователя, общий выключатель и
  /// список бесед без уведомлений. При необходимости один раз за запуск
  /// запрашивает системное разрешение на уведомления (Android 13+).
  Future<void> _syncNativeNotifications({bool askPermission = false}) async {
    if (!Platform.isAndroid) return;
    final id = myId;
    final token = await Api.token();
    if (token == null || token.isEmpty || id == null || id.isEmpty) return;
    // Сначала спрашиваем системное разрешение (Android 13+), и только
    // потом передаём данные службе: иначе configure не сможет запустить
    // фоновую службу до выдачи разрешения, и уведомления не заработают
    // до следующего перезапуска приложения.
    if (askPermission &&
        AppSettings.notificationsEnabled.value &&
        !_askedNotifyPermission) {
      _askedNotifyPermission = true;
      final ok = await NeoNotify.requestPermission();
      if (!ok) {
        await AppSettings.setNotificationsEnabled(false);
      }
    }
    final nick = me == null ? '' : text(me!, ['nickname']);
    await NeoNotify.configure(
      token: token,
      userId: id,
      nickname: nick,
      enabled: AppSettings.notificationsEnabled.value,
      muted: AppSettings.mutedChats.value,
    );
  }

  Future<void> _consumeNotificationTap() async {
    if (!Platform.isAndroid) return;
    final tap = await NeoNotify.consumePendingTap();
    if (tap == null || !mounted) return;
    final circleId = '${tap['circleId'] ?? ''}';
    if (circleId.isEmpty || neoActiveChatId.value == circleId) return;
    final avatar = '${tap['avatar'] ?? ''}';
    final dialogTitle = '${tap['dialogTitle'] ?? ''}';
    final title = '${tap['title'] ?? ''}';
    _openChatFromNotification(
      circleId: circleId,
      nick: '${tap['nick'] ?? ''}',
      name: '${tap['name'] ?? ''}',
      avatar: avatar.isEmpty ? null : avatar,
      personal: tap['personal'] == true,
      dialogTitle: dialogTitle.isNotEmpty ? dialogTitle : title,
    );
  }

  // ---------- realtime и уведомления о новых сообщениях ----------

  void _bindInbox() {
    final id = myId;
    if (id == null || id.isEmpty) return;
    final nick = me == null ? '' : text(me!, ['nickname']);
    if (_inboxUserId == id && _inboxNick == nick) return;
    _inboxUnsub?.call();
    _inboxUserId = id;
    _inboxNick = nick;
    _inboxUnsub = Realtime.instance.watchInbox(
      id,
      _onInboxMessage,
      myNickname: nick.isEmpty ? null : nick,
    );
    Realtime.instance.start();
    _syncNativeNotifications(askPermission: true);
  }

  void _onInboxMessage(Map<String, dynamic> data) {
    if (!mounted) return;
    // В фоне верхнее всплывающее уведомление не показываем: там работает
    // системная служба, а Dart не должен помечать сообщение увиденным.
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
    if (!AppSettings.notificationsEnabled.value) return;
    if (truthy(data['my'])) return;
    final circleId = text(
      data,
      ['id_circle', 'circle_id', 'chat_id', 'dialog_id'],
    );
    if (circleId.isNotEmpty && AppSettings.isChatMuted(circleId)) {
      // Уведомления для этой беседы отключены пользователем.
      return;
    }
    if (circleId.isNotEmpty && neoActiveChatId.value == circleId) {
      // Эта беседа уже открыта — её обновит сам чат.
      return;
    }
    final user = asMap(data['user']);
    final nick = text(data, ['nickname'], text(user, ['nickname']));
    final name = text(data, ['name'], text(user, ['name']));
    final body =
        text(data, ['message', 'text']).replaceAll(RegExp(r'\s+'), ' ').trim();
    final avatar = avatarUrl(user.isNotEmpty ? user : data);
    final personalRaw = data['personal'];
    final personal = personalRaw == null ? null : truthy(personalRaw);
    final dialogTitle = text(data, ['dialog_title', 'title']);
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
      personal: personal,
      dialogTitle: dialogTitle,
    );
  }

  void _removeMessageNotice() {
    final entry = _messageNotice;
    _messageNotice = null;
    if (entry != null && entry.mounted) entry.remove();
  }

  void _showMessageNotification({
    required String circleId,
    required String nick,
    required String name,
    required String body,
    String? avatar,
    bool? personal,
    String dialogTitle = '',
  }) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    final who = nick.isNotEmpty
        ? (name.isNotEmpty ? '$name (@$nick)' : '@$nick')
        : (name.isNotEmpty ? name : 'Новое сообщение');
    final preview = body.isEmpty ? 'Пришло новое сообщение' : body;
    _removeMessageNotice();
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => TopNotice(
        overline: 'Новое сообщение',
        title: who,
        body: preview,
        avatarLabel: name.isNotEmpty ? name : (nick.isNotEmpty ? nick : '?'),
        avatarUrl: avatar,
        actionLabel: circleId.isEmpty ? null : 'Открыть',
        onAction: circleId.isEmpty
            ? null
            : () => _openChatFromNotification(
                  circleId: circleId,
                  nick: nick,
                  name: name,
                  avatar: avatar,
                  personal: personal,
                  dialogTitle: dialogTitle,
                ),
        onClosed: () {
          if (_messageNotice == entry) {
            _messageNotice = null;
          }
          if (entry.mounted) entry.remove();
        },
      ),
    );
    _messageNotice = entry;
    overlay.insert(entry);
    if (Platform.isAndroid) NeoNotify.playSound();
  }

  void _openChatFromNotification({
    required String circleId,
    required String nick,
    required String name,
    String? avatar,
    bool? personal,
    String dialogTitle = '',
  }) {
    if (!mounted || neoActiveChatId.value == circleId) return;
    NeoNotify.cancelChat(circleId);
    final isPersonal = personal ?? (nick.isNotEmpty || name.isNotEmpty);
    final title = dialogTitle.isNotEmpty
        ? dialogTitle
        : (name.isNotEmpty ? name : (nick.isNotEmpty ? '@$nick' : 'Беседа'));
    _push(ChatScreen(
      circleId: circleId,
      title: title,
      peerNickname: isPersonal && nick.isNotEmpty ? nick : null,
      peerName: isPersonal && name.isNotEmpty ? name : null,
      peerAvatar: isPersonal ? avatar : null,
      circleChat: !isPersonal,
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
      await Future.wait([
        _loadProfilePosts(reset: true),
        _loadProfileReposts(reset: true),
      ]);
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
      final previousCursor = reset ? null : cursor;
      final page = await Api.feedPage(
        limit: pageSize,
        tab: feedTab,
        offsetPostId: previousCursor,
      );
      final list = page.items.whereType<Map>().map(asMap).toList();
      final nextCursor = page.lastPostId;
      if (!mounted) return;
      setState(() {
        if (reset) {
          posts = [];
          cursor = null;
        }
        final known = posts.map(postRecordKey).toSet();
        final fresh = list
            .where((p) => !known.contains(postRecordKey(p)))
            .toList();
        posts.addAll(fresh);
        final cursorMoved = nextCursor != null &&
            '$nextCursor' != '${previousCursor ?? ''}';
        if (nextCursor != null) cursor = nextCursor;
        hasMore = nextCursor != null &&
            list.length >= pageSize &&
            (fresh.isNotEmpty || cursorMoved);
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
        final known = profilePosts.map(postRecordKey).toSet();
        final fresh = list
            .where((p) => !known.contains(postRecordKey(p)))
            .toList();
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
        setState(() {
          hasMoreProfilePosts = false;
          profilePostsError = cleanError(e);
        });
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

  /// Свои репосты для вкладки «Профиль». Отдельного списка репостов по
  /// пользователю у API нет, поэтому берём ленту «Моё» (`my=1`) и оставляем
  /// только записи, где автор репоста — текущий пользователь.
  Future<void> _loadProfileReposts({bool reset = false}) async {
    final id = myId;
    if (id == null) return;
    if (!reset && (loadingMoreProfileReposts || !hasMoreProfileReposts)) {
      return;
    }
    final seq = ++_profileRepostsSeq;
    if (mounted) {
      setState(() {
        if (reset) {
          loadingProfileReposts = true;
          loadingMoreProfileReposts = false;
          profileRepostsError = null;
        } else {
          loadingMoreProfileReposts = true;
        }
      });
    }
    try {
      var cursor = reset ? null : _profileRepostsCursor;
      var more = false;
      final collected = <Map<String, dynamic>>[];
      // Репосты в ленте перемешаны с публикациями подписок, поэтому за один
      // раз просматриваем до трёх страниц, пока не наберём репосты.
      for (var step = 0; step < 3; step++) {
        final previous = cursor;
        final page = await Api.feedPage(
          limit: pageSize,
          tab: 'own',
          offsetPostId: cursor,
        );
        final list = page.items.whereType<Map>().map(asMap).toList();
        if (!mounted || seq != _profileRepostsSeq) return;
        for (final p in list) {
          if (!truthy(p['repost'])) continue;
          final ru = asMap(p['repost_user']);
          if (pick(ru, ['id', 'user_id'])?.toString() != id) continue;
          collected.add(p);
        }
        cursor = page.lastPostId;
        final moved = cursor != null && '$cursor' != '${previous ?? ''}';
        more = moved && list.length >= pageSize;
        if (!more || collected.isNotEmpty) break;
      }
      if (!mounted || seq != _profileRepostsSeq) return;
      setState(() {
        if (reset) {
          profileReposts.clear();
          _profileRepostsCursor = null;
        }
        final known = profileReposts.map(postRecordKey).toSet();
        final fresh =
            collected.where((p) => !known.contains(postRecordKey(p))).toList();
        profileReposts.addAll(fresh);
        _profileRepostsCursor = cursor;
        hasMoreProfileReposts = more;
        if (reset) profileRepostsError = null;
      });
    } catch (e) {
      if (!mounted || seq != _profileRepostsSeq) return;
      if (e is ApiException && e.isAuth) {
        await _logout();
        return;
      }
      if (reset) {
        setState(() => profileRepostsError = cleanError(e));
      } else {
        setState(() {
          hasMoreProfileReposts = false;
          profileRepostsError = cleanError(e);
        });
        snack(context, cleanError(e));
      }
    } finally {
      if (mounted && seq == _profileRepostsSeq) {
        setState(() {
          loadingProfileReposts = false;
          loadingMoreProfileReposts = false;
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
    _inboxNick = '';
    Realtime.instance.stop();
    await NeoNotify.clear();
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
        title: NeoFullTextScale(
          child: Row(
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
      floatingActionButton: tab == 0 || tab == 4
          ? FloatingActionButton(
              onPressed: _composePost,
              tooltip: 'Новая публикация',
              backgroundColor: Colors.white,
              foregroundColor: Colors.black,
              child: const Icon(Icons.add_rounded),
            )
          : tab == 1
              ? FloatingActionButton(
                  onPressed: _composeSecret,
                  tooltip: 'Новый секрет',
                  backgroundColor: Colors.white,
                  foregroundColor: Colors.black,
                  child: const Icon(Icons.lock_outline_rounded),
                )
              : null,
      bottomNavigationBar: _neoBottomNav(),
    );
  }

  /// Собственная нижняя панель вместо NavigationBar: Material ограничивает
  /// масштаб её подписей (1.3), а здесь шрифт меняется как во всём приложении.
  Widget _neoBottomNav() {
    final hasUnread = events.any(notificationUnread);
    return Material(
      color: const Color(0xFF111111),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
          child: Row(
            children: [
              _navItem(
                0,
                'Лента',
                const Icon(Icons.dynamic_feed_outlined),
                const Icon(Icons.dynamic_feed),
              ),
              _navItem(
                1,
                'Секреты',
                const Icon(Icons.lock_outline),
                const Icon(Icons.lock),
              ),
              _navItem(
                2,
                'События',
                Badge(
                  isLabelVisible: hasUnread,
                  smallSize: 8,
                  child: const Icon(Icons.notifications_none),
                ),
                Badge(
                  isLabelVisible: hasUnread,
                  smallSize: 8,
                  child: const Icon(Icons.notifications),
                ),
              ),
              _navItem(
                3,
                'Кружки',
                const Icon(Icons.forum_outlined),
                const Icon(Icons.forum),
              ),
              _navItem(
                4,
                'Профиль',
                const Icon(Icons.person_outline),
                const Icon(Icons.person),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _navItem(int index, String label, Widget icon, Widget selectedIcon) {
    final selected = tab == index;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          setState(() => tab = index);
          if (index == 1) secretsKey.currentState?.reload();
          if (index == 2) _loadEvents();
          if (index == 4) {
            if (!loadingProfilePosts) _loadProfilePosts(reset: true);
            if (!loadingProfileReposts) _loadProfileReposts(reset: true);
          }
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                decoration: BoxDecoration(
                  color: selected ? Colors.white12 : Colors.transparent,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: IconTheme(
                  data: IconThemeData(
                    color: selected ? Colors.white : muted,
                    size: 24,
                  ),
                  child: selected ? selectedIcon : icon,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.15,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? Colors.white : muted,
                ),
              ),
            ],
          ),
        ),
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
              final recordKey = postRecordKey(p);
              return PostCard(
                key: ValueKey('feed-$feedTab-$recordKey'),
                post: p,
                myId: myId,
                onReposted: () {
                  _loadFeed(reset: true);
                  _loadProfilePosts(reset: true);
                  _loadProfileReposts(reset: true);
                },
                onDeleted: () {
                  if (mounted) {
                    setState(() => posts
                        .removeWhere((x) => postRecordKey(x) == recordKey));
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

  void _markEventRead(Map<String, dynamic> item) {
    if (!mounted) return;
    final d = Map<String, dynamic>.from(asMap(item['data']));
    if (truthy(d['read']) || truthy(item['read'])) return;
    d['read'] = '1';
    setState(() {
      item['read'] = '1';
      item['data'] = d;
    });
  }

  void _openEventProfile(Map<String, dynamic> item, String nick) {
    final value = nick.replaceFirst(RegExp(r'^@'), '').trim();
    if (value.isEmpty) return;
    _markEventRead(item);
    _push(PublicProfile(nickname: value));
  }

  void _openEventTarget(
    Map<String, dynamic> item,
    ({String kind, String value, String commentId}) target,
  ) {
    if (target.kind == 'none' || target.value.isEmpty) return;
    _markEventRead(item);
    _openNotification(target);
  }

  Widget _eventTile(Map<String, dynamic> item) {
    final d = asMap(item['data']);
    final unread = notificationUnread(item);
    final parts = eventParts(item);
    final nick = parts.nick;
    final name = text(d, ['name'], nick.isEmpty ? 'Грустнограм' : nick);
    final avatarLink = avatarUrl(d) ?? avatarUrl(item);
    final when = timeAgo(item['created_at'] ?? item['created']);
    final target = notificationTarget(item);
    final canOpenBody = target.kind != 'none' && target.value.isNotEmpty;
    final postImg = text(d, ['post_img']);
    final hasThumb = postImg.startsWith('http');
    final hasProfile = nick.isNotEmpty;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(16),
        border: unread
            ? Border.all(color: Colors.white24)
            : Border.all(color: Colors.white.withValues(alpha: 0.04)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 11, 10, 11),
          child: Row(
            children: [
              GestureDetector(
                onTap:
                    hasProfile ? () => _openEventProfile(item, nick) : null,
                behavior: HitTestBehavior.opaque,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    avatar(
                      name,
                      radius: 22,
                      fontSize: 15,
                      url: avatarLink,
                    ),
                    Positioned(
                      right: -3,
                      bottom: -3,
                      child: Container(
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          color: soft,
                          shape: BoxShape.circle,
                          border: Border.all(color: panel, width: 2),
                        ),
                        child: Icon(
                          eventIcon(item),
                          size: 11,
                          color: Colors.white70,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    GestureDetector(
                      onTap: hasProfile
                          ? () => _openEventProfile(item, nick)
                          : null,
                      behavior: HitTestBehavior.opaque,
                      child: Text(
                        hasProfile ? '@$nick' : name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    GestureDetector(
                      onTap: canOpenBody
                          ? () => _openEventTarget(item, target)
                          : null,
                      behavior: HitTestBehavior.opaque,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            parts.action,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              height: 1.3,
                              fontSize: 13,
                              color: unread ? Colors.white : Colors.white70,
                              fontWeight:
                                  unread ? FontWeight.w700 : FontWeight.w500,
                            ),
                          ),
                          if (parts.preview.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                parts.preview,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white60,
                                  fontSize: 12,
                                  height: 1.35,
                                ),
                              ),
                            ),
                          if (when.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    when,
                                    style: const TextStyle(
                                      color: Colors.white38,
                                      fontSize: 11,
                                    ),
                                  ),
                                  if (canOpenBody) ...[
                                    const SizedBox(width: 4),
                                    const Icon(
                                      Icons.chevron_right_rounded,
                                      color: Colors.white30,
                                      size: 14,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (hasThumb) ...[
                const SizedBox(width: 8),
                GestureDetector(
                  onTap: canOpenBody
                      ? () => _openEventTarget(item, target)
                      : null,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.network(
                      postImg,
                      width: 48,
                      height: 48,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) =>
                          const SizedBox(width: 48, height: 48),
                    ),
                  ),
                ),
              ],
              if (unread)
                const Padding(
                  padding: EdgeInsets.only(left: 8),
                  child: CircleAvatar(
                    radius: 3.5,
                    backgroundColor: Colors.white,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _openNotification(
    ({String kind, String value, String commentId}) target,
  ) {
    switch (target.kind) {
      case 'post':
        _push(PostDetailScreen(
          url: target.value,
          myId: myId,
          openComments: target.commentId.isNotEmpty,
          commentId: target.commentId.isEmpty ? null : target.commentId,
        ));
      case 'secret':
        _push(SecretDetailScreen(url: target.value));
      case 'profile':
        _push(PublicProfile(nickname: target.value));
    }
  }

  // ---------- профиль ----------

  void _openUserList({required String title, required bool followers}) {
    final id = myId;
    if (id == null) return;
    Future<List<dynamic>> load({Object? offsetId}) => followers
        ? Api.followers(id, limit: 10, offsetId: offsetId)
        : Api.following(id, limit: 10, offsetId: offsetId);
    _push(UserListScreen(
      title: title,
      loader: () => load(),
      moreLoader: (offsetId) => load(offsetId: offsetId),
      ownerId: id,
      myId: id,
    ));
  }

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
                Text(meError!,
                    textAlign: TextAlign.center,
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
      child: AutoLoadMore(
        hasMore: (hasMoreProfilePosts && profilePostsError == null) ||
            (hasMoreProfileReposts && profileRepostsError == null),
        loading: ((loadingProfilePosts || loadingMoreProfilePosts) &&
                hasMoreProfilePosts &&
                profilePostsError == null) ||
            ((loadingProfileReposts || loadingMoreProfileReposts) &&
                hasMoreProfileReposts &&
                profileRepostsError == null),
        onLoadMore: () {
          if (hasMoreProfilePosts &&
              profilePostsError == null &&
              !loadingProfilePosts &&
              !loadingMoreProfilePosts) {
            _loadProfilePosts();
          }
          if (hasMoreProfileReposts &&
              profileRepostsError == null &&
              !loadingProfileReposts &&
              !loadingMoreProfileReposts) {
            _loadProfileReposts();
          }
        },
        builder: (context, controller) => ListView(
          controller: controller,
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
                statColumn(
                  'Подписчики',
                  followers,
                  onTap: id == null
                      ? null
                      : () => _openUserList(title: 'Подписчики', followers: true),
                ),
                statColumn(
                  'Подписки',
                  following,
                  onTap: id == null
                      ? null
                      : () => _openUserList(title: 'Подписки', followers: false),
                ),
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
            const Row(
              children: [
                Expanded(
                  child: Text(
                    'Мои публикации',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                ),
                PostsViewToggle(),
              ],
            ),
            const SizedBox(height: 10),
            ValueListenableBuilder<bool>(
              valueListenable: AppSettings.profilePostsGrid,
              builder: (context, grid, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: _profilePostsWidgets(grid),
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              'Репосты',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 10),
            ValueListenableBuilder<bool>(
              valueListenable: AppSettings.profilePostsGrid,
              builder: (context, grid, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: _profileRepostsWidgets(grid),
              ),
            ),
            const SizedBox(height: 22),
            OutlinedButton.icon(
              onPressed: () => _push(
                PostsListScreen(
                  title: 'Закладки',
                  myId: myId,
                  loader: (offset) =>
                      Api.favoritePosts(limit: pageSize, offset: offset),
                ),
              ),
              icon: const Icon(Icons.bookmark_border_rounded),
              label: const Text('Закладки'),
            ),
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
      ),
    );
  }

  List<Widget> _profilePostsWidgets(bool grid) {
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
    if (grid) {
      if (profilePosts.isNotEmpty) {
        out.add(ProfilePostsGrid(
          posts: profilePosts,
          keyPrefix: 'my-profile-grid',
          myId: myId,
        ));
      }
      if (loadingMoreProfilePosts) {
        out.add(const Padding(
          padding: EdgeInsets.symmetric(vertical: 14),
          child: AppSpinner(),
        ));
      }
      return out;
    }
    for (final p in profilePosts) {
      final recordKey = postRecordKey(p);
      out.add(PostCard(
        key: ValueKey('my-profile-$recordKey'),
        post: p,
        myId: myId,
        onReposted: () {
          _loadProfilePosts(reset: true);
          _loadProfileReposts(reset: true);
        },
        onDeleted: () {
          if (mounted) {
            setState(() =>
                profilePosts.removeWhere((x) => postRecordKey(x) == recordKey));
          }
        },
        onChanged: () {},
      ));
    }
    if (loadingMoreProfilePosts) {
      out.add(const Padding(
        padding: EdgeInsets.symmetric(vertical: 14),
        child: AppSpinner(),
      ));
    }
    return out;
  }

  List<Widget> _profileRepostsWidgets(bool grid) {
    final out = <Widget>[];
    if (loadingProfileReposts && profileReposts.isEmpty) {
      return const [
        Padding(
          padding: EdgeInsets.symmetric(vertical: 18),
          child: AppSpinner(),
        ),
      ];
    }
    if (profileRepostsError != null && profileReposts.isEmpty) {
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
              const Text('Репосты не загрузились',
                  style: TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              Text(profileRepostsError!,
                  style: const TextStyle(color: muted, fontSize: 12)),
              TextButton(
                onPressed: () => _loadProfileReposts(reset: true),
                child: const Text('Повторить'),
              ),
            ],
          ),
        ),
      ];
    }
    if (profileReposts.isEmpty) {
      return const [
        Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Text('Репостов пока нет.', style: TextStyle(color: muted)),
        ),
      ];
    }
    if (profileRepostsError != null) {
      out.add(Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
          profileRepostsError!,
          style: const TextStyle(color: Colors.orangeAccent, fontSize: 12),
        ),
      ));
    }
    if (grid) {
      if (profileReposts.isNotEmpty) {
        out.add(ProfilePostsGrid(
          posts: profileReposts,
          keyPrefix: 'my-repost-grid',
          myId: myId,
        ));
      }
      if (loadingMoreProfileReposts) {
        out.add(const Padding(
          padding: EdgeInsets.symmetric(vertical: 14),
          child: AppSpinner(),
        ));
      }
      return out;
    }
    for (final p in profileReposts) {
      final recordKey = postRecordKey(p);
      out.add(PostCard(
        key: ValueKey('my-repost-$recordKey'),
        post: p,
        myId: myId,
        onReposted: () {
          _loadProfilePosts(reset: true);
          _loadProfileReposts(reset: true);
        },
        onDeleted: () {
          if (mounted) {
            setState(() => profileReposts
                .removeWhere((x) => postRecordKey(x) == recordKey));
          }
        },
        onChanged: () {},
      ));
    }
    if (loadingMoreProfileReposts) {
      out.add(const Padding(
        padding: EdgeInsets.symmetric(vertical: 14),
        child: AppSpinner(),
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
                      style:
                          TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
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
