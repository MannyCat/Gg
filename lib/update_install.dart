import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'app_info.dart';
import 'updates.dart';

/// Чем закончился запуск системного установщика Android.
enum UpdateInstallResult {
  /// Установщик открыт, пользователь подтверждает установку сам.
  started,

  /// Открыты настройки разрешения «Установка неизвестных приложений».
  permissionRequired,
}

class _DownloadCancelled implements Exception {
  const _DownloadCancelled();
}

/// Загрузка APK обновления внутрь приложения и запуск установщика Android.
///
/// Файл сохраняется в `cache/updates` приложения (эту папку нативный
/// FileProvider отдаёт системному установщику), поэтому браузер и
/// хранилище общего доступа не нужны.
class UpdateInstaller {
  UpdateInstaller._();

  static const MethodChannel _channel = MethodChannel('neo/updates');
  static const Duration _connectTimeout = Duration(seconds: 30);
  static const Duration _idleTimeout = Duration(seconds: 30);

  /// Имя файла обновления в кэше приложения.
  static String fileName(NeoRelease release) {
    final safe = release.version.replaceAll(RegExp(r'[^0-9A-Za-z._-]'), '_');
    return 'grustnogram-neo-$safe.apk';
  }

  /// Папка `cache/updates`, которую нативный FileProvider отдаёт установщику.
  static Future<Directory> _updateDirectory({
    Directory? directoryOverride,
  }) async {
    if (directoryOverride != null) {
      await directoryOverride.create(recursive: true);
      return directoryOverride;
    }
    try {
      final path = await _channel.invokeMethod<String>('getUpdateDir');
      if (path == null || path.trim().isEmpty) {
        throw const UpdateException(
          'Не удалось подготовить папку для загрузки обновления.',
        );
      }
      final dir = Directory(path);
      await dir.create(recursive: true);
      return dir;
    } on MissingPluginException {
      throw const UpdateException(
        'Загрузка обновлений внутри приложения доступна только в Android-сборке.',
      );
    } on PlatformException catch (e) {
      throw UpdateException(
        e.message?.trim().isNotEmpty == true
            ? e.message!.trim()
            : 'Не удалось подготовить папку для загрузки обновления.',
      );
    } on FileSystemException {
      throw const UpdateException(
        'Не удалось подготовить папку для загрузки. Проверьте свободное место.',
      );
    }
  }

  /// Уже скачанный и целый APK этой версии, если он остался в кэше.
  static Future<File?> findDownloaded(
    NeoRelease release, {
    Directory? directory,
  }) async {
    try {
      final dir = await _updateDirectory(directoryOverride: directory);
      final file = File(
        '${dir.path}${Platform.pathSeparator}${fileName(release)}',
      );
      if (!await file.exists()) return null;
      final length = await file.length();
      final expected = release.apkSize;
      if (length <= 0) return null;
      if (expected != null && expected > 0 && length != expected) return null;
      if (!await _hasZipMagic(file)) return null;
      return file;
    } catch (_) {
      return null;
    }
  }

  static Future<bool> _hasZipMagic(File file) async {
    RandomAccessFile? raf;
    try {
      raf = await file.open(mode: FileMode.read);
      final magic = await raf.read(4);
      return magic.length == 4 &&
          magic[0] == 0x50 &&
          magic[1] == 0x4B &&
          magic[2] == 0x03 &&
          magic[3] == 0x04;
    } catch (_) {
      return false;
    } finally {
      try {
        await raf?.close();
      } catch (_) {}
    }
  }

