import 'package:flutter/material.dart';

import '../util.dart';
import '../vk_stickers.dart';

/// Нижняя панель выбора стикера VK.
///
/// Возвращает ID выбранного стикера через Navigator.pop; отправку
/// выполняет чат, потому что ей нужен доступ к API и текущему диалогу.
class VkStickerSheet extends StatefulWidget {
  const VkStickerSheet({super.key});

  @override
  State<VkStickerSheet> createState() => _VkStickerSheetState();
}

class _VkStickerSheetState extends State<VkStickerSheet> {
  int _pack = 0;

  @override
  Widget build(BuildContext context) {
    final pack = vkStickerPacks[_pack];
    final ids = pack.ids.toList();
    final height = (MediaQuery.of(context).size.height * 0.42)
        .clamp(210.0, 340.0)
        .toDouble();
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Стикеры VK',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                  ),
                ),
                TextButton.icon(
                  onPressed: _openById,
                  icon: const Icon(Icons.tag_rounded, size: 18),
                  label: const Text('По ID'),
                ),
              ],
            ),
            const SizedBox(height: 4),
            SizedBox(
              height: 40,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: vkStickerPacks.length,
                separatorBuilder: (_, __) => const SizedBox(width: 6),
                itemBuilder: (_, index) {
                  final selected = index == _pack;
                  final item = vkStickerPacks[index];
                  return ChoiceChip(
                    label: Text(item.title),
                    selected: selected,
                    showCheckmark: false,
                    backgroundColor: soft,
                    selectedColor: Colors.white,
                    side: BorderSide.none,
                    labelStyle: TextStyle(
                      color: selected ? Colors.black : Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                    onSelected: (_) => setState(() => _pack = index),
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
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
            ),
            const SizedBox(height: 8),
            const Text(
              'Стикер отправится как изображение. Анимация VK не поддерживается.',
              style: TextStyle(color: muted, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }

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
