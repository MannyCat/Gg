import 'dart:async';

import 'package:flutter/material.dart';

import '../api.dart';
import '../screens/chat_screen.dart';
import '../util.dart';
import 'app_spinner.dart';

/// Что выбрал пользователь в листе «Поделиться».
enum ShareAction { ownFeed, copyLink, dialog }

class SharePick {
  const SharePick(this.action, {this.dialog});

  final ShareAction action;
  final Map<String, dynamic>? dialog;
}

/// Вложение для отправки публикации в беседу (формат как на сайте).
Map<String, Object?> sharedPostAttachment(Map<String, dynamic> post) {
  final id = postId(post);
  final parsed = int.tryParse(id);
  return {
    'type': 'post',
    'id_post': parsed ?? id,
    'data': post,
  };
}

/// Вложение для отправки секрета в беседу (формат как на сайте).
Map<String, Object?> sharedSecretAttachment(Map<String, dynamic> secret) {
  final id = text(secret, ['id']);
  final parsed = int.tryParse(id);
  return {
    'type': 'secret',
    'id_secret': parsed ?? id,
    'data': secret,
  };
}

/// Лист «Поделиться»: выбрать беседу, опубликовать у себя или скопировать
/// ссылку. Возвращает выбор пользователя или null, если лист закрыли.
Future<SharePick?> showShareSheet(BuildContext context) {
  return showModalBottomSheet<SharePick>(
    context: context,
    isScrollControlled: true,
    backgroundColor: panel,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (_) => const _ShareSheet(),
  );
}

class _ShareSheet extends StatefulWidget {
  const _ShareSheet();

  @override
  State<_ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends State<_ShareSheet> {
  final search = TextEditingController();
  Timer? _debounce;
  List<Map<String, dynamic>> dialogs = [];
  String? error;
  bool loading = true;
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    search.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _load);
  }

  Future<void> _load() async {
    final id = ++_requestId;
    if (mounted) {
      setState(() {
        loading = true;
        error = null;
      });
    }
    try {
      final q = search.text.trim();
      final raw = await Api.dialogs(
        limit: 50,
        q: q.isEmpty ? null : q,
        my: true,
      );
      if (!mounted || id != _requestId) return;
      setState(() {
        dialogs = raw.whereType<Map>().map(asMap).toList();
        loading = false;
      });
    } catch (e) {
      if (!mounted || id != _requestId) return;
      setState(() {
        error = cleanError(e);
        loading = false;
      });
    }
  }

  void _pickDialog(Map<String, dynamic> d) {
    Navigator.pop(context, SharePick(ShareAction.dialog, dialog: d));
  }

  String _titleOf(Map<String, dynamic> m) => text(
        m,
        ['title', 'name', 'nickname'],
        text(asMap(m['user']), ['name', 'nickname'], 'Беседа'),
      );

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: media.size.height * 0.78,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  margin: const EdgeInsets.only(top: 8, bottom: 4),
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: muted.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 4, 6, 8),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Поделиться',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Закрыть',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded, color: muted),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: TextField(
                  controller: search,
                  onChanged: _onSearchChanged,
                  onSubmitted: (_) => _load(),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Найти человека или кружок',
                    hintStyle: const TextStyle(color: Colors.white38),
                    prefixIcon:
                        const Icon(Icons.search_rounded, color: muted),
                    filled: true,
                    fillColor: soft,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide.none,
                    ),
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: _actionTile(
                        icon: Icons.repeat_rounded,
                        label: 'В своей ленте',
                        onTap: () => Navigator.pop(
                          context,
                          const SharePick(ShareAction.ownFeed),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _actionTile(
                        icon: Icons.link_rounded,
                        label: 'Скопировать ссылку',
                        onTap: () => Navigator.pop(
                          context,
                          const SharePick(ShareAction.copyLink),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(18, 2, 18, 6),
                child: Text(
                  'Отправить в беседу',
                  style: TextStyle(
                    color: muted,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Expanded(child: _body()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _actionTile({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return Material(
      color: soft,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          child: Row(
            children: [
              Icon(icon, size: 20, color: Colors.lightBlueAccent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body() {
    if (loading && dialogs.isEmpty) {
      return const Center(child: AppSpinner());
    }
    if (error != null && dialogs.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: muted),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: _load,
                child: const Text('Повторить'),
              ),
            ],
          ),
        ),
      );
    }
    if (dialogs.isEmpty) {
      return Center(
        child: Text(
          search.text.trim().isEmpty
              ? 'Нет бесед'
              : 'Ничего не найдено',
          style: const TextStyle(color: muted),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
      itemCount: dialogs.length,
      itemBuilder: (_, i) {
        final d = dialogs[i];
        final title = _titleOf(d);
        final nick = text(
          d,
          ['nickname'],
          text(asMap(d['user']), ['nickname']),
        );
        final personal = truthy(d['personal']) ||
            truthy(asMap(d['last_message'])['personal']);
        return ListTile(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          leading: avatar(
            title,
            radius: 20,
            url: avatarUrl(d),
          ),
          title: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          subtitle: nick.isEmpty || nick == title
              ? null
              : Text(
                  '@$nick',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: muted, fontSize: 11.5),
                ),
          trailing: Icon(
            personal
                ? Icons.person_outline_rounded
                : Icons.groups_outlined,
            size: 18,
            color: muted,
          ),
          onTap: () => _pickDialog(d),
        );
      },
    );
  }
}

/// Открывает беседу из списка и прикрепляет к сообщению публикацию или
/// секрет — пользователь может добавить текст и отправить.
Future<void> openSharedInDialog(
  BuildContext context,
  Map<String, dynamic> dialog,
  Map<String, Object?> attachment,
) async {
  final id = text(dialog, ['id']);
  if (id.isEmpty) return;
  final last = asMap(dialog['last_message']);
  final personal =
      truthy(dialog['personal']) || truthy(last['personal']);
  final title = text(
    dialog,
    ['title', 'name', 'nickname'],
    text(asMap(dialog['user']), ['name', 'nickname'], 'Беседа'),
  );
  final nick = text(
    dialog,
    ['nickname'],
    text(asMap(dialog['user']), ['nickname']),
  );
  await Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => ChatScreen(
        circleId: id,
        title: title,
        peerNickname: personal && nick.isNotEmpty ? nick : null,
        peerName: personal ? title : null,
        peerAvatar: personal ? avatarUrl(dialog) : null,
        circleChat: !personal,
        initialAttachment: attachment,
      ),
    ),
  );
}
