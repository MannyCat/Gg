import 'package:flutter/material.dart';

import '../stickers.dart';
import '../util.dart';
import '../vk_stickers.dart';
import 'reaction_image.dart';

/// Нижняя панель выбора стикера.
///
/// Содержит вкладку «Недавние» с недавно отправленными стикерами VK и сайта,
/// вкладку стикеров сайта и вкладки наборов VK с поиском по названию.
///
/// Выбранный стикер VK возвращается через `Navigator.pop` как `int`; отправку
/// выполняет чат, потому что ей нужен доступ к API и текущему диалогу.
/// Стикер сайта передаётся в [onSitePick] (панель закрывается сама).
class VkStickerSheet extends StatefulWidget {
  const VkStickerSheet({
    super.key,
    this.siteStickers = const [],
    this.onSitePick,
  });

  /// Список стикеров-реакций сайта (`GET /reactions`).
  final List<Map<String, dynamic>> siteStickers;

  /// Вызывается после выбора стикера сайта (ID реакции).
  final ValueChanged<int>? onSitePick;

  @override
  State<VkStickerSheet> createState() => _VkStickerSheetState();
}

class _VkStickerSheetState extends State<VkStickerSheet> {
  // 0 — недавние, 1 — стикеры сайта, 2.. — индекс набора VK + 2.
  static const _tabRecent = 0;
  static const _tabSite = 1;
  static const _tabPackBase = 2;

  int _tab = _tabRecent;
  List<StickerRef> _recent = const [];
  bool _loadingRecent = true;
  final _search = TextEditingController();
  bool _showSearch = false;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _loadRecent();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadRecent() async {
    final refs = await recentStickers();
    if (!mounted) return;
    setState(() {
      _recent = refs;
      _loadingRecent = false;
      // Если недавних ещё нет, сразу открываем первый набор VK,
      // чтобы панель не выглядела пустой. Все вкладки при этом видны.
      if (refs.isEmpty && _tab == _tabRecent) _tab = _tabPackBase;
    });
  }

  List<int> _matchingPacks(String raw) {
    final query = raw.trim();
    final out = <int>[];
    for (var i = 0; i < vkStickerPacks.length; i++) {
      if (vkPackMatchesQuery(vkStickerPacks[i].title, query)) out.add(i);
    }
    return out;
  }

  void _onSearchChanged(String value) {
    final matches = _matchingPacks(value);
    setState(() {
      _query = value;
      if (value.trim().isEmpty) return;
      if (_tab >= _tabPackBase) {
        final currentPack = _tab - _tabPackBase;
        if (matches.isNotEmpty && !matches.contains(currentPack)) {
          _tab = matches.first + _tabPackBase;
        }
      }
    });
  }

  bool get _showSiteTab =>
      widget.siteStickers.isNotEmpty ||
      widget.onSitePick != null ||
      _recent.any((item) => item.kind == StickerKind.site);

