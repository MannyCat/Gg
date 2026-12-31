import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../api.dart';
import '../realtime.dart';
import '../settings.dart';
import '../util.dart';
import '../widgets/app_spinner.dart';
import '../widgets/app_text_scale.dart';
import '../widgets/linkified_text.dart';
import 'chat_screen.dart';
import 'profile_screen.dart';

/// Вкладка «Кружки»: беседы (диалоги) и каталог кружков.
class CirclesTab extends StatefulWidget {
  const CirclesTab({super.key});

  @override
  State<CirclesTab> createState() => _CirclesTabState();
}

class _CirclesTabState extends State<CirclesTab> {
  final searchController = TextEditingController();
  int mode = 0; // 0 — беседы, 1 — каталог
  bool myOnly = false;
  String query = '';
  List<Map<String, dynamic>> items = [];
  Object? cursor;
  bool loading = true;
  bool loadingMore = false;
  bool hasMore = false;
  String? error;

  int get _pageSize => mode == 0 ? 20 : 10;
  Timer? _tickTimer;

  @override
  void initState() {
    super.initState();
    _load(reset: true);
    neoInboxTick.addListener(_onInboxTick);
  }

  @override
  void dispose() {
    neoInboxTick.removeListener(_onInboxTick);
    _tickTimer?.cancel();
    searchController.dispose();
    super.dispose();
  }

  /// Новое сообщение из realtime — тихо обновляем список бесед.
  void _onInboxTick() {
    if (!mounted || mode != 0) return;
    _tickTimer?.cancel();
    _tickTimer = Timer(const Duration(milliseconds: 350), () {
      if (mounted && mode == 0) _load(reset: true, silent: true);
    });
  }

  Future<void> _load({bool reset = false, bool silent = false}) async {
    if (reset) {
      if (mounted && !silent) {
        setState(() {
          loading = true;
          error = null;
        });
      }
    } else {
      if (loadingMore || !hasMore) return;
      setState(() => loadingMore = true);
    }
    try {
      final List<dynamic> raw;
      final q = query.trim().isEmpty ? null : query.trim();
      if (mode == 0) {
        raw = await Api.dialogs(
          limit: _pageSize,
          q: q,
          lastMsgTime: reset ? null : cursor,
        );
      } else {
        raw = await Api.circleList(
          limit: _pageSize,
          type: myOnly ? null : 1,
          own: myOnly,
          q: q,
          lastCircleId: reset ? null : cursor,
        );
      }
      final list = raw.whereType<Map>().map(asMap).toList();
      if (!mounted) return;
      setState(() {
        if (reset) items = [];
        final known = items.map((m) => text(m, ['id'])).toSet();
        final fresh = list.where((m) => !known.contains(text(m, ['id']))).toList();
        items.addAll(fresh);
        hasMore = list.length >= _pageSize && fresh.isNotEmpty;
        if (list.isNotEmpty) cursor = _cursorOf(list.last);
      });
    } catch (e) {
      if (mounted && reset) setState(() => error = cleanError(e));
      if (mounted && !reset) snack(context, cleanError(e));
    } finally {
      if (mounted) {
        setState(() {
          loading = false;
          loadingMore = false;
        });
      }
    }
  }

  Object? _cursorOf(Map<String, dynamic> m) {
    if (mode == 1) return pick(m, ['id']);
    final direct = pick(m, ['last_msg_time']);
    if (direct != null) return direct;
    final last = asMap(m['last_message']);
    return pick(last, ['created_at', 'time', 'date']) ??
        pick(m, ['created_at']);
  }

  void _switchMode(int value) {
    if (mode == value) return;
    setState(() {
      mode = value;
      items = [];
      cursor = null;
      hasMore = false;
    });
    _load(reset: true);
  }

  void _toggleMyOnly(bool value) {
    if (myOnly == value) return;
    setState(() {
      myOnly = value;
      items = [];
      cursor = null;
      hasMore = false;
    });
    _load(reset: true);
  }

