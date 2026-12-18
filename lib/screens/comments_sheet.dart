import 'package:flutter/material.dart';

import '../api.dart';
import '../util.dart';

Future<void> showCommentsSheet(
    BuildContext context, String postId, String? myId) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: panel,
    builder: (_) => CommentsSheet(postId: postId, myId: myId),
  );
}

class CommentsSheet extends StatefulWidget {
  const CommentsSheet({super.key, required this.postId, required this.myId});

  final String postId;
  final String? myId;

  @override
  State<CommentsSheet> createState() => _CommentsSheetState();
}

class _CommentsSheetState extends State<CommentsSheet> {
  final input = TextEditingController();
  List<Map<String, dynamic>> rows = [];
  bool loading = true;
  bool sending = false;
  String? error;
  Map<String, dynamic>? replyTo;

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
      final data = await Api.comments(widget.postId);
      if (!mounted) return;
      setState(() => rows = data.whereType<Map>().map(asMap).toList());
    } catch (e) {
      // Чтение комментариев не подтверждено API — отправка при этом работает.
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
      await Api.addComment(
        widget.postId,
        body,
        replyTo: replyTo == null ? 0 : text(replyTo!, ['id']),
      );
      input.clear();
      if (mounted) {
        setState(() => replyTo = null);
        snack(context, 'Комментарий отправлен.');
      }
      await _load();
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> _delete(String id) async {
    try {
      await Api.deleteComment(id);
      if (mounted) setState(() => rows.removeWhere((r) => text(r, ['id']) == id));
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        18,
        20,
        18,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Комментарии',
              style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
          const SizedBox(height: 12),
          if (loading)
            const Padding(
              padding: EdgeInsets.all(20),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'Список комментариев недоступен: $error',
                style: const TextStyle(color: muted, fontSize: 12),
              ),
            )
          else if (rows.isEmpty)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text('Комментариев пока нет.',
                  style: TextStyle(color: muted)),
            )
          else
            SizedBox(
              height: 260,
              child: ListView(
                children: rows.map(_tile).toList(),
              ),
            ),
          const SizedBox(height: 10),
          if (replyTo != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Ответ для @${_nick(replyTo!)}',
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
                  maxLength: 500,
                  decoration: dec('Написать комментарий'),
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
    );
  }

  String _nick(Map<String, dynamic> m) =>
      text(m, ['nickname'], text(asMap(m['user']), ['nickname'], 'пользователь'));

  Widget _tile(Map<String, dynamic> m) {
    final id = text(m, ['id']);
    final ownerId = pick(m, ['user_id']) ?? pick(asMap(m['user']), ['id', 'user_id']);
    final own = ownerId != null &&
        widget.myId != null &&
        ownerId.toString() == widget.myId;
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text(_nick(m)),
      subtitle: Text(text(m, ['comment', 'text'])),
      onTap: () => setState(() => replyTo = m),
      trailing: own && id.isNotEmpty
          ? IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: () => _delete(id),
              icon: const Icon(Icons.delete_outline, size: 20, color: muted),
            )
          : null,
    );
  }
}
