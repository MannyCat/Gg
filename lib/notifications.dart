import 'package:flutter/services.dart';

/// Мост к нативным системным уведомлениям Android (канал `neo/notify`).
///
/// В фоне опросом новых сообщений занимается служба `NeoNotifyService`:
/// Dart передаёт ей токен, данные пользователя, общий выключатель и список
/// бесед с отключёнными уведомлениями. В тестах и там, где канал не
/// зарегистрирован, методы тихо ничего не делают.
class NeoNotify {
  NeoNotify._();

  static const MethodChannel _channel = MethodChannel('neo/notify');

  static Future<T?> _invoke<T>(String method, [dynamic arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } catch (_) {
      return null;
    }
  }

  /// Запрашивает разрешение на уведомления (Android 13+). Возвращает true,
  /// если уведомления разрешены.
  static Future<bool> requestPermission() async =>
      (await _invoke<bool>('requestPermission')) ?? false;

  /// Открывает системные настройки уведомлений приложения.
  static Future<void> openSettings() async {
    await _invoke<bool>('openNotificationSettings');
  }

  /// Короткий звук нового сообщения, когда приложение открыто (верхнее
  /// всплывающее уведомление само по себе звука не издаёт).
  static Future<void> playSound() async {
    await _invoke<bool>('playSound');
  }

  /// Передаёт фону данные для опроса: токен, пользователя, ник, общий
  /// выключатель и беседы с отключёнными уведомлениями.
  static Future<void> configure({
    required String token,
    required String userId,
    required String nickname,
    required bool enabled,
    required Set<String> muted,
  }) async {
    await _invoke<bool>('configure', {
      'token': token,
      'userId': userId,
      'nickname': nickname,
      'enabled': enabled,
      'muted': muted.toList(),
    });
  }

  /// Сообщает фоновой службе, какие сообщения уже увидены в приложении,
  /// чтобы она не показывала о них системные уведомления повторно.
  static Future<void> setSeen(Map<String, String> seen) async {
    if (seen.isEmpty) return;
    await _invoke<bool>('setSeen', {'seen': seen});
  }

  /// Забирает у фоновой службы id последних увиденных сообщений (после
  /// возврата приложения из фона), чтобы не показывать уведомления снова.
  static Future<Map<String, String>> getSeen() async {
    final raw = await _invoke<Map>('getSeen');
    if (raw == null) return const {};
    final out = <String, String>{};
    raw.forEach((key, value) {
      if (key != null && value != null) out['$key'] = '$value';
    });
    return out;
  }

  /// Забирает данные чата, открытого по нажатию на системное уведомление.
  static Future<Map<String, dynamic>?> consumePendingTap() async {
    final raw = await _invoke<Map>('consumePendingTap');
    if (raw == null) return null;
    return raw.map((key, value) => MapEntry('$key', value));
  }

  /// Убирает системное уведомление беседы (например, когда чат открыли).
  static Future<void> cancelChat(String chatId) async {
    if (chatId.isEmpty || chatId == '0') return;
    await _invoke<bool>('cancelNotification', {'chatId': chatId});
  }

  /// Полностью отключает фон и стирает сохранённые данные (выход).
  static Future<void> clear() async {
    await _invoke<bool>('clear');
  }
}
