import 'package:flutter/foundation.dart';

import 'local_store.dart';
import 'util.dart';

/// Настройки Neo, сохраняемые между запусками.
class AppSettings {
  static const _key = 'settings';

  /// AMOLED-тема: чистый чёрный фон вместо тёмно-серого.
  static final amoled = ValueNotifier<bool>(false);

  /// Размер шрифта текста сообщений в чатах.
  static final chatFontSize = ValueNotifier<double>(15);

  static Future<void> load() async {
    final raw = await LocalStore.read(_key);
    if (raw is Map) {
      amoled.value = raw['amoled'] == true;
      final size = raw['chatFontSize'];
      if (size is num) chatFontSize.value = size.toDouble().clamp(12, 22);
    }
    applyNeoTheme(amoled: amoled.value);
  }

  static Future<void> setAmoled(bool value) async {
    amoled.value = value;
    applyNeoTheme(amoled: value);
    await _save();
  }

  static Future<void> setChatFontSize(double value) async {
    chatFontSize.value = value.clamp(12, 22);
    await _save();
  }

  static Future<void> _save() async {
    await LocalStore.write(_key, {
      'amoled': amoled.value,
      'chatFontSize': chatFontSize.value,
    });
  }
}
