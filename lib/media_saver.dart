import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'util.dart';

/// Сохранение фото и видео из чата/ленты в галерею телефона.
///
/// Скачивает файл во временную папку и передаёт его нативному коду
/// (MethodChannel `neo/save`), который кладёт файл в MediaStore.
class MediaSaver {
  static const _channel = MethodChannel('neo/save');

  static bool _busy = false;

  /// Скачивает [url] и сохраняет в галерею. Возвращает `true` при успехе.
  static Future<bool> saveUrl(
    BuildContext context,
    String url, {
    bool video = false,
    String? name,
  }) async {
    if (_busy) return false;
    final cleanUrl = url.split('#').first;
    if (cleanUrl.isEmpty) return false;
    _busy = true;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(
      SnackBar(
        content: Text(video ? 'Скачиваем видео…' : 'Скачиваем фото…'),
        duration: const Duration(seconds: 1),
      ),
    );
    File? temp;
    try {
      final client = http.Client();
      Object? lastError;
      http.Response? response;
      // Для VK-видео и других сайтов иногда нужен Referer/User-Agent.
      for (final headers in const <Map<String, String>>[
        {},
        {'User-Agent': 'Mozilla/5.0', 'Referer': 'https://vk.com/'},
      ]) {
        try {
          final req = http.Request('GET', Uri.parse(cleanUrl));
          req.headers.addAll(headers);
          final streamed = await client
              .send(req)
              .timeout(const Duration(seconds: 40));
          final res = await http.Response.fromStream(streamed);
          if (res.statusCode >= 200 && res.statusCode < 300 &&
              res.bodyBytes.isNotEmpty) {
            response = res;
            break;
          }
          lastError = 'HTTP ${res.statusCode}';
        } catch (e) {
          lastError = e;
        }
      }
      client.close();
      if (response == null) {
        throw Exception(lastError ?? 'не удалось скачать файл');
      }
      final contentType = (response.headers['content-type'] ?? '').toLowerCase();
      final cleanPath = cleanUrl.split('?').first.toLowerCase();
      final isVideo = video ||
          contentType.startsWith('video/') ||
          cleanPath.endsWith('.mp4') ||
          cleanPath.endsWith('.webm') ||
          cleanPath.endsWith('.mov') ||
          cleanPath.endsWith('.3gp') ||
          cleanPath.endsWith('.m4v');
      var ext = _extFrom(cleanPath, contentType, isVideo);
      var mime = contentType.contains('/')
          ? contentType.split(';').first.trim()
          : (isVideo ? 'video/mp4' : 'image/jpeg');
      // Видео из чата хранится на CDN как `.m4a` (audio/mp4), хотя внутри
      // обычный mp4: в галерею его нужно класть с видеотипом.
      if (isVideo && !mime.startsWith('video/')) mime = 'video/mp4';
      final baseName = name == null || name.trim().isEmpty
          ? 'neo_${DateTime.now().millisecondsSinceEpoch}'
          : name.trim().replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final finalName = baseName.contains('.') ? baseName : '$baseName.$ext';
      final dir = await getTemporaryDirectory();
      temp = File(
        '${dir.path}${Platform.pathSeparator}'
        'save_${DateTime.now().millisecondsSinceEpoch}.$ext',
      );
      await temp.writeAsBytes(response.bodyBytes, flush: true);
      await _channel.invokeMethod('saveMedia', {
        'path': temp.path,
        'name': finalName,
        'mime': mime,
        'kind': isVideo ? 'video' : 'image',
      });
      messenger?.showSnackBar(
        SnackBar(
          content: Text(isVideo
              ? 'Видео сохранено в галерею.'
              : 'Фото сохранено в галерею.'),
        ),
      );
      return true;
    } catch (e) {
      debugPrint('[save] failed: $e');
      messenger?.showSnackBar(
        SnackBar(
          content: Text('Не удалось сохранить: ${cleanError(e)}'),
        ),
      );
      return false;
    } finally {
      _busy = false;
      if (temp != null) {
        try {
          if (await temp.exists()) await temp.delete();
        } catch (_) {}
      }
    }
  }

  static String _extFrom(String path, String contentType, bool video) {
    for (final ext in const [
      'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'heic',
      'mp4', 'webm', 'mov', 'm4v', '3gp', 'mkv',
    ]) {
      if (path.endsWith('.$ext')) return ext == 'jpeg' ? 'jpg' : ext;
    }
    if (contentType.contains('png')) return 'png';
    if (contentType.contains('webp')) return 'webp';
    if (contentType.contains('gif')) return 'gif';
    if (contentType.contains('webm')) return 'webm';
    if (contentType.contains('quicktime')) return 'mov';
    if (video) return 'mp4';
    return 'jpg';
  }
}
