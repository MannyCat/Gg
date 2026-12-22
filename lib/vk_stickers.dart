import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

/// Ключ хранения списка недавно использованных стикеров.
const _recentKey = 'vk_recent_stickers';

/// Максимальное количество недавно использованных стикеров.
const _recentMax = 20;

final _storage = FlutterSecureStorage();

/// Загружает список ID недавно использованных стикеров.
Future<List<int>> recentStickers() async {
  try {
    final raw = await _storage.read(key: _recentKey);
    if (raw == null || raw.trim().isEmpty || raw.trim().toLowerCase() == 'null') {
      return [];
    }
    return raw
        .trim()
        .split(',')
        .where((s) => s.isNotEmpty)
        .map((s) => int.tryParse(s))
        .whereType<int>()
        .toList();
  } catch (_) {
    return [];
  }
}

/// Сохраняет ID недавно использованного стикера.
Future<void> saveRecentSticker(int id) async {
  try {
    final raw = await _storage.read(key: _recentKey);
    final existing = <int>[];
    if (raw != null && raw.trim().isNotEmpty && raw.trim().toLowerCase() != 'null') {
      for (final s in raw.trim().split(',')) {
        final n = int.tryParse(s.trim());
        if (n != null) existing.add(n);
      }
    }
    existing.remove(id);
    existing.insert(0, id);
    if (existing.length > _recentMax) existing.removeRange(_recentMax, existing.length);
    await _storage.write(key: _recentKey, value: existing.join(','));
  } catch (_) {
    // Хранение недавних стикеров — удобство, не критично.
  }
}

/// Очищает список недавно использованных стикеров.
Future<void> clearRecentStickers() async {
  try {
    await _storage.delete(key: _recentKey);
  } catch (_) {}
}

/// Одна подборка стикеров VK.
///
/// VK отдаёт статичные кадры стикеров без авторизации по адресу
/// `https://vk.com/sticker/1-<id>-<size>`. Внутри подборки ID идут
/// подряд, поэтому достаточно хранить диапазон.
class VkStickerPack {
  const VkStickerPack(this.title, this.from, this.to);

  final String title;
  final int from;
  final int to;

  int get count => to - from + 1;

  Iterable<int> get ids sync* {
    for (var id = from; id <= to; id++) {
      yield id;
    }
  }
}

/// Подборки статичных стикеров VK.
///
/// ID проверены запросами к `vk.com/sticker/1-<id>-64`. Это не официальный
/// каталог VK, а удобная подборка для выбора в чате.
const vkStickerPacks = <VkStickerPack>[
  VkStickerPack('Смайлы', 97, 130),
  VkStickerPack('Кот', 49, 96),
  VkStickerPack('Пёс', 1, 48),
  VkStickerPack('Фрукты', 131, 167),
  VkStickerPack('Енот', 170, 208),
  VkStickerPack('Футбол', 209, 232),
  VkStickerPack('Лиса', 233, 264),
  VkStickerPack('Мишка', 265, 296),
  VkStickerPack('Цыплёнок', 297, 336),
  VkStickerPack('Осьминог', 346, 377),
  VkStickerPack('Поросёнок', 378, 425),
  VkStickerPack('Панда', 426, 465),
  VkStickerPack('Барашек', 466, 513),
  VkStickerPack('Хомяк', 514, 585),
  VkStickerPack('Надписи', 620, 667),
  VkStickerPack('Олень', 762, 793),
  VkStickerPack('Блондинка', 794, 825),
  VkStickerPack('Парень', 826, 857),
  VkStickerPack('Писатели', 890, 913),
  VkStickerPack('Погода', 914, 937),
  VkStickerPack('Фея', 962, 1018),
  VkStickerPack('Ёжик', 1115, 1162),
  VkStickerPack('Пингвин', 1326, 1365),
  VkStickerPack('Хаски', 1366, 1395),
  VkStickerPack('Утята', 1396, 1439),
  VkStickerPack('Чайки', 1440, 1483),
  VkStickerPack('Свинка', 1484, 1515),
  VkStickerPack('Бык', 5000, 5039),
  VkStickerPack('Жаба', 8000, 8032),
  VkStickerPack('Котик', 10000, 10030),
  VkStickerPack('Корова', 12650, 12669),
  VkStickerPack('Огонь', 15000, 15039),
  VkStickerPack('Кролик', 20000, 20014),
];

String vkStickerUrl(int id, {int size = 512}) =>
    'https://vk.com/sticker/1-$id-$size';

/// Достаёт ID из `12676`, `1-12676`, `1-12676-512b` или ссылки VK.
int? parseVkStickerId(String raw) {
  var value = raw.trim();
  if (value.isEmpty) return null;
  value = value.split('#').first.split('?').first;
  final segments = value
      .split('/')
      .where((segment) => segment.trim().isNotEmpty)
      .toList();
  if (segments.isEmpty) return null;
  final parts = segments.last.trim().split('-');
  int? id;
  if (parts.length == 1 && RegExp(r'^\d+$').hasMatch(parts[0])) {
    id = int.tryParse(parts[0]);
  } else if (parts.length >= 2 &&
      RegExp(r'^\d+$').hasMatch(parts[0]) &&
      RegExp(r'^\d+$').hasMatch(parts[1])) {
    id = int.tryParse(parts[1]);
  }
  if (id == null || id < 1 || id > 999999) return null;
  return id;
}

class VkStickerException implements Exception {
  VkStickerException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Скачивает статичный PNG стикера VK.
///
/// Проверяем сигнатуру PNG и ограничиваем размер, чтобы не отправить
/// в чат случайный HTML или слишком большой файл.
class VkStickers {
  static const _agent = 'GrustnogramNeo/0.7';
  static const _timeout = Duration(seconds: 30);
  static const _maxBytes = 5 * 1024 * 1024;

  static Future<Uint8List> fetchPng(int id, {http.Client? client}) async {
    final own = client == null;
    final httpClient = client ?? http.Client();
    try {
      final response = await httpClient
          .get(
            Uri.parse(vkStickerUrl(id)),
            headers: const {
              'accept': 'image/png,image/*;q=0.8,*/*;q=0.5',
              'user-agent': _agent,
              'referer': 'https://vk.com/',
            },
          )
          .timeout(_timeout);
      if (response.statusCode != 200) {
        throw VkStickerException(
          'Стикер VK недоступен (${response.statusCode}).',
        );
      }
      final bytes = response.bodyBytes;
      if (bytes.length < 8 ||
          bytes.length > _maxBytes ||
          bytes[0] != 0x89 ||
          bytes[1] != 0x50 ||
          bytes[2] != 0x4E ||
          bytes[3] != 0x47) {
        throw VkStickerException('VK вернул не PNG-стикер.');
      }
      return bytes;
    } on VkStickerException {
      rethrow;
    } catch (e) {
      throw VkStickerException('Не удалось скачать стикер VK: $e');
    } finally {
      if (own) httpClient.close();
    }
  }
}
