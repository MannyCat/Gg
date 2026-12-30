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

  /// Общий выключатель уведомлений о новых сообщениях (и в приложении,
  /// и системных push-уведомлений в фоне).
  static final notificationsEnabled = ValueNotifier<bool>(true);

  /// Беседы с отключёнными уведомлениями (id бесед).
  static final mutedChats = ValueNotifier<Set<String>>(<String>{});

  static Future<void> load() async {
    final raw = await LocalStore.read(_key);
    if (raw is Map) {
      amoled.value = raw['amoled'] == true;
      final size = raw['chatFontSize'];
      if (size is num) {
        chatFontSize.value = size.toDouble().clamp(12, 22).toDouble();
      }
      profilePostsGrid.value = raw['profilePostsGrid'] == true;
      notificationsEnabled.value = raw['notificationsEnabled'] != false;
      final muted = raw['mutedChats'];
      mutedChats.value = muted is List
          ? muted
              .map((e) => '$e')
              .where((e) => e.isNotEmpty && e != '0')
              .toSet()
          : <String>{};
    }
    applyNeoTheme(amoled: amoled.value);
  }

  static bool isChatMuted(String chatId) =>
      chatId.isNotEmpty && mutedChats.value.contains(chatId);

  static Future<void> setNotificationsEnabled(bool value) async {
    notificationsEnabled.value = value;
    await _save();
  }

  static Future<void> setChatMuted(String chatId, bool muted) async {
    if (chatId.isEmpty || chatId == '0') return;
    final next = Set<String>.from(mutedChats.value);
    if (muted) {
      next.add(chatId);
    } else {
      next.remove(chatId);
    }
    mutedChats.value = next;
    await _save();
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
      'notificationsEnabled': notificationsEnabled.value,
      'mutedChats': mutedChats.value.toList(),
    });
  }
}