  @override
  Widget build(BuildContext context) {
    final height = (MediaQuery.of(context).size.height * 0.42)
        .clamp(210.0, 340.0)
        .toDouble();
    final matches = _matchingPacks(_query);
    final queryActive = _query.trim().isNotEmpty;
    final packIndex = _tab - _tabPackBase;
    final validPack = packIndex >= 0 && packIndex < vkStickerPacks.length;

    Widget content;
    if (_tab == _tabRecent) {
      content = _recentGrid(height);
    } else if (_tab == _tabSite) {
      content = _siteGrid(height);
    } else if (queryActive && matches.isEmpty) {
      content = SizedBox(
        height: height,
        child: const Center(
          child: Text(
            'Ничего не найдено.',
            style: TextStyle(color: muted, fontSize: 13),
          ),
        ),
      );
    } else if (validPack) {
      content = _packGrid(vkStickerPacks[packIndex], height);
    } else {
      content = SizedBox(height: height);
    }

    final chips = <Widget>[
      _TabChip(
        label: 'Недавние',
        selected: _tab == _tabRecent,
        badge: _recent.isNotEmpty ? _recent.length : null,
        onTap: () => setState(() => _tab = _tabRecent),
      ),
      if (_showSiteTab)
        _TabChip(
          label: 'Сайт',
          selected: _tab == _tabSite,
          onTap: () => setState(() => _tab = _tabSite),
        ),
      for (final index in matches)
        _TabChip(
          label: vkStickerPacks[index].title,
          selected: _tab == index + _tabPackBase,
          onTap: () => setState(() => _tab = index + _tabPackBase),
        ),
    ];

    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 0),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Стикеры',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                  ),
                ),
                IconButton(
                  tooltip: _showSearch ? 'Закрыть поиск' : 'Поиск по наборам',
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    setState(() {
                      _showSearch = !_showSearch;
                      if (!_showSearch) {
                        _search.clear();
                        _query = '';
                      }
                    });
                  },
                  icon: Icon(
                    _showSearch ? Icons.close_rounded : Icons.search_rounded,
                    size: 20,
                  ),
                ),
                TextButton.icon(
                  onPressed: _openById,
                  icon: const Icon(Icons.tag_rounded, size: 18),
                  label: const Text('По ID'),
                ),
              ],
            ),
          ),
          if (_showSearch)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
              child: TextField(
                controller: _search,
                autofocus: true,
                style: const TextStyle(color: Colors.white),
                textInputAction: TextInputAction.search,
                onChanged: _onSearchChanged,
                decoration: InputDecoration(
                  hintText: 'Поиск по названию набора…',
                  hintStyle:
                      const TextStyle(color: Colors.white38, fontSize: 13),
                  filled: true,
                  fillColor: soft,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                ),
              ),
            ),
          const SizedBox(height: 6),
          SizedBox(
            height: 40,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: chips.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (_, index) => chips[index],
            ),
          ),
          const SizedBox(height: 6),
          content,
          const Padding(
            padding: EdgeInsets.fromLTRB(14, 6, 14, 4),
            child: Text(
              'Стикер отправится в чат и в этом приложении показывается как '
              'стикер без пузыря. Анимация VK не поддерживается.',
              style: TextStyle(color: muted, fontSize: 11),
            ),
          ),
        ],
      ),
    );
  }

  Widget _recentGrid(double height) {
    if (_loadingRecent) {
      return SizedBox(
        height: height,
        child: const Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    if (_recent.isEmpty) {
      return SizedBox(
        height: height,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Вы ещё не отправляли стикеров.',
                style: TextStyle(color: muted, fontSize: 13),
              ),
              const SizedBox(height: 4),
              TextButton(
                onPressed: () => setState(() => _tab = _tabPackBase),
                child: const Text('Выбрать из наборов'),
              ),
            ],
          ),
        ),
      );
    }
    return SizedBox(
      height: height,
      child: GridView.builder(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 5,
          mainAxisSpacing: 6,
          crossAxisSpacing: 6,
        ),
        itemCount: _recent.length,
        itemBuilder: (_, index) {
          final item = _recent[index];
          if (item.kind == StickerKind.site) return _siteTile(item.id);
          return _vkTile(item.id);
        },
      ),
    );
  }

  Widget _siteGrid(double height) {
    final ids = <int>[];
    for (final raw in widget.siteStickers) {
      final id = int.tryParse(text(raw, ['id', 'reaction_id']));
      if (id != null && id > 0 && !ids.contains(id)) ids.add(id);
    }
    if (ids.isEmpty) {
      return SizedBox(
        height: height,
        child: const Center(
          child: Text(
            'Стикеры сайта сейчас недоступны.',
            style: TextStyle(color: muted, fontSize: 13),
          ),
        ),
      );
    }
    return SizedBox(
      height: height,
      child: GridView.builder(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 5,
          mainAxisSpacing: 6,
          crossAxisSpacing: 6,
        ),
        itemCount: ids.length,
        itemBuilder: (_, index) => _siteTile(ids[index]),
      ),
    );
  }

  Widget _packGrid(VkStickerPack pack, double height) {
    final ids = pack.ids.toList();
    return SizedBox(
      height: height,
      child: GridView.builder(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 5,
          mainAxisSpacing: 6,
          crossAxisSpacing: 6,
        ),
        itemCount: ids.length,
        itemBuilder: (_, index) => _vkTile(ids[index]),
      ),
    );
  }

  Widget _vkTile(int id) => InkWell(
        onTap: () => Navigator.pop(context, id),
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            color: soft,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Image.network(
            vkStickerUrl(id, size: 128),
            fit: BoxFit.contain,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, __, ___) =>
                const Icon(Icons.broken_image_outlined, color: muted, size: 20),
          ),
        ),
      );

  String _siteUrl(int id) {
    final key = '$id';
    for (final item in widget.siteStickers) {
      if (text(item, ['id', 'reaction_id']) == key) {
        final url = text(item, ['url']);
        if (url.isNotEmpty) return url;
      }
    }
    return 'https://msg.grustnogram.ru/reactions/$id.svg';
  }

  Widget _siteTile(int id) {
    final onTap = widget.onSitePick == null ? null : () => _pickSite(id);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: soft,
          borderRadius: BorderRadius.circular(12),
        ),
        child: ReactionImage(
          _siteUrl(id),
          fallback: const Icon(
            Icons.emoji_emotions_outlined,
            color: muted,
            size: 20,
          ),
        ),
      ),
    );
  }

  void _pickSite(int id) {
    final callback = widget.onSitePick;
    if (callback == null) return;
    Navigator.of(context).pop();
    callback(id);
  }

  Future<void> _openById() async {
    final id = await showDialog<int>(
      context: context,
      builder: (_) => const _VkStickerIdDialog(),
    );
    if (!mounted || id == null) return;
    Navigator.pop(context, id);
  }
}

class _TabChip extends StatelessWidget {
  const _TabChip({
    required this.label,
    required this.selected,
    this.onTap,
    this.badge,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final int? badge;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? Colors.white : soft,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                color: selected ? Colors.black : Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (badge != null) ...[
              const SizedBox(width: 4),
              Container(
                constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                padding: const EdgeInsets.symmetric(horizontal: 3),
                decoration: BoxDecoration(
                  color: selected ? Colors.black26 : const Color(0xFF0077FF),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '$badge',
                  style: TextStyle(
                    color: selected ? Colors.black87 : Colors.white,
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _VkStickerIdDialog extends StatefulWidget {
  const _VkStickerIdDialog();

  @override
  State<_VkStickerIdDialog> createState() => _VkStickerIdDialogState();
}

class _VkStickerIdDialogState extends State<_VkStickerIdDialog> {
  final controller = TextEditingController();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void _submit() {
    final id = parseVkStickerId(controller.text);
    if (id == null) {
      snack(context, 'Не удалось распознать ID стикера.');
      return;
    }
    Navigator.pop(context, id);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: panel,
      title: const Text('Стикер VK по ID'),
      content: TextField(
        controller: controller,
        autofocus: true,
        keyboardType: TextInputType.text,
        textInputAction: TextInputAction.done,
        decoration: dec('Например, 12676 или ссылка VK'),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Отмена'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Отправить')),
      ],
    );
  }
}