  Future<void> _openCreate() async {
    final ok = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const CircleEditScreen()),
    );
    if (ok == true && mounted) _load(reset: true);
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: () => _load(reset: true),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 100),
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Кружки',
                  style: TextStyle(fontSize: 23, fontWeight: FontWeight.w800),
                ),
              ),
              if (mode == 1)
                TextButton.icon(
                  onPressed: _openCreate,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Создать'),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Беседы'),
                selected: mode == 0,
                onSelected: (_) => _switchMode(0),
              ),
              ChoiceChip(
                label: const Text('Каталог'),
                selected: mode == 1,
                onSelected: (_) => _switchMode(1),
              ),
            ],
          ),
          if (mode == 1) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Все кружки'),
                  selected: !myOnly,
                  onSelected: (_) => _toggleMyOnly(false),
                ),
                ChoiceChip(
                  label: const Text('Мои кружки'),
                  selected: myOnly,
                  onSelected: (_) => _toggleMyOnly(true),
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: searchController,
            textInputAction: TextInputAction.search,
            onSubmitted: (value) {
              setState(() => query = value.trim());
              _load(reset: true);
            },
            decoration: dec(mode == 0 ? 'Поиск по беседам' : 'Поиск по кружкам')
                .copyWith(
              prefixIcon: const Icon(Icons.search_rounded, color: muted),
              suffixIcon: query.isEmpty
                  ? null
                  : IconButton(
                      onPressed: () {
                        searchController.clear();
                        setState(() => query = '');
                        _load(reset: true);
                      },
                      icon: const Icon(Icons.close, color: muted),
                    ),
            ),
          ),
          const SizedBox(height: 14),
          if (loading && items.isEmpty)
            const Padding(
              padding: EdgeInsets.all(30),
              child: AppSpinner(),
            ),
          if (error != null && items.isEmpty)
            Container(
              padding: const EdgeInsets.all(17),
              decoration: BoxDecoration(
                color: panel,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    mode == 0 ? 'Беседы не загрузились' : 'Кружки не загрузились',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 7),
                  Text(error!,
                      style: const TextStyle(color: muted, fontSize: 12)),
                  TextButton(
                    onPressed: () => _load(reset: true),
                    child: const Text('Повторить'),
                  ),
                ],
              ),
            ),
          if (!loading && error == null && items.isEmpty)
            Padding(
              padding: const EdgeInsets.all(28),
              child: Text(
                mode == 0
                    ? 'Бесед пока нет.'
                    : (myOnly
                        ? 'Вы пока не состоите в кружках.'
                        : 'Кружков пока нет.'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: muted),
              ),
            ),
          ...items.map(mode == 0 ? _dialogTile : _circleTile),
          if (hasMore)
            Center(
              child: TextButton(
                onPressed: loadingMore ? null : () => _load(),
                child: Text(loadingMore ? 'Загружаем…' : 'Показать ещё'),
              ),
            ),
        ],
      ),
    );
  }

  String _titleOf(Map<String, dynamic> m) => text(
        m,
        ['title', 'name', 'nickname'],
        text(asMap(m['user']), ['name', 'nickname'], 'Беседа'),
      );

  Future<void> _openCircle(Map<String, dynamic> c) async {
    final id = text(c, ['id']);
    if (id.isEmpty) return;
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => CircleScreen(circleId: id, initial: c),
      ),
    );
    if (changed == true && mounted) _load(reset: true);
  }

  void _openProfile(String nickname) {
    if (nickname.isEmpty) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => PublicProfile(nickname: nickname)),
    );
  }

  int _usersCount(Map<String, dynamic> m) {
    final raw = m['users'];
    if (raw is List) return raw.length;
    return int.tryParse('${raw ?? ''}') ?? 0;
  }

  Future<void> _dialogAction(Map<String, dynamic> d, String action) async {
    final id = text(d, ['id']);
    if (id.isEmpty) return;
    if (action == 'mute') {
      final wasMuted = AppSettings.isChatMuted(id);
      await AppSettings.setChatMuted(id, !wasMuted);
      if (mounted) {
        snack(
          context,
          !wasMuted
              ? 'Уведомления для беседы отключены.'
              : 'Уведомления для беседы включены.',
        );
      }
      return;
    }
    if (action == 'info') {
      await _openCircle(d);
      return;
    }
    if (action == 'members') {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: panel,
        builder: (_) => CircleUsersSheet(circleId: id),
      );
      return;
    }
    if (action == 'edit') {
      try {
        // В списке бесед приходит краткая карточка; для формы нужны
        // все поля кружка, иначе сохранение затёрло бы описание и теги.
        final full = await Api.circle(id);
        if (!mounted) return;
        final ok = await Navigator.push<bool>(
          context,
          MaterialPageRoute(
            builder: (_) => CircleEditScreen(circleId: id, initial: full),
          ),
        );
        if (ok == true && mounted) _load(reset: true);
      } catch (e) {
        if (mounted) snack(context, cleanError(e));
      }
    }
  }

  Widget _dialogTile(Map<String, dynamic> d) {
    final id = text(d, ['id']);
    final title = _titleOf(d);
    final last = asMap(d['last_message']);
    final nick = text(d, ['nickname'],
        text(asMap(d['user']), ['nickname']));
    final personal = truthy(d['personal']) || truthy(last['personal']);
    final peerAvatar = avatarUrl(d);
    final online = onlineCount(d);
    final users = _usersCount(d);
    final owner = _isOwner(d);
    var preview = text(last, ['message']);
    if (preview.isEmpty && attachmentMaps(last['attachments']).isNotEmpty) {
      preview = 'Вложение';
    }
    final when = parseTime(pick(d, ['last_msg_time']) ??
        pick(last, ['created_at', 'time', 'date']));
    final unread = int.tryParse(text(d, ['new_msg_count'])) ?? 0;
    final pinned = truthy(d['pinned']);
    final onlineLabel = online <= 0
        ? null
        : personal
            ? 'в сети'
            : '$online онлайн';
    final badges = <Widget>[
      if (onlineLabel != null) _OnlineBadge(text: onlineLabel),
      if (!personal && users > 0)
        _MiniBadge(icon: Icons.people_outline, text: '$users'),
    ];
    final subtitle = (preview.isEmpty && badges.isEmpty)
        ? null
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (preview.isNotEmpty)
                Text(
                  preview,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: unread > 0 ? Colors.white70 : muted,
                    fontWeight: unread > 0 ? FontWeight.w700 : FontWeight.normal,
                  ),
                ),
              if (badges.isNotEmpty)
                Padding(
                  padding: EdgeInsets.only(top: preview.isEmpty ? 0 : 4),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 2,
                    children: badges,
                  ),
                ),
            ],
          );
    return ValueListenableBuilder<Set<String>>(
      valueListenable: AppSettings.mutedChats,
      builder: (context, mutedSet, _) {
        final chatMuted = mutedSet.contains(id);
        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(
            color: panel,
            borderRadius: BorderRadius.circular(16),
          ),
          child: ListTile(
            leading: GestureDetector(
              onTap: personal && nick.isNotEmpty
                  ? () => _openProfile(nick)
                  : null,
              child: _avatarOnline(title, url: peerAvatar, online: online > 0),
            ),
            title: Row(
              children: [
                if (pinned)
                  const Padding(
                    padding: EdgeInsets.only(right: 4),
                    child:
                        Icon(Icons.push_pin_rounded, size: 13, color: muted),
                  ),
                if (chatMuted)
                  const Padding(
                    padding: EdgeInsets.only(right: 4),
                    child: Tooltip(
                      message: 'Уведомления отключены',
                      child: Icon(
                        Icons.notifications_off_outlined,
                        size: 14,
                        color: muted,
                      ),
                    ),
                  ),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            subtitle: subtitle,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (when != null)
                      Text(timeAgo(when),
                          style: const TextStyle(
                              color: Colors.white38, fontSize: 10)),
                    if (unread > 0)
                      Container(
                        margin: const EdgeInsets.only(top: 4),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          unread > 99 ? '99+' : '$unread',
                          style: const TextStyle(
                            color: Colors.black,
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                  ],
                ),
                PopupMenuButton<String>(
                  padding: EdgeInsets.zero,
                  iconSize: 18,
                  tooltip: 'Действия с беседой',
                  color: panel,
                  onSelected: (value) => _dialogAction(d, value),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'mute',
                      child: Text(
                        chatMuted
                            ? 'Включить уведомления'
                            : 'Отключить уведомления',
                      ),
                    ),
                    if (!personal) ...[
                      const PopupMenuItem(
                        value: 'info',
                        child: Text('Информация о беседе'),
                      ),
                      const PopupMenuItem(
                        value: 'members',
                        child: Text('Участники'),
                      ),
                      if (owner)
                        const PopupMenuItem(
                          value: 'edit',
                          child: Text('Редактировать беседу'),
                        ),
                    ],
                  ],
                  icon: const Icon(Icons.more_vert_rounded, color: muted),
                ),
              ],
            ),
            onTap: id.isEmpty
                ? null
                : () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => ChatScreen(
                          circleId: id,
                          title: title,
                          peerNickname: personal ? nick : null,
                          peerName: personal ? title : null,
                          peerAvatar: personal ? peerAvatar : null,
                          circleChat: !personal,
                          onlineLabel: onlineLabel,
                          onOpenCircle: personal ? null : () => _openCircle(d),
                        ),
                      ),
                    );
                    if (mounted) _load(reset: true);
                  },
          ),
        );
      },
    );
  }

  Widget _circleTile(Map<String, dynamic> c) {
    final title = _titleOf(c);
    final nick = text(c, ['nickname']);
    final desc = text(c, ['desc', 'description']);
    final usersRaw = c['users'];
    final users = usersRaw is List
        ? '${usersRaw.length}'
        : (usersRaw?.toString() ?? '');
    final closed = truthy(c['privacy']);
    final inCircle = truthy(c['in_circle']);
    final requested = truthy(c['request_sent']);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(16),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
        leading: avatar(title, radius: 24, url: avatarUrl(c)),
        title: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (nick.isNotEmpty)
              Text('@$nick',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: muted, fontSize: 11)),
            if (desc.isNotEmpty)
              Text(
                desc,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 3,
              children: [
                if (closed)
                  const _MiniBadge(icon: Icons.lock_outline, text: 'закрытый'),
                if (users.isNotEmpty)
                  _MiniBadge(icon: Icons.people_outline, text: users),
                if (inCircle)
                  const _MiniBadge(
                      icon: Icons.check_circle_outline, text: 'вы в кружке'),
                if (requested && !inCircle)
                  const _MiniBadge(
                      icon: Icons.hourglass_bottom_rounded,
                      text: 'заявка отправлена'),
              ],
            ),
          ],
        ),
        trailing: const Icon(Icons.chevron_right_rounded, color: muted),
        onTap: () => _openCircle(c),
      ),
    );
  }
}