  /// Убирает из кэша APK прошлых версий и недокачанные файлы.
  static Future<void> _cleanupOld(Directory dir, {required String keepName}) async {
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.path.split(Platform.pathSeparator).last;
        if (name == keepName) continue;
        if (name.startsWith('grustnogram-neo-') &&
            (name.endsWith('.apk') || name.endsWith('.part'))) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  /// Скачивает APK релиза в кэш приложения, сообщая о прогрессе.
  ///
  /// [onProgress] получает число уже полученных байт и полный размер
  /// (если он известен). [isCancelled] проверяется между порциями;
  /// при отмене недокачанный `.part` удаляется.
  static Future<File> downloadApk(
    NeoRelease release, {
    required void Function(int received, int? total) onProgress,
    required bool Function() isCancelled,
    http.Client? client,
    Directory? directory,
  }) async {
    final uri = Uri.tryParse(release.apkUrl?.trim() ?? '');
    if (uri == null ||
        !(uri.isScheme('https') || uri.isScheme('http')) ||
        uri.host.isEmpty) {
      throw const UpdateException('В релизе нет корректной ссылки на APK.');
    }
    final dir = await _updateDirectory(directoryOverride: directory);
    if (isCancelled()) throw const _DownloadCancelled();

    final name = fileName(release);
    await _cleanupOld(dir, keepName: name);
    final target = File('${dir.path}${Platform.pathSeparator}$name');
    final part = File(
      '${target.path}.${DateTime.now().microsecondsSinceEpoch}.part',
    );
    final ownClient = client == null;
    final c = client ?? http.Client();
    IOSink? sink;
    StreamSubscription<List<int>>? subscription;
    var received = 0;
    int? total =
        release.apkSize != null && release.apkSize! > 0 ? release.apkSize : null;
    var completed = false;

    try {
      final request = http.Request('GET', uri)
        ..followRedirects = true
        ..headers['User-Agent'] = 'Grustnogram-Neo/$neoVersion (Android)'
        ..headers['Accept'] = 'application/octet-stream'
        ..headers['Accept-Encoding'] = 'identity';
      final response = await c.send(request).timeout(_connectTimeout);
      if (response.statusCode != 200) {
        throw UpdateException(
          'GitHub вернул ошибку ${response.statusCode} при загрузке APK. Попробуйте позже.',
        );
      }
      final length = response.contentLength;
      if (length != null && length > 0) total = length;

      await dir.create(recursive: true);
      sink = part.openWrite();
      final done = Completer<void>();
      subscription = response.stream.timeout(_idleTimeout).listen(
        (chunk) {
          if (isCancelled()) {
            subscription?.cancel();
            if (!done.isCompleted) done.completeError(const _DownloadCancelled());
            return;
          }
          try {
            sink!.add(chunk);
          } catch (e, st) {
            subscription?.cancel();
            if (!done.isCompleted) done.completeError(e, st);
            return;
          }
          received += chunk.length;
          try {
            onProgress(received, total);
          } catch (_) {
            // Ошибка в UI-колбэке не должна ломать саму загрузку.
          }
        },
        onError: (Object error, StackTrace stack) {
          if (!done.isCompleted) done.completeError(error, stack);
        },
        onDone: () {
          if (!done.isCompleted) done.complete();
        },
        cancelOnError: true,
      );
      await done.future;
      await sink.flush();
      await sink.close();
      sink = null;
      await subscription.cancel();
      subscription = null;

      if (isCancelled()) throw const _DownloadCancelled();
      if (received <= 0) {
        throw const UpdateException('GitHub вернул пустой файл APK.');
      }
      final expected = release.apkSize != null && release.apkSize! > 0
          ? release.apkSize
          : total;
      if (expected != null && expected > 0 && received != expected) {
        throw UpdateException(
          'Загрузка прервалась: получено $received из $expected байт. Попробуйте ещё раз.',
        );
      }
      if (!await _hasZipMagic(part)) {
        throw const UpdateException('Скачанный файл повреждён или не является APK.');
      }
      if (await target.exists()) await target.delete();
      await part.rename(target.path);
      completed = true;
      return target;
    } on _DownloadCancelled {
      rethrow;
    } on UpdateException {
      rethrow;
    } on TimeoutException {
      if (isCancelled()) throw const _DownloadCancelled();
      throw const UpdateException(
        'Загрузка прервалась: GitHub не отвечает. Проверьте интернет и попробуйте ещё раз.',
      );
    } on SocketException {
      if (isCancelled()) throw const _DownloadCancelled();
      throw const UpdateException(
        'Нет связи с GitHub. Проверьте интернет и попробуйте ещё раз.',
      );
    } on HandshakeException {
      if (isCancelled()) throw const _DownloadCancelled();
      throw const UpdateException(
        'Не удалось установить защищённое соединение с GitHub. Попробуйте ещё раз.',
      );
    } on http.ClientException {
      if (isCancelled()) throw const _DownloadCancelled();
      throw const UpdateException(
        'Нет связи с GitHub. Проверьте интернет и попробуйте ещё раз.',
      );
    } on FileSystemException {
      throw const UpdateException(
        'Не удалось сохранить APK. Проверьте свободное место и попробуйте ещё раз.',
      );
    } catch (_) {
      if (isCancelled()) throw const _DownloadCancelled();
      throw const UpdateException('Не удалось скачать обновление. Попробуйте ещё раз.');
    } finally {
      try {
        await subscription?.cancel();
      } catch (_) {}
      try {
        await sink?.close();
      } catch (_) {}
      if (ownClient) c.close();
      if (!completed) {
        try {
          if (await part.exists()) await part.delete();
        } catch (_) {}
      }
    }
  }

  /// Открывает системный установщик Android для скачанного APK.
  ///
  /// Перед запуском установщика нативная часть проверяет контрольную сумму
  /// файла ([sha256] из релиза GitHub, если она известна), имя пакета и
  /// подпись APK. Повреждённый файл удаляется, чтобы его можно было
  /// скачать заново.
  static Future<UpdateInstallResult> installApk(
    File file, {
    String? sha256,
  }) async {
    try {
      final status = await _channel.invokeMethod<String>(
        'installApk',
        {'path': file.path, 'sha256': sha256 ?? ''},
      );
      switch (status) {
        case 'started':
          return UpdateInstallResult.started;
        case 'permission_required':
          return UpdateInstallResult.permissionRequired;
        default:
          throw const UpdateException('Установщик не смог открыть APK.');
      }
    } on MissingPluginException {
      throw const UpdateException(
        'Установка APK внутри приложения доступна только в Android-сборке.',
      );
    } on PlatformException catch (e) {
      if (e.code == 'BAD_HASH' || e.code == 'BAD_APK') {
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
      throw UpdateException(
        e.message?.trim().isNotEmpty == true
            ? e.message!.trim()
            : 'Не удалось запустить системный установщик.',
      );
    }
  }
}
