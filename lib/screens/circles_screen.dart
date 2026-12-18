import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api.dart';
import '../util.dart';
import '../widgets/image_viewer.dart';

const _timeKeys = ['created_at', 'date', 'time', 'created', 'ts', 'timestamp'];

String _shortTime(DateTime d) =>
    sameDay(d, DateTime.now()) ? hhmm(d) : dayLabel(d);

/// Вкладка «Кружки»: список диалогов с msg.grustnogram.ru.
/// Формат ответа известен лишь частично (id, last_message.message),
/// поэтому поля читаются осторожно.
class CirclesTab extends StatefulWidget {
  const CirclesTab({super.key});

  @override
  State<CirclesTab> createState() => _CirclesTabState();
}

class _CirclesTabState extends State<CirclesTab> {
  List<Map<String, dynamic>> items = [];
  bool loading = true;
  String? error;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final raw = await Api.dialogs();
      if (!mounted) return;
      setState(() => items = raw.whereType<Map>().map(asMap).toList());
    } catch (e) {
      if (mounted) setState(() => error = cleanError(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  String _title(Map<String, dynamic> d) => text(
        d,
        ['title', 'name', 'nickname'],
        text(asMap(d['user']), ['name', 'nickname'], 'Диалог'),
      );

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: load,
      child: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          const Text('Кружки',
              style: TextStyle(fontSize: 25, fontWeight: FontWeight.w800)),
          const SizedBox(height: 18),
          if (loading && items.isEmpty)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(30),
                child: CircularProgressIndicator(),
              ),
            ),
          if (error != null)
            Container(
              padding: const EdgeInsets.all(17),
              decoration: BoxDecoration(
                color: panel,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Кружки не загрузились',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 7),
                  Text(error!,
                      style: const TextStyle(color: muted, fontSize: 12)),
                  TextButton(onPressed: load, child: const Text('Повторить')),
                ],
              ),
            ),
          if (!loading && error == null && items.isEmpty)
            const Padding(
              padding: EdgeInsets.all(30),
              child: Text('Диалогов пока нет.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: muted)),
            ),
          ...items.map(_tile),
        ],
      ),
    );
  }

  Widget _tile(Map<String, dynamic> d) {
    final id = text(d, ['id']);
    final title = _title(d);
    final last = asMap(d['last_message']);
    final preview = text(last, ['message']);
    final when = parseTime(pick(last, _timeKeys));
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(16),
      ),
      child: ListTile(
        leading: avatar(title, url: avatarUrl(d)),
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: preview.isEmpty
            ? null
            : Text(preview,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: muted)),
        trailing: when == null
            ? null
            : Text(_shortTime(when),
                style: const TextStyle(color: Colors.white38, fontSize: 11)),
        onTap: id.isEmpty
            ? null
            : () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ChatScreen(id: id, title: title),
                  ),
                ),
      ),
    );
  }
}

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.id, required this.title});

  final String id;
  final String title;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final input = TextEditingController();
  final scroll = ScrollController();
  Timer? timer;
  List<Map<String, dynamic>> items = [];
  bool loading = true;
  bool sending = false;
  String? error;
  String? myId;
  Map<String, dynamic>? replyTo;

  @override
  void initState() {
    super.initState();
    _loadMe();
    _load(forceBottom: true);
    // Автообновление: новые сообщения подтягиваются раз в 10 секунд.
    timer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (mounted && !sending) _load(silent: true);
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    input.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> _loadMe() async {
    try {
      final u = await Api.me();
      myId = pick(u, ['id', 'user_id'])?.toString();
      if (mounted) setState(() {});
    } catch (_) {
      // Без своего id опираемся на признак my из сообщений.
    }
  }

  Future<void> _load({bool silent = false, bool forceBottom = false}) async {
    if (!silent) {
      setState(() {
        loading = true;
        error = null;
      });
    }
    try {
      final raw = await Api.circleMessages(widget.id);
      final list = raw.whereType<Map>().map(asMap).toList();
      // Порядок в ответе не подтверждён: упорядочиваем по id, если он числовой.
      final ids = list.map((m) => int.tryParse(text(m, ['id']))).toList();
      if (list.length > 1 && !ids.contains(null)) {
        list.sort((a, b) => int.parse(text(a, ['id']))
            .compareTo(int.parse(text(b, ['id']))));
      }
      if (!mounted) return;
      final atBottom = !scroll.hasClients ||
          scroll.position.pixels >= scroll.position.maxScrollExtent - 120;
      final changed = list.length != items.length ||
          (list.isNotEmpty &&
              items.isNotEmpty &&
              text(list.last, ['id']) != text(items.last, ['id']));
      if (changed || !silent) setState(() => items = list);
      if (forceBottom || (changed && atBottom)) _toBottom();
    } catch (e) {
      if (mounted && !silent) setState(() => error = cleanError(e));
    } finally {
      if (mounted && !silent) setState(() => loading = false);
    }
  }

  void _toBottom() {
    void jump() {
      if (scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent);
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      jump();
      // Высота пузырьков уточняется после отрисовки — прыгаем ещё раз.
      Future.delayed(const Duration(milliseconds: 150), () {
        if (mounted) jump();
      });
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  Future<void> _send() async {
    final body = input.text.trim();
    if (body.isEmpty || sending) return;
    setState(() => sending = true);
    try {
      await Api.sendMessage(
        widget.id,
        body,
        replyTo: replyTo == null ? 0 : text(replyTo!, ['id']),
      );
      input.clear();
      if (mounted) setState(() => replyTo = null);
      await _load(silent: true, forceBottom: true);
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> _delete(String id) async {
    try {
      await Api.deleteMessage(id);
      if (mounted) {
        setState(() => items.removeWhere((m) => text(m, ['id']) == id));
      }
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    }
  }

  bool _isMine(Map<String, dynamic> m) {
    if (truthy(m['my'])) return true;
    final uid = pick(m, ['user_id']) ?? pick(asMap(m['user']), ['id', 'user_id']);
    return myId != null && uid != null && uid.toString() == myId;
  }

  String _author(Map<String, dynamic> m) =>
      text(m, ['nickname', 'name'], text(asMap(m['user']), ['name', 'nickname']));

  Map<String, dynamic>? _replyOf(Map<String, dynamic> m) {
    final inline = asMap(m['reply_msg']);
    if (inline.isNotEmpty) return inline;
    final rid = text(m, ['reply_to']);
    if (rid.isEmpty || rid == '0') return null;
    for (final x in items) {
      if (text(x, ['id']) == rid) return x;
    }
    return null;
  }

  Future<void> _actions(Map<String, dynamic> m) async {
    final id = text(m, ['id']);
    final body = text(m, ['message', 'text']);
    final mine = _isMine(m);
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: panel,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (id.isNotEmpty)
              ListTile(
                leading: const Icon(Icons.reply_rounded),
                title: const Text('Ответить'),
                onTap: () => Navigator.pop(ctx, 'reply'),
              ),
            if (body.isNotEmpty)
              ListTile(
                leading: const Icon(Icons.copy_rounded),
                title: const Text('Копировать текст'),
                onTap: () => Navigator.pop(ctx, 'copy'),
              ),
            if (mine && id.isNotEmpty)
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: const Text('Удалить'),
                onTap: () => Navigator.pop(ctx, 'delete'),
              ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'reply':
        setState(() => replyTo = m);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: body));
        if (mounted) snack(context, 'Текст скопирован.');
      case 'delete':
        await _delete(id);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (loading && items.isEmpty) {
      body = const Center(child: CircularProgressIndicator());
    } else if (error != null && items.isEmpty) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(error!, style: const TextStyle(color: muted)),
        ),
      );
    } else if (items.isEmpty) {
      body = const Center(
        child: Text('Сообщений пока нет.', style: TextStyle(color: muted)),
      );
    } else {
      body = RefreshIndicator(
        onRefresh: () => _load(silent: true),
        child: ListView.builder(
          controller: scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(14),
          itemCount: items.length,
          itemBuilder: (_, i) {
            final m = items[i];
            final t = parseTime(pick(m, _timeKeys));
            final prev = i > 0 ? parseTime(pick(items[i - 1], _timeKeys)) : null;
            return Column(
              children: [
                if (t != null && (prev == null || !sameDay(t, prev)))
                  _dayChip(t),
                _bubble(m, t),
              ],
            );
          },
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            onPressed: () => _load(forceBottom: true),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(child: body),
          _composer(),
        ],
      ),
    );
  }

  Widget _composer() => SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            12,
            8,
            4,
            MediaQuery.of(context).viewInsets.bottom + 8,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (replyTo != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6, right: 8),
                  child: Row(
                    children: [
                      const Icon(Icons.reply_rounded, size: 18, color: muted),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${_author(replyTo!)} ${text(replyTo!, ['message', 'text'])}'
                              .trim(),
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
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: input,
                      minLines: 1,
                      maxLines: 4,
                      decoration: dec('Сообщение'),
                    ),
                  ),
                  IconButton(
                    onPressed: sending ? null : _send,
                    icon: const Icon(Icons.send_rounded),
                  ),
                ],
              ),
            ],
          ),
        ),
      );

  Widget _dayChip(DateTime d) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: panel,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(dayLabel(d),
                style: const TextStyle(color: muted, fontSize: 11)),
          ),
        ),
      );

  Widget _bubble(Map<String, dynamic> m, DateTime? when) {
    final mine = _isMine(m);
    final author = mine ? '' : _author(m);
    final message = text(m, ['message', 'text']);
    final reply = _replyOf(m);
    final urls = attachmentUrls(m['attachments']);
    final fg = mine ? Colors.black : Colors.white;
    final subtle = mine ? Colors.black54 : Colors.white38;

    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: () => _actions(m),
        child: Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.fromLTRB(14, 9, 14, 7),
          constraints: BoxConstraints(
            maxWidth: MediaQuery.of(context).size.width * 0.8,
          ),
          decoration: BoxDecoration(
            color: mine ? Colors.white : panel,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (author.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Text(author,
                      style: const TextStyle(
                        color: Colors.lightBlueAccent,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      )),
                ),
              if (reply != null) _quote(reply, mine),
              if (message.isNotEmpty)
                Text(message, style: TextStyle(color: fg, height: 1.35)),
              ...urls.map((u) => _attachment(u, mine)),
              if (when != null)
                Align(
                  alignment: Alignment.centerRight,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(hhmm(when),
                        style: TextStyle(color: subtle, fontSize: 10)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _quote(Map<String, dynamic> r, bool mine) {
    final who = _author(r);
    final body = text(r, ['message', 'text']);
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.only(left: 8),
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(color: mine ? Colors.black45 : muted, width: 2),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (who.isNotEmpty)
            Text(who,
                style: TextStyle(
                  color: mine ? Colors.black87 : Colors.lightBlueAccent,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                )),
          Text(body,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: mine ? Colors.black54 : Colors.white60,
                fontSize: 12,
              )),
        ],
      ),
    );
  }

  Widget _attachment(String url, bool mine) {
    if (looksLikeImage(url)) {
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: GestureDetector(
          onTap: () => ImageViewer.open(context, url),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.network(
              url,
              width: 220,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox(
                height: 80,
                child: Center(
                  child: Icon(Icons.broken_image_outlined, color: muted),
                ),
              ),
            ),
          ),
        ),
      );
    }
    return InkWell(
      onTap: () async {
        await Clipboard.setData(ClipboardData(text: url));
        if (mounted) snack(context, 'Ссылка на вложение скопирована.');
      },
      child: Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.attach_file_rounded,
                size: 16, color: mine ? Colors.black54 : muted),
            const SizedBox(width: 4),
            Text('Вложение (нажмите, чтобы скопировать ссылку)',
                style: TextStyle(
                  fontSize: 12,
                  color: mine ? Colors.black54 : muted,
                )),
          ],
        ),
      ),
    );
  }
}