class _MiniBadge extends StatelessWidget {
  const _MiniBadge({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: muted),
          const SizedBox(width: 3),
          Text(text, style: const TextStyle(fontSize: 10, color: muted)),
        ],
      );
}

class _OnlineBadge extends StatelessWidget {
  const _OnlineBadge({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: const BoxDecoration(
              color: Color(0xFF4CD964),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 4),
          Text(
            text,
            style: const TextStyle(fontSize: 10, color: Color(0xFF4CD964)),
          ),
        ],
      );
}

/// Аватар с зелёной точкой, если собеседник или участник сейчас в сети.
Widget _avatarOnline(
  String label, {
  double radius = 22,
  double? fontSize,
  String? url,
  required bool online,
}) {
  final child = avatar(label, radius: radius, fontSize: fontSize, url: url);
  if (!online) return child;
  return Stack(
    clipBehavior: Clip.none,
    children: [
      child,
      Positioned(
        right: 0,
        bottom: 0,
        child: Container(
          width: radius * 0.5,
          height: radius * 0.5,
          decoration: BoxDecoration(
            color: const Color(0xFF4CD964),
            shape: BoxShape.circle,
            border: Border.all(color: panel, width: 2),
          ),
        ),
      ),
    ],
  );
}

bool _isOwner(Map<String, dynamic> c) {
  final role = pick(c, ['user_role']);
  if (role != null) {
    return role.toString() == '0' && truthy(c['in_circle']);
  }
  return truthy(c['my']) || truthy(c['owner']) || truthy(c['is_owner']);
}

