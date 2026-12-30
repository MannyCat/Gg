import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Ошибка защищённого хранилища, которую можно показать пользователю.
class SecureStoreException implements Exception {
  SecureStoreException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Обёртка над `flutter_secure_storage`, устойчивая к повреждённым данным.
///
/// На Android зашифрованные значения привязаны к ключу в Android Keystore.
/// Если данные приложения восстановлены из резервной копии (или перенесены
/// на другое устройство) без этого ключа, чтение падает с
/// `PlatformException` (`javax.crypto.BadPaddingException: BAD_DECRYPT`).
/// Обёртка перехватывает такую ошибку, один раз очищает хранилище и
/// возвращает `null`: приложение не падает и не показывает сырое исключение,
/// а просто просит войти заново.
class SecureStore {
  SecureStore._();

  static const FlutterSecureStorage _storage = FlutterSecureStorage();
  static Future<void>? _resetFuture;

  static Future<String?> read(String key) async {
    try {
      return await _storage.read(key: key);
    } catch (e) {
      debugPrint('[secure] не удалось прочитать $key: $e');
      await reset();
      return null;
    }
  }

  static Future<void> write(String key, String value) async {
    try {
      await _storage.write(key: key, value: value);
    } catch (e) {
      debugPrint('[secure] не удалось записать $key: $e');
      await reset();
      try {
        await _storage.write(key: key, value: value);
      } catch (e2) {
        debugPrint('[secure] повторная запись $key не удалась: $e2');
        throw SecureStoreException(
          'Не удалось сохранить данные на устройстве. Попробуйте ещё раз.',
        );
      }
    }
  }

  static Future<void> delete(String key) async {
    try {
      await _storage.delete(key: key);
    } catch (e) {
      debugPrint('[secure] не удалось удалить $key: $e');
      await reset();
    }
  }

  /// Очищает хранилище от нечитаемых значений. Одновременные вызовы
  /// объединяются, чтобы не запускать очистку несколько раз подряд.
  static Future<void> reset() {
    final running = _resetFuture;
    if (running != null) return running;
    final future = _doReset();
    _resetFuture = future;
    return future.whenComplete(() {
      if (identical(_resetFuture, future)) _resetFuture = null;
    });
  }

  static Future<void> _doReset() async {
    try {
      await _storage.deleteAll();
      debugPrint('[secure] повреждённое хранилище очищено');
    } catch (e) {
      debugPrint('[secure] не удалось очистить хранилище: $e');
    }
  }
}
