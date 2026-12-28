import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'app_info.dart';

/// Ошибка проверки обновлений с человекочитаемым текстом.
class UpdateException implements Exception {
  const UpdateException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Опубликованный релиз GitHub.
class NeoRelease {
  const NeoRelease({
    required this.tag,
    required this.version,
    required this.title,
    required this.notes,
    required this.pageUrl,
    this.apkUrl,
    this.apkSize,
    this.apkSha256,
    this.publishedAt,
  });

  final String tag;

  /// Версия без ведущих `v`/`release-`, например `0.8.0`.
  final String version;
  final String title;
  final String notes;
  final String pageUrl;
  final String? apkUrl;
  final int? apkSize;

  /// SHA-256 APK в нижнем регистре (из поля `digest` релиза GitHub), если он
  /// опубликован. Используется для проверки целостности скачанного файла.
  final String? apkSha256;
  final DateTime? publishedAt;

  String get displayTitle =>
      title.trim().isNotEmpty ? title.trim() : 'Grustnogram Neo $version';
}

/// Проверка обновлений через GitHub Releases API.
class UpdateService {
  UpdateService._();

  static const Duration timeout = Duration(seconds: 14);

  /// Настроена ли сборка для проверки обновлений.
  static bool get configured => repoSlug.isNotEmpty;

  /// `owner/repo`, извлечённый из [neoGithubRepo].
  static String get repoSlug {
    var raw = neoGithubRepo.trim();
    if (raw.isEmpty) return '';
    final url = RegExp(r'github\.com[/:]([^/\s]+)/([^/\s#?]+)').firstMatch(raw);
    if (url != null) {
      raw = '${url.group(1)}/${url.group(2)}';
    }
    raw = raw.replaceAll(RegExp(r'\.git$'), '');
    raw = raw.replaceAll(RegExp(r'^/+|/+$'), '');
    final parts = raw.split('/');
    if (parts.length != 2 || parts[0].isEmpty || parts[1].isEmpty) return '';
    return '${parts[0]}/${parts[1]}';
  }

  /// Загружает последний стабильный релиз репозитория.
  static Future<NeoRelease> fetchLatest({http.Client? client}) async {
    final slug = repoSlug;
    if (slug.isEmpty) {
      throw const UpdateException(
        'Проверка обновлений не настроена в этой сборке.',
      );
    }
    final ownClient = client == null;
    final c = client ?? http.Client();
    try {
      final uri = Uri.https('api.github.com', '/repos/$slug/releases/latest');
      final res = await c.get(uri, headers: {
        'Accept': 'application/vnd.github+json',
        'X-GitHub-Api-Version': '2022-11-28',
        'User-Agent': 'Grustnogram-Neo/$neoVersion (Android)',
      }).timeout(timeout);
      if (res.statusCode == 404) {
        throw const UpdateException(
          'Релизы не найдены. Возможно, репозиторий приватный или релизы ещё не опубликованы.',
        );
      }
      if (res.statusCode == 403 || res.statusCode == 429) {
        throw const UpdateException(
          'GitHub временно ограничил запросы. Попробуйте позже.',
        );
      }
      if (res.statusCode != 200) {
        throw UpdateException(
          'GitHub ответил ошибкой ${res.statusCode}. Попробуйте позже.',
        );
      }
      final data = jsonDecode(utf8.decode(res.bodyBytes));
      if (data is! Map) {
        throw const UpdateException('Неожиданный ответ GitHub.');
      }
      return parseRelease(data.cast<String, dynamic>());
    } on UpdateException {
      rethrow;
    } on TimeoutException {
      throw const UpdateException(
        'GitHub не ответил вовремя. Проверьте интернет и попробуйте ещё раз.',
      );
    } on http.ClientException {
      throw const UpdateException(
        'Нет связи с GitHub. Проверьте интернет и попробуйте ещё раз.',
      );
    } on FormatException {
      throw const UpdateException('Не удалось разобрать ответ GitHub.');
    } catch (_) {
      throw const UpdateException(
        'Нет связи с GitHub. Проверьте интернет и попробуйте ещё раз.',
      );
    } finally {
      if (ownClient) c.close();
    }
  }

  /// Разбирает JSON релиза GitHub в [NeoRelease].
  static NeoRelease parseRelease(Map<String, dynamic> json) {
    final tag = (json['tag_name'] ?? '').toString().trim();
    final version = versionFromTag(tag);
    final assets = json['assets'];
    String? apkUrl;
    int? apkSize;
    String? apkSha256;
    if (assets is List) {
      for (final raw in assets) {
        if (raw is! Map) continue;
        final name = (raw['name'] ?? '').toString();
        final url = (raw['browser_download_url'] ?? '').toString();
        if (url.isEmpty || !name.toLowerCase().endsWith('.apk')) continue;
        final size = raw['size'];
        final sizeNum = size is num ? size.toInt() : null;
        final sha = sha256FromDigest(raw['digest']);
        final preferred = name.toLowerCase().contains('neo');
        if (apkUrl == null || preferred) {
          apkUrl = url;
          apkSize = sizeNum;
          apkSha256 = sha;
        }
        if (preferred) break;
      }
    }
    DateTime? published;
    final rawDate = (json['published_at'] ?? '').toString();
    if (rawDate.isNotEmpty) published = DateTime.tryParse(rawDate);
    return NeoRelease(
      tag: tag,
      version: version,
      title: (json['name'] ?? '').toString(),
      notes: (json['body'] ?? '').toString().trim(),
      pageUrl: (json['html_url'] ?? 'https://github.com/$repoSlug/releases')
          .toString(),
      apkUrl: apkUrl,
      apkSize: apkSize,
      apkSha256: apkSha256,
      publishedAt: published,
    );
  }

  /// Достаёт SHA-256 из поля `digest` релиза GitHub (`sha256:<hex>`).
  /// Возвращает `null`, если поле отсутствует или имеет другой формат.
  static String? sha256FromDigest(Object? raw) {
    final value = (raw ?? '').toString().trim().toLowerCase();
    if (!value.startsWith('sha256:')) return null;
    final hex = value.substring(7).trim();
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(hex)) return null;
    return hex;
  }

  /// `v0.8.0` / `release-0.8.0` → `0.8.0`; если цифр нет — тег как есть.
  static String versionFromTag(String tag) {
    final match = RegExp(r'\d+(?:\.\d+)*').firstMatch(tag);
    if (match == null) return tag.trim();
    return match.group(0)!;
  }

  static List<int> _parts(String version) {
    final match = RegExp(r'\d+(?:\.\d+)*').firstMatch(version);
    if (match == null) return const [0];
    return match
        .group(0)!
        .split('.')
        .map((p) => int.tryParse(p) ?? 0)
        .toList(growable: false);
  }

  /// Сравнение версий по числовым сегментам: >0 — [a] новее [b].
  static int compareVersions(String a, String b) {
    final pa = _parts(a);
    final pb = _parts(b);
    final length = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < length; i++) {
      final x = i < pa.length ? pa[i] : 0;
      final y = i < pb.length ? pb[i] : 0;
      if (x != y) return x > y ? 1 : -1;
    }
    return 0;
  }

  /// Есть ли в релизе версия новее установленной.
  static bool isNewer(String candidate, [String current = neoVersion]) =>
      compareVersions(candidate, current) > 0;
}