String _circleTitle(Map<String, dynamic> c) => text(
      c,
      ['title', 'name', 'nickname'],
      'Кружок',
    );

/// Экран кружка: вступление/заявка, чат, настройки владельца, жалоба.
class CircleScreen extends StatefulWidget {
  const CircleScreen({super.key, required this.circleId, this.initial});

  final String circleId;
  final Map<String, dynamic>? initial;

  @override
  State<CircleScreen> createState() => _CircleScreenState();
}

class _CircleScreenState extends State<CircleScreen> {
  Map<String, dynamic>? circle;
  bool loading = true;
  bool busy = false;
  String? error;

  @override
  void initState() {
    super.initState();
    circle = widget.initial == null
        ? null
        : Map<String, dynamic>.from(widget.initial!);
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
      final fresh = await Api.circle(widget.circleId);
      if (!mounted) return;
      setState(() => circle = Map<String, dynamic>.from(fresh));
    } catch (e) {
      if (mounted && circle == null) setState(() => error = cleanError(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _run(Future<void> Function() action, String done,
      {bool reload = true}) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
      if (mounted) snack(context, done);
      if (reload && mounted) await _load();
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _joinOrRequest() async {
    final c = circle;
    if (c == null || busy) return;
    final closed = truthy(c['privacy']);
    if (!closed) {
      await _run(() => Api.enjoyCircle(widget.circleId),
          'Вы вступили в кружок.');
      return;
    }
    final controller = TextEditingController();
    final text0 = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: panel,
        title: const Text('Заявка на вступление'),
        content: TextField(
          controller: controller,
          maxLines: 4,
          maxLength: 500,
          decoration: dec('Расскажите, почему хотите вступить'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Отправить'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (text0 == null || !mounted) return;
    if (text0.isEmpty) {
      snack(context, 'Напишите пару слов о себе.');
      return;
    }
    if (busy) return;
    setState(() => busy = true);
    try {
      await Api.requestCircle(widget.circleId, text0);
      if (!mounted) return;
      setState(() => circle!['request_sent'] = 1);
      snack(context, 'Заявка отправлена.');
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _leave() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: panel,
        title: const Text('Выйти из кружка?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Выйти'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _run(() => Api.leaveCircle(widget.circleId), 'Вы вышли из кружка.');
  }

  Future<void> _toggle(String field, Future<void> Function(bool) action,
      {bool defaultValue = true}) async {
    final c = circle;
    if (c == null || busy) return;
    final current =
        c[field] == null ? defaultValue : truthy(c[field]);
    setState(() => busy = true);
    try {
      await action(!current);
      if (mounted) {
        setState(() => c[field] = !current ? 1 : 0);
      }
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: panel,
        title: const Text('Удалить кружок?'),
        content: const Text('Все сообщения и участники будут удалены.'),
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
    if (ok != true || !mounted) return;
    if (busy) return;
    setState(() => busy = true);
    try {
      await Api.deleteCircle(widget.circleId);
      if (mounted) {
        snack(context, 'Кружок удалён.');
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => busy = false);
        snack(context, cleanError(e));
      }
    }
  }

  Future<void> _clearChat() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: panel,
        title: const Text('Очистить историю чата?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Очистить'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _run(() => Api.clearChat(widget.circleId), 'История чата очищена.',
        reload: false);
  }

  Future<void> _complain() async {
    final type = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: panel,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Пожаловаться на кружок',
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
    await _run(() => Api.reportCircle(widget.circleId, type: type),
        'Жалоба отправлена.', reload: false);
  }

  Future<void> _openChat(String title) async {
    final c = circle;
    final online = c == null ? 0 : onlineCount(c);
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChatScreen(
          circleId: widget.circleId,
          title: title,
          circleChat: true,
          onlineLabel: online > 0 ? '$online онлайн' : null,
        ),
      ),
    );
    if (mounted) _load();
  }

  Future<void> _openEdit() async {
    final c = circle;
    if (c == null) return;
    final ok = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => CircleEditScreen(
          circleId: widget.circleId,
          initial: c,
        ),
      ),
    );
    if (ok == true && mounted) _load();
  }

  Future<void> _openRequests() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: panel,
      builder: (_) => CircleRequestsSheet(circleId: widget.circleId),
    );
    if (mounted) _load();
  }

  void _openMembers() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: panel,
      builder: (_) => CircleUsersSheet(circleId: widget.circleId),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = circle;
    Widget body;
    if (c == null && loading) {
      body = const AppSpinner();
    } else if (c == null) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(error ?? 'Кружок не найден.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: muted)),
              const SizedBox(height: 10),
              OutlinedButton(onPressed: _load, child: const Text('Повторить')),
            ],
          ),
        ),
      );
    } else {
      body = _body(c);
    }
    return Scaffold(
      appBar: AppBar(
        title: NeoAppBarTitle(c == null ? 'Кружок' : _circleTitle(c)),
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

  Widget _body(Map<String, dynamic> c) {
    final title = _circleTitle(c);
    final nick = text(c, ['nickname']);
    final desc = text(c, ['desc', 'description']);
    final url = text(c, ['url']);
    final tags = tagsOf(c);
    final closed = truthy(c['privacy']);
    final anon = truthy(c['anon']);
    final inCircle = truthy(c['in_circle']);
    final requested = truthy(c['request_sent']);
    final owner = _isOwner(c);
    final online = onlineCount(c);
    final usersRaw = c['users'];
    final usersCount = usersRaw is List ? usersRaw.length : (int.tryParse('${usersRaw ?? ''}') ?? 0);
    final requestsCount = int.tryParse(text(c, ['requests_count'])) ?? 0;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
        children: [
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(error!,
                  style: const TextStyle(color: Colors.orangeAccent, fontSize: 12)),
            ),
          Center(child: avatar(title, radius: 46, fontSize: 30, url: avatarUrl(c))),
          const SizedBox(height: 14),
          Center(
            child: Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w800),
            ),
          ),
          if (nick.isNotEmpty)
            Center(child: Text('@$nick', style: const TextStyle(color: muted))),
          const SizedBox(height: 10),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              if (closed)
                const _MiniBadge(icon: Icons.lock_outline, text: 'закрытый кружок'),
              if (anon)
                const _MiniBadge(icon: Icons.theater_comedy_outlined, text: 'анонимный'),
              if (usersCount > 0)
                _MiniBadge(
                    icon: Icons.people_outline,
                    text: '$usersCount ${plural(usersCount, 'участник', 'участника', 'участников')}'),
              if (online > 0) _OnlineBadge(text: '$online онлайн'),
              if (owner)
                const _MiniBadge(icon: Icons.star_outline_rounded, text: 'вы владелец'),
            ],
          ),
          if (desc.isNotEmpty) ...[
            const SizedBox(height: 16),
            LinkifiedText(desc,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, height: 1.5)),
          ],
          if (url.isNotEmpty) ...[
            const SizedBox(height: 8),
            Center(
              child: LinkifiedText(url,
                  forceLink: true,
                  linkStyle: const TextStyle(
                      color: Colors.lightBlueAccent,
                      fontSize: 12,
                      decoration: TextDecoration.underline,
                      decorationColor: Colors.lightBlueAccent),
                  style: const TextStyle(
                      color: Colors.lightBlueAccent, fontSize: 12)),
            ),
          ],
          if (tags.isNotEmpty) ...[
            const SizedBox(height: 10),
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
          if (!inCircle && !owner) ...[
            if (closed)
              SizedBox(
                height: 50,
                child: FilledButton(
                  onPressed: busy || requested ? null : _joinOrRequest,
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black,
                  ),
                  child: Text(
                    requested ? 'Заявка отправлена' : 'Отправить заявку',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              )
            else
              SizedBox(
                height: 50,
                child: FilledButton(
                  onPressed: busy ? null : _joinOrRequest,
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black,
                  ),
                  child: const Text('Вступить',
                      style: TextStyle(fontWeight: FontWeight.w800)),
                ),
              ),
          ],
          if (inCircle || owner) ...[
            SizedBox(
              height: 50,
              child: FilledButton.icon(
                onPressed: () => _openChat(title),
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: Colors.black,
                ),
                icon: const Icon(Icons.forum_outlined),
                label: const Text('Открыть чат',
                    style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _openMembers,
                    icon: const Icon(Icons.people_outline, size: 18),
                    label: const Text('Участники'),
                  ),
                ),
                if (!owner) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: busy ? null : _leave,
                      icon: const Icon(Icons.logout_rounded, size: 18),
                      label: const Text('Выйти'),
                    ),
                  ),
                ],
              ],
            ),
          ],
          if (owner) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: busy ? null : _openEdit,
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: const Text('Редактировать кружок'),
            ),
            if (closed || requestsCount > 0) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _openRequests,
                icon: const Icon(Icons.how_to_reg_outlined, size: 18),
                label: Text('Заявки на вступление${requestsCount > 0 ? ' ($requestsCount)' : ''}'),
              ),
            ],
            const SizedBox(height: 16),
            Container(
              decoration: BoxDecoration(
                color: panel,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                children: [
                  SwitchListTile(
                    value: c['notifications'] == null
                        ? true
                        : truthy(c['notifications']),
                    onChanged: busy
                        ? null
                        : (v) => _toggle('notifications',
                            (value) => Api.circleNotifications(widget.circleId, value)),
                    title: const Text('Уведомления'),
                    subtitle: const Text('Сообщения кружка в списке уведомлений',
                        style: TextStyle(color: muted, fontSize: 11)),
                  ),
                  SwitchListTile(
                    value: c['posts_view'] == null
                        ? true
                        : truthy(c['posts_view']),
                    onChanged: busy
                        ? null
                        : (v) => _toggle('posts_view',
                            (value) => Api.circlePostsView(widget.circleId, value)),
                    title: const Text('Показывать публикации'),
                    subtitle: const Text('Публикации кружка видны в ленте',
                        style: TextStyle(color: muted, fontSize: 11)),
                  ),
                  SwitchListTile(
                    value: truthy(c['pinned']),
                    onChanged: busy
                        ? null
                        : (v) => _toggle('pinned',
                            (value) => Api.pinCircle(widget.circleId, value),
                            defaultValue: false),
                    title: const Text('Закрепить чат'),
                    subtitle: const Text('Закреплённый кружок вверху списка бесед',
                        style: TextStyle(color: muted, fontSize: 11)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: busy ? null : _clearChat,
              icon: const Icon(Icons.cleaning_services_outlined, size: 18),
              label: const Text('Очистить историю чата'),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: busy ? null : _delete,
              style: OutlinedButton.styleFrom(foregroundColor: Colors.redAccent),
              icon: const Icon(Icons.delete_outline, size: 18),
              label: const Text('Удалить кружок'),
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
      ),
    );
  }
}

/// Создание и редактирование кружка (POST /circles, PUT /circles/{id}).
class CircleEditScreen extends StatefulWidget {
  const CircleEditScreen({super.key, this.circleId, this.initial});

  final String? circleId;
  final Map<String, dynamic>? initial;

  @override
  State<CircleEditScreen> createState() => _CircleEditScreenState();
}

class _CircleEditScreenState extends State<CircleEditScreen> {
  final title = TextEditingController();
  final nickname = TextEditingController();
  final desc = TextEditingController();
  final requestDesc = TextEditingController();
  final url = TextEditingController();
  final tags = TextEditingController();
  String? avatarLink;
  String? localAvatar;
  List<String> tagSuggestions = [];
  bool closed = false;
  bool anon = false;
  bool authorOnly = false;
  bool hide = false;
  bool moment = false;
  bool busy = false;
  bool uploading = false;

  @override
  void initState() {
    super.initState();
    final m = widget.initial;
    if (m != null) {
      title.text = text(m, ['title']);
      nickname.text = text(m, ['nickname']);
      desc.text = text(m, ['desc', 'description']);
      requestDesc.text = text(m, ['request_desc']);
      url.text = text(m, ['url']);
      tags.text = tagsOf(m).join(', ');
      avatarLink = avatarUrl(m);
      closed = truthy(m['privacy']);
      anon = truthy(m['anon']);
      authorOnly = truthy(m['can_write']);
      hide = truthy(m['hide']);
      moment = truthy(m['moment']);
    }
    _loadTagSuggestions();
  }

  @override
  void dispose() {
    title.dispose();
    nickname.dispose();
    desc.dispose();
    requestDesc.dispose();
    url.dispose();
    tags.dispose();
    super.dispose();
  }

  Future<void> _loadTagSuggestions() async {
    try {
      final raw = await Api.circleTags();
      final out = <String>[];
      for (final item in raw) {
        final t = item is Map
            ? text(item, ['tag', 'title', 'name', 'text'])
            : (item?.toString() ?? '');
        final clean = t.replaceFirst(RegExp(r'^#'), '').trim();
        if (clean.isNotEmpty && !out.contains(clean)) out.add(clean);
      }
      if (mounted) setState(() => tagSuggestions = out.take(24).toList());
    } catch (_) {
      // Подсказки тегов необязательны.
    }
  }

  Future<void> _pickAvatar() async {
    if (uploading || busy) return;
    try {
      final photo = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 90,
      );
      if (photo == null || !mounted) return;
      setState(() => uploading = true);
      final link = await Api.uploadPhoto(photo);
      if (!mounted) return;
      setState(() {
        avatarLink = link;
        localAvatar = photo.path;
      });
    } catch (e) {
      if (mounted) snack(context, 'Не удалось загрузить аватар: ${cleanError(e)}');
    } finally {
      if (mounted) setState(() => uploading = false);
    }
  }

  void _addTag(String tag) {
    final current = tags.text
        .split(RegExp(r'[,\s]+'))
        .map((s) => s.replaceFirst(RegExp(r'^#'), '').trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (current.contains(tag)) return;
    current.add(tag);
    setState(() => tags.text = current.join(', '));
  }

  Future<void> _save() async {
    if (busy || uploading) return;
    final titleValue = title.text.trim();
    if (titleValue.isEmpty) {
      snack(context, 'Название кружка не может быть пустым.');
      return;
    }
    final tagsList = tags.text
        .split(RegExp(r'[,\s]+'))
        .map((s) => s.replaceFirst(RegExp(r'^#'), '').trim())
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList();
    if (tagsList.length > 20) {
      snack(context, 'Можно указать не больше 20 тегов.');
      return;
    }
    final data = <String, Object?>{
      'title': titleValue,
      'nickname': nickname.text.trim(),
      'avatar': avatarLink ?? '',
      'desc': desc.text.trim(),
      'privacy': closed ? 1 : 0,
      'anon': anon ? 1 : 0,
      'can_write': authorOnly ? 1 : 0,
      'hide': hide ? 1 : 0,
      'request_desc': requestDesc.text.trim(),
      'tags': tagsList,
      'url': url.text.trim(),
      'moment': moment ? 1 : 0,
    };
    setState(() => busy = true);
    try {
      if (widget.circleId == null) {
        await Api.createCircle(data);
      } else {
        await Api.updateCircle(widget.circleId!, data);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget _avatarPreview() {
    final local = localAvatar;
    if (local != null && local.isNotEmpty) {
      return CircleAvatar(
        radius: 44,
        backgroundColor: Colors.white12,
        backgroundImage: FileImage(File(local)),
      );
    }
    return avatar(
      title.text.trim().isEmpty ? 'К' : title.text.trim(),
      radius: 44,
      fontSize: 28,
      url: avatarLink,
    );
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.circleId != null;
    return Scaffold(
      appBar: AppBar(
        title: NeoAppBarTitle(editing ? 'Редактировать кружок' : 'Новый кружок'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: TextButton(
              onPressed: busy || uploading ? null : _save,
              child: Text(busy ? 'Сохраняем…' : 'Сохранить'),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 40),
        children: [
          Center(
            child: Stack(
              children: [
                GestureDetector(onTap: _pickAvatar, child: _avatarPreview()),
                Positioned(
                  right: -2,
                  bottom: -2,
                  child: Material(
                    color: Colors.white,
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: _pickAvatar,
                      child: Padding(
                        padding: const EdgeInsets.all(7),
                        child: uploading
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.black,
                                ),
                              )
                            : const Icon(Icons.camera_alt_rounded,
                                size: 18, color: Colors.black),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          TextField(
            controller: title,
            maxLength: 100,
            decoration: dec('Название кружка'),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: nickname,
            autocorrect: false,
            decoration: dec('Никнейм кружка (латиницей, необязательно)'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: desc,
            maxLines: 4,
            maxLength: 1000,
            decoration: dec('Описание'),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: url,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: dec('Ссылка'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: tags,
            decoration: dec('Теги через запятую'),
          ),
          if (tagSuggestions.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: tagSuggestions
                  .map((t) => ActionChip(
                        label: Text('#$t'),
                        onPressed: () => _addTag(t),
                      ))
                  .toList(),
            ),
          ],
          const SizedBox(height: 16),
          Container(
            decoration: BoxDecoration(
              color: panel,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              children: [
                SwitchListTile(
                  value: closed,
                  onChanged: (v) => setState(() => closed = v),
                  title: const Text('Закрытый кружок'),
                  subtitle: const Text(
                    'Вступить можно только по заявке, которую одобрит автор.',
                    style: TextStyle(color: muted, fontSize: 11),
                  ),
                ),
                if (closed) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: TextField(
                      controller: requestDesc,
                      maxLines: 3,
                      maxLength: 500,
                      decoration: dec('Что написать в заявке'),
                    ),
                  ),
                ],
                SwitchListTile(
                  value: anon,
                  onChanged: (v) => setState(() => anon = v),
                  title: const Text('Анонимный кружок'),
                  subtitle: const Text(
                    'Участники не видят имён друг друга.',
                    style: TextStyle(color: muted, fontSize: 11),
                  ),
                ),
                SwitchListTile(
                  value: authorOnly,
                  onChanged: (v) => setState(() => authorOnly = v),
                  title: const Text('Писать может только автор'),
                  subtitle: const Text(
                    'Остальные участники только читают.',
                    style: TextStyle(color: muted, fontSize: 11),
                  ),
                ),
                SwitchListTile(
                  value: hide,
                  onChanged: (v) => setState(() => hide = v),
                  title: const Text('Скрыть из каталога'),
                  subtitle: const Text(
                    'Кружок не будет показываться в общем списке.',
                    style: TextStyle(color: muted, fontSize: 11),
                  ),
                ),
                SwitchListTile(
                  value: moment,
                  onChanged: (v) => setState(() => moment = v),
                  title: const Text('Момент'),
                  subtitle: const Text(
                    'Показывать кружок в разделе моментов.',
                    style: TextStyle(color: muted, fontSize: 11),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          SizedBox(
            height: 52,
            child: FilledButton(
              onPressed: busy || uploading ? null : _save,
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: Colors.black,
              ),
              child: busy
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(editing ? 'СОХРАНИТЬ' : 'СОЗДАТЬ КРУЖОК',
                      style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
          ),
        ],
      ),
    );
  }
}

/// Заявки на вступление в закрытый кружок.
class CircleRequestsSheet extends StatefulWidget {
  const CircleRequestsSheet({super.key, required this.circleId});

  final String circleId;

  @override
  State<CircleRequestsSheet> createState() => _CircleRequestsSheetState();
}

class _CircleRequestsSheetState extends State<CircleRequestsSheet> {
  List<Map<String, dynamic>> items = [];
  final Set<String> busy = {};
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
      final raw = await Api.circleRequests(widget.circleId);
      if (!mounted) return;
      setState(() => items = raw.whereType<Map>().map(asMap).toList());
    } catch (e) {
      if (mounted) setState(() => error = cleanError(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _answer(Map<String, dynamic> r, bool accept) async {
    final id = text(r, ['id']);
    if (id.isEmpty || busy.contains(id)) return;
    setState(() => busy.add(id));
    try {
      await Api.answerCircleRequest(widget.circleId, id, result: accept ? 1 : 0);
      if (mounted) {
        setState(() => items.removeWhere((x) => text(x, ['id']) == id));
        snack(context, accept ? 'Заявка принята.' : 'Заявка отклонена.');
      }
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    } finally {
      if (mounted) setState(() => busy.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.of(context).size.height * 0.7;
    return SafeArea(
      child: SizedBox(
        height: height,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 8, 8),
              child: Row(
                children: [
                  const Expanded(
                    child: Text('Заявки на вступление',
                        style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Expanded(child: _body()),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    if (loading && items.isEmpty) {
      return const AppSpinner();
    }
    if (error != null && items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(error!, style: const TextStyle(color: muted)),
        ),
      );
    }
    if (items.isEmpty) {
      return const Center(
        child: Text('Заявок нет.', style: TextStyle(color: muted)),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 20),
      itemCount: items.length,
      itemBuilder: (_, i) {
        final r = items[i];
        final user = asMap(r['user']);
        final name = text(r, ['nickname', 'name'],
            text(user, ['nickname', 'name'], 'Пользователь'));
        final id = text(r, ['id']);
        final isBusy = busy.contains(id);
        final av = avatarUrl(r) ?? avatarUrl(user);
        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: soft,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              avatar(name, radius: 20, url: av),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('@${name.replaceFirst(RegExp(r'^@'), '')}',
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    if (text(r, ['request', 'message']).isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: LinkifiedText(text(r, ['request', 'message'])),
                      ),
                  ],
                ),
              ),
              if (isBusy)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else ...[
                IconButton(
                  onPressed: () => _answer(r, true),
                  icon: const Icon(Icons.check_rounded, color: Colors.lightGreenAccent),
                ),
                IconButton(
                  onPressed: () => _answer(r, false),
                  icon: const Icon(Icons.close_rounded, color: Colors.redAccent),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// Участники кружка.
class CircleUsersSheet extends StatefulWidget {
  const CircleUsersSheet({super.key, required this.circleId});

  final String circleId;

  @override
  State<CircleUsersSheet> createState() => _CircleUsersSheetState();
}

class _CircleUsersSheetState extends State<CircleUsersSheet> {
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
      final raw = await Api.circleUsers(widget.circleId, limit: 100);
      if (!mounted) return;
      final list = raw.whereType<Map>().map((item) {
        final wrapper = asMap(item);
        final user =
            asMap(wrapper['user'] is Map ? wrapper['user'] : wrapper);
        final merged = <String, dynamic>{...wrapper, ...user};
        // role и online обычно лежат рядом с user, а не внутри него.
        for (final key in [
          'role',
          'online',
          'online_count',
          'users_online',
          'last_seen',
          'last_activity',
        ]) {
          if (wrapper[key] != null) merged[key] = wrapper[key];
        }
        return merged;
      }).toList();
      final hasOnline = list.any(
          (u) => pick(u, ['online', 'online_count', 'users_online']) != null);
      if (hasOnline) {
        final online = list.where((u) => onlineCount(u) > 0).toList();
        final rest = list.where((u) => onlineCount(u) <= 0).toList();
        list
          ..clear()
          ..addAll(online)
          ..addAll(rest);
      }
      setState(() => users = list);
    } catch (e) {
      if (mounted) setState(() => error = cleanError(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.of(context).size.height * 0.7;
    Widget body;
    if (loading) {
      body = const AppSpinner();
    } else if (error != null) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(error!, style: const TextStyle(color: muted)),
        ),
      );
    } else if (users.isEmpty) {
      body = const Center(
        child: Text('Участников пока нет.', style: TextStyle(color: muted)),
      );
    } else {
      body = ListView.builder(
        padding: const EdgeInsets.only(bottom: 20),
        itemCount: users.length,
        itemBuilder: (_, i) {
          final u = users[i];
          final nick = text(u, ['nickname']);
          final name = text(u, ['name'], nick.isEmpty ? 'Участник' : nick);
          final online = onlineCount(u) > 0;
          final sub = <Widget>[
            if (nick.isNotEmpty)
              Text('@$nick', style: const TextStyle(color: muted)),
            if (online)
              const Padding(
                padding: EdgeInsets.only(top: 2),
                child: _OnlineBadge(text: 'в сети'),
              ),
          ];
          return ListTile(
            leading: _avatarOnline(name, url: avatarUrl(u), online: online),
            title: Text(name),
            subtitle: sub.isEmpty
                ? null
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: sub,
                  ),
            onTap: nick.isEmpty
                ? null
                : () {
                    Navigator.pop(context);
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => PublicProfile(nickname: nick),
                      ),
                    );
                  },
          );
        },
      );
    }
    return SafeArea(
      child: SizedBox(
        height: height,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 8, 8),
              child: Row(
                children: [
                  const Expanded(
                    child: Text('Участники',
                        style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}
