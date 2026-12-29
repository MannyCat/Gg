import 'package:flutter/material.dart';

import '../api.dart';
import '../util.dart';
import '../widgets/app_spinner.dart';
import '../widgets/app_text_scale.dart';
import '../widgets/post_card.dart';

/// Универсальный список публикаций (профиль, закладки, кружок).
class PostsListScreen extends StatefulWidget {
  const PostsListScreen({
    super.key,
    required this.title,
    required this.loader,
    this.myId,
  });

  final String title;
  final Future<List<dynamic>> Function(int offset) loader;
  final String? myId;

  @override
  State<PostsListScreen> createState() => _PostsListScreenState();
}

class _PostsListScreenState extends State<PostsListScreen> {
  static const pageSize = 20;
  final List<Map<String, dynamic>> posts = [];
  String? myId;
  bool loading = true;
  bool loadingMore = false;
  bool hasMore = false;
  String? error;

  @override
  void initState() {
    super.initState();
    myId = widget.myId;
    _load(reset: true);
  }

  Future<void> _load({bool reset = false}) async {
    if (reset) {
      if (mounted) {
        setState(() {
          loading = true;
          error = null;
        });
      }
    } else {
      if (loadingMore || !hasMore) return;
      setState(() => loadingMore = true);
    }
    if (myId == null) {
      try {
        final me = await Api.me();
        myId = pick(me, ['id', 'user_id'])?.toString();
      } catch (_) {
        // canDelete в ответе поможет определить свои публикации.
      }
    }
    try {
      final raw = await widget.loader(reset ? 0 : posts.length);
      final list = raw.whereType<Map>().map(asMap).toList();
      if (!mounted) return;
      setState(() {
        if (reset) posts.clear();
        final known = posts.map(postRecordKey).toSet();
        final fresh =
            list.where((p) => !known.contains(postRecordKey(p))).toList();
        posts.addAll(fresh);
        hasMore = list.length >= pageSize && fresh.isNotEmpty;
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

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (loading && posts.isEmpty) {
      body = const AppSpinner();
    } else if (error != null && posts.isEmpty) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(error!, textAlign: TextAlign.center,
                  style: const TextStyle(color: muted)),
              const SizedBox(height: 10),
              OutlinedButton(
                onPressed: () => _load(reset: true),
                child: const Text('Повторить'),
              ),
            ],
          ),
        ),
      );
    } else if (posts.isEmpty) {
      body = const Center(
        child: Text('Публикаций пока нет.', style: TextStyle(color: muted)),
      );
    } else {
      body = RefreshIndicator(
        onRefresh: () => _load(reset: true),
        child: ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
          itemCount: posts.length + 1,
          itemBuilder: (_, index) {
            if (index == posts.length) {
              if (!hasMore) return const SizedBox(height: 10);
              return Center(
                child: TextButton(
                  onPressed: loadingMore ? null : () => _load(),
                  child: Text(loadingMore ? 'Загружаем…' : 'Показать ещё'),
                ),
              );
            }
            final p = posts[index];
            final recordKey = postRecordKey(p);
            return PostCard(
              key: ValueKey('posts-list-$recordKey'),
              post: p,
              myId: myId,
              onReposted: () => _load(reset: true),
              onDeleted: () {
                if (mounted) {
                  setState(() => posts
                      .removeWhere((x) => postRecordKey(x) == recordKey));
                }
              },
            );
          },
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: NeoAppBarTitle(widget.title),
        actions: [
          IconButton(
            onPressed: loading ? null : () => _load(reset: true),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: body,
    );
  }
}
