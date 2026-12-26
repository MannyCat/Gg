import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Простое локальное хранилище Neo: JSON-файлы в папке поддержки приложения.
///
/// Используется для черновиков, кэша переписки, очереди отправки и настроек.
/// Никаких новых зависимостей: только `path_provider` и `dart:io`.
class LocalStore {
  static final Map<String, dynamic> _mem = {};
  static Directory? _dir;

  static Future<Directory> _base() async {
    final cached = _dir;
    if (cached != null) return cached;
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}${Platform.pathSeparator}neo_store');
    if (!await dir.exists()) await dir.create(recursive: true);
    _dir = dir;
    return dir;
  }

  static String _safe(String key) =>
      key.replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '_');

  static Future<File> _file(String key) async {
    final dir = await _base();
    return File('${dir.path}${Platform.pathSeparator}${_safe(key)}.json');
  }

  static Future<dynamic> read(String key) async {
    if (_mem.containsKey(key)) return _mem[key];
    try {
      final file = await _file(key);
      if (!await file.exists()) return null;
      final data = jsonDecode(await file.readAsString());
      _mem[key] = data;
      return data;
    } catch (_) {
      return null;
    }
  }

  static Future<void> write(String key, Object? value) async {
    _mem[key] = value;
    try {
      final file = await _file(key);
      await file.writeAsString(jsonEncode(value));
    } catch (_) {
      // Кэш не критичен для работы: при ошибке остаётся только в памяти.
    }
  }

  static Future<void> remove(String key) async {
    _mem.remove(key);
    try {
      final file = await _file(key);
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  /// Удаляет все сохранённые данные Neo (кэш, черновики, настройки, очередь).
  static Future<void> clearAll() async {
    _mem.clear();
    try {
      final dir = await _base();
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
    _dir = null;
  }

  /// Сохраняет последние сообщения беседы для офлайн-просмотра.
  static Future<void> saveChat(
    Object chatId,
    List<Map<String, dynamic>> messages,
  ) async {
    final id = chatId.toString();
    if (id.isEmpty || id == '0') return;
    final tail = messages.length > 80
        ? messages.sublist(messages.length - 80)
        : messages;
    await write('chat_$id', tail);
  }

  /// Читает сохранённые сообщения беседы (или пустой список).
  static Future<List<Map<String, dynamic>>> readChat(Object chatId) async {
    final raw = await read('chat_${chatId.toString()}');
    if (raw is! List) return [];
    return raw
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
  }

  /// Размер сохранённых данных в байтах (для экрана настроек).
  static Future<int> sizeBytes() async {
    try {
      final dir = await _base();
      if (!await dir.exists()) return 0;
      var total = 0;
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is File) {
          try {
            total += await entity.length();
          } catch (_) {}
        }
      }
      return total;
    } catch (_) {
      return 0;
    }
  }
}
