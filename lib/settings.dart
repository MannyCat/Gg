import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'local_store.dart';
import 'util.dart';

/// Настройки Neo, сохраняемые между запусками.
class AppSettings {
  static const _key = 'settings';

  /// AMOLED-тема: чистый чёрный фон вместо тёмно-серого.
  static final amoled = ValueNotifier<bool>(false);

  /// Базовый размер шрифта (в logical px при системном масштабе 1.0).
  /// Применяется ко всему интерфейсу через MediaQuery.textScaler.
  static const baseFontSize = 15.0;

  /// Размер шрифта интерфейса и текста сообщений в чатах.
  static final chatFontSize = ValueNotifier<double>(baseFontSize);

  /// Вид записей в профиле: false — лентой, true — плитками.
  static final profilePostsGrid = ValueNotifier<bool>(false);

  static Future<void> load() async {
    final raw = await LocalStore.read(_key);
    if (raw is Map) {
      amoled.value = raw['amoled'] == true;
      final size = raw['chatFontSize'];
      if (size is num) {
        chatFontSize.value = size.toDouble().clamp(12, 22).toDouble();
      }
      profilePostsGrid.value = raw['profilePostsGrid'] == true;
    }
    applyNeoTheme(amoled: amoled.value);
  }

  static Future<void> setAmoled(bool value) async {
    amoled.value = value;
    applyNeoTheme(amoled: value);
    await _save();
  }

  /// Итоговый масштаб шрифта: выбранный размер поверх системного масштаба.
  static double scaleFactor(TextScaler system) {
    final systemScale = system.scale(14) / 14;
    return (systemScale * chatFontSize.value / baseFontSize).clamp(0.5, 3.0);
  }

  /// TextScaler для всего приложения (подставляется в MaterialApp.builder).
  static TextScaler textScalerFor(TextScaler system) =>
      TextScaler.linear(scaleFactor(system));

  static Future<void> setChatFontSize(double value) async {
    chatFontSize.value = value.clamp(12, 22).toDouble();
    await _save();
  }

  static Future<void> setProfilePostsGrid(bool value) async {
    profilePostsGrid.value = value;
    await _save();
  }

  static Future<void> _save() async {
    await LocalStore.write(_key, {
      'amoled': amoled.value,
      'chatFontSize': chatFontSize.value,
      'profilePostsGrid': profilePostsGrid.value,
    });
  }
}
