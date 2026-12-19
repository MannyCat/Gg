import 'package:flutter/material.dart';

import '../api.dart';
import '../util.dart';
import 'profile_screen.dart';

/// Поиск людей: GET /users?q=... (частичное совпадение), а если сервер
/// ничего не нашёл — запасной точный запрос GET /users/{nickname}.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final controller = TextEditingController();
  List<Map<String, dynamic>> results = [];
  bool busy = false;
  bool searched = false;
  String? error;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = controller.text.trim().replaceFirst(RegExp(r'^@'), '');
    if (q.isEmpty || busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      error = null;
      searched = false;
      results = [];
    });
    var list = <Map<String, dynamic>>[];
    String? err;
    try {
      final raw = await Api.searchUsers(q);
      list = raw.whereType<Map>().map(asMap).toList();
    } catch (e) {
      err = cleanError(e);
    }
    if (list.isEmpty && mounted) {
      try {
        final u = await Api.user(q);
        if (u.isNotEmpty) list = [u];
      } catch (_) {
        // Если и точный поиск не сработал, покажем исходную ошибку поиска.
      }
    }
    if (!mounted) return;
    setState(() {
      results = list;
      error = list.isEmpty ? err : null;
      searched = true;
      busy = false;
    });
  }

  @override
  Widget build(BuildContext context) {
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
                    decoration: dec('Имя или никнейм'),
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
              child: Text(
                error!,
                style: const TextStyle(color: Colors.orangeAccent),
              ),
            ),
          Expanded(
            child: !searched
                ? const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Введите часть имени или никнейма, чтобы найти людей.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: muted, height: 1.5),
                    ),
                  )
                : results.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'Никого не нашли. Проверьте написание.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: muted, height: 1.5),
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: _search,
                        child: ListView.builder(
                          physics: const AlwaysScrollableScrollPhysics(),
                          itemCount: results.length,
                          itemBuilder: (_, i) {
                            final u = results[i];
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
                                  : Text('@$nick',
                                      style: const TextStyle(color: muted)),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: nick.isEmpty
                                  ? null
                                  : () => Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) =>
                                              PublicProfile(nickname: nick),
                                        ),
                                      ),
                            );
                          },
                        ),
                      ),
          ),
        ],
      ),
    );
  }
}
