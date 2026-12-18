import 'package:flutter/material.dart';

import '../api.dart';
import '../util.dart';
import 'profile_screen.dart';

/// Поиск по точному никнейму.
/// Маршрут общего поиска пользователей в API неизвестен, поэтому
/// используется подтверждённый GET /users/{nickname}.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final controller = TextEditingController();
  Map<String, dynamic>? found;
  bool busy = false;
  String? error;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = controller.text.trim().replaceFirst(RegExp(r'^@'), '');
    if (q.isEmpty) return;
    setState(() {
      busy = true;
      error = null;
      found = null;
    });
    try {
      final u = await Api.user(q);
      if (mounted) setState(() => found = u);
    } catch (e) {
      if (mounted) setState(() => error = cleanError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final u = found;
    return Scaffold(
      appBar: AppBar(title: const Text('Найти человека')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: controller,
                    autocorrect: false,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _search(),
                    decoration: dec('Никнейм'),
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
          if (error != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(error!,
                  style: const TextStyle(color: Colors.orangeAccent)),
            ),
          if (u != null)
            ListTile(
              leading: avatar(text(u, ['name'], text(u, ['nickname'])),
                  url: avatarUrl(u)),
              title: Text(text(u, ['name'], text(u, ['nickname']))),
              subtitle: Text('@${text(u, ['nickname'])}',
                  style: const TextStyle(color: muted)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => PublicProfile(nickname: text(u, ['nickname'])),
                ),
              ),
            ),
          if (u == null && error == null && !busy)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Введите точный никнейм. Поиск по части имени в API пока '
                'не подтверждён.',
                textAlign: TextAlign.center,
                style: TextStyle(color: muted, height: 1.5),
              ),
            ),
        ],
      ),
    );
  }
}
