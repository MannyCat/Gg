import 'package:flutter/material.dart';

import '../util.dart';
import '../vk_stickers.dart';

/// Нижняя панель выбора стикера VK.
///
/// Содержит вкладку «Недавние» с недавно отправленными стикерами
/// и вкладки наборов с поиском по названию.
///
/// Возвращает ID выбранного стикера через Navigator.pop; отправку
/// выполняет чат, потому что ей нужен доступ к API и текущему диалогу.
class VkStickerSheet extends StatefulWidget {
  const VkStickerSheet({super.key});

  @override
  State<VkStickerSheet> createState() => _VkStickerSheetState();
}

class _VkStickerSheetState extends State<VkStickerSheet> {
  int _tab = 0; // 0 = Recent, 1+ = packs
  List<int> _recent = [];
  bool _loadingRecent = true;
  final _search = TextEditingController();
  bool _showSearch = false;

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
    final list = await recentStickers();
    if (mounted) setState(() {
      _recent = list;
      _loadingRecent = false;
    });
  }

  int get _packIndex => _tab - 1;
  bool get _showingRecent => _tab == 0;
  VkStickerPack? get _currentPack =>
      _showingRecent ? null : vkStickerPacks[_packIndex];

  @override
  Widget build(BuildContext context) {
    final height = (MediaQuery.of(context).size.height * 0.42)
        .clamp(210.0, 340.0)
        .toDouble();
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Заголовок + поиск
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Стикеры VK',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                  ),
                ),
                if (!_showingRecent) ...[
                  IconButton(
                    onPressed: () => setState(() => _showSearch = !_showSearch),
                    icon: Icon(
                      _showSearch
                          ? Icons.close_rounded
                          : Icons.search_rounded,
                      size: 20,
                    ),
                  ),
                ],
                TextButton.icon(
                  onPressed: _openById,
                  icon: const Icon(Icons.tag_rounded, size: 18),
                  label: const Text('По ID'),
                ),
              ],
            ),
          ),
          if (_showSearch && !_showingRecent)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
              child: TextField(
                controller: _search,
                autofocus: true,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  hintText: 'Поиск по названию...',
                  hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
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
          // Табы: Недавние + наборы
          SizedBox(
            height: 40,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: vkStickerPacks.length + 1,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (_, index) {
                if (index == 0) {
                  final selected = _tab == 0;
                  return _TabChip(
                    label: 'Недавние',
                    selected: selected,
                    badge: _recent.isNotEmpty ? _recent.length : null,
                    onTap: () => setState(() => _tab = 0),
                  );
                }
                final packIndex = index - 1;
                final selected = _tab == index;
                final item = vkStickerPacks[packIndex];
                if (_showingRecent) return const SizedBox.shrink();
                if (_currentPack == null) return const SizedBox.shrink();
                final match = _search.text.trim().toLowerCase();
                if (match.isNotEmpty &&
                    !item.title.toLowerCase().contains(match)) {
                  return const SizedBox.shrink();
                }
                return _TabChip(
                  label: item.title,
                  selected: selected,
                  onTap: () => setState(() => _tab = index),
                );
              },
            ),
          ),
          const SizedBox(height: 6),
          // Контент
          if (_showingRecent) _recentGrid(height) else _packGrid(height),
          const SizedBox(height: 6),
          const Text(
            'Стикер отправится как изображение. Анимация VK не поддерживается.',
            style: TextStyle(color: muted, fontSize: 11),
          ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }

  Widget _recentGrid(double height) {
    if (_loadingRecent) {
      return SizedBox(
        height: height,
        child: const Center(child: CircularProgressIndicator()),
      );
    }
    if (_recent.isEmpty) {
      return SizedBox(
        height: height,
        child: const Center(
          child: Text(
            'Вы ещё не отправляли стикеров.',
            style: TextStyle(color: muted, fontSize: 13),
          ),
        ),
      );
    }
    return SizedBox(
      height: height,
      child: GridView.builder(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 0),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 5,
          mainAxisSpacing: 6,
          crossAxisSpacing: 6,
        ),
        itemCount: _recent.length,
        itemBuilder: (_, index) => _recentTile(_recent[index]),
      ),
    );
  }

  Widget _packGrid(double height) {
    final pack = _currentPack;
    if (pack == null) {
      return const SizedBox.shrink();
    }
    final ids = pack.ids.toList();
    return SizedBox(
      height: height,
      child: GridView.builder(
        padding: EdgeInsets.zero,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 5,
          mainAxisSpacing: 6,
          crossAxisSpacing: 6,
        ),
        itemCount: ids.length,
        itemBuilder: (_, index) => _tile(ids[index]),
      ),
    );
  }

  Widget _recentTile(int id) => InkWell(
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

  Widget _tile(int id) => InkWell(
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
    return GestureDetector(
      onTap: onTap,
      child: Chip(
        label: Row(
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
                padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 0),
                decoration: BoxDecoration(
                  color: selected ? Colors.white30 : const Color(0xFF0077FF),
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
        visualDensity: VisualDensity.compact,
        backgroundColor: selected ? Colors.white : soft,
        side: BorderSide.none,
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
