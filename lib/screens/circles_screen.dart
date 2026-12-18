import 'package:flutter/material.dart';

import '../api.dart';
import '../util.dart';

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
          if (loading)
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
          ...items.map((d) {
            final id = text(d, ['id']);
            final title = _title(d);
            final last = text(asMap(d['last_message']), ['message']);
            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              decoration: BoxDecoration(
                color: panel,
                borderRadius: BorderRadius.circular(16),
              ),
              child: ListTile(
                leading: avatar(title),
                title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: last.isEmpty
                    ? null
                    : Text(last,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: muted)),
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
          }),
        ],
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
  List<Map<String, dynamic>> items = [];
  bool loading = true;
  bool sending = false;
  String? error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final raw = await Api.circleMessages(widget.id);
      final list = raw.whereType<Map>().map(asMap).toList();
      // Порядок в ответе не подтверждён: упорядочиваем по id, если он числовой.
      final ids = list.map((m) => int.tryParse(text(m, ['id']))).toList();
      if (list.length > 1 && !ids.contains(null)) {
        list.sort((a, b) => int.parse(text(a, ['id']))
            .compareTo(int.parse(text(b, ['id']))));
      }
      if (mounted) setState(() => items = list);
    } catch (e) {
      if (mounted) setState(() => error = cleanError(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _send() async {
    final body = input.text.trim();
    if (body.isEmpty || sending) return;
    setState(() => sending = true);
    try {
      await Api.sendMessage(widget.id, body);
      input.clear();
      await _load();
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
      body = ListView(
        padding: const EdgeInsets.all(14),
        children: items.map(_bubble).toList(),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded)),
        ],
      ),
      body: Column(
        children: [
          Expanded(child: body),
          SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                12,
                8,
                4,
                MediaQuery.of(context).viewInsets.bottom + 8,
              ),
              child: Row(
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
            ),
          ),
        ],
      ),
    );
  }

  Widget _bubble(Map<String, dynamic> m) {
    final mine = truthy(m['my']);
    final id = text(m, ['id']);
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: mine && id.isNotEmpty ? () => _delete(id) : null,
        child: Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          constraints: BoxConstraints(
            maxWidth: MediaQuery.of(context).size.width * 0.78,
          ),
          decoration: BoxDecoration(
            color: mine ? Colors.white : panel,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(
            text(m, ['message', 'text']),
            style: TextStyle(color: mine ? Colors.black : Colors.white),
          ),
        ),
      ),
    );
  }
}
