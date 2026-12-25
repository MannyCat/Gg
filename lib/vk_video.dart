import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

const _vkUserAgent =
    'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) '
    'Chrome/120.0.0.0 Mobile Safari/537.36';

/// Ошибка получения прямой ссылки на видео.
class VkVideoException implements Exception {
  const VkVideoException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Прямая ссылка на воспроизводимое видео (и, если известно, постер).
class VideoSource {
  const VideoSource({
    required this.pageUrl,
    required this.directUrl,
    this.posterUrl,
    this.title,
    this.durationSeconds,
    this.isVk = false,
  });

  final String pageUrl;
  final String directUrl;
  final String? posterUrl;
  final String? title;
  final int? durationSeconds;
  final bool isVk;

  Map<String, String> get httpHeaders => isVk
      ? const {
          'User-Agent': _vkUserAgent,
          'Referer': 'https://vk.com/',
        }
      : const {};
}

bool isDirectVideoLink(String url) {
  if (url.isEmpty) return false;
  // Видео, загруженные из чата Neo, помечаются `#video` (как голосовые
  // `#voice`): так ссылка распознаётся даже без расширения файла.
  if (url.contains('#video')) return true;
  final path = url.split('?').first.toLowerCase();
  return path.endsWith('.mp4') ||
      path.endsWith('.m4v') ||
      path.endsWith('.m3u8') ||
      path.endsWith('.webm') ||
      path.endsWith('.mov') ||
      path.endsWith('.avi') ||
      path.endsWith('.wmv') ||
      path.endsWith('.flv') ||
      path.endsWith('.mpg') ||
      path.endsWith('.mpeg') ||
      path.endsWith('.3gp') ||
      path.endsWith('.ogv') ||
      path.endsWith('.ts');
}

({int owner, int id})? parseVkVideoUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null) return null;
  final host = uri.host.toLowerCase();
  final isVk = host == 'vk.com' ||
      host.endsWith('.vk.com') ||
      host == 'vkvideo.ru' ||
      host.endsWith('.vkvideo.ru') ||
      host == 'vk.ru' ||
      host.endsWith('.vk.ru');
  if (!isVk) return null;
  final match = RegExp(r'(?:video|clip)(-?\d+)_(\d+)', caseSensitive: false)
      .firstMatch(url);
  if (match != null) {
    final owner = int.tryParse(match.group(1)!);
    final id = int.tryParse(match.group(2)!);
    if (owner != null && id != null) return (owner: owner, id: id);
  }
  if (uri.path.toLowerCase().contains('video_ext.php')) {
    final owner = int.tryParse(uri.queryParameters['oid'] ?? '');
    final id = int.tryParse(uri.queryParameters['id'] ?? '');
    if (owner != null && id != null) return (owner: owner, id: id);
  }
  return null;
}

bool isVkVideoLink(String url) => parseVkVideoUrl(url) != null;

String _fixLegacy(String value) {
  if (value.isEmpty) return value;
  final out = StringBuffer();
  for (final code in value.codeUnits) {
    if (code > 0xFF) return value;
  }
  const table = <int>[
    0x0402, 0x0403, 0x201A, 0x0453, 0x201E, 0x2026, 0x2020, 0x2021,
    0x20AC, 0x2030, 0x0409, 0x2039, 0x040A, 0x040C, 0x040B, 0x040F,
    0x0452, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
    0xFFFD, 0x2122, 0x0459, 0x203A, 0x045A, 0x045C, 0x045B, 0x045F,
    0x00A0, 0x040E, 0x045E, 0x0408, 0x00A4, 0x0490, 0x00A6, 0x00A7,
    0x0401, 0x00A9, 0x0404, 0x00AB, 0x00AC, 0x00AD, 0x00AE, 0x0407,
    0x00B0, 0x00B1, 0x0406, 0x0456, 0x0491, 0x00B5, 0x00B6, 0x00B7,
    0x0451, 0x2116, 0x0454, 0x00BB, 0x0458, 0x0405, 0x0455, 0x0457,
  ];
  for (final code in value.codeUnits) {
    if (code < 0x80) {
      out.writeCharCode(code);
    } else if (code < 0xC0) {
      out.writeCharCode(table[code - 0x80]);
    } else {
      out.writeCharCode(0x0410 + (code - 0xC0));
    }
  }
  return out.toString();
}

String _unescapeHtml(String value) => value
    .replaceAll('&amp;', '&')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>');

void _collectStrings(dynamic value, List<String> out, [int depth = 0]) {
  if (depth > 9 || value == null) return;
  if (value is String) {
    if (value.isNotEmpty) out.add(value);
    return;
  }
  if (value is List) {
    for (final item in value) {
      _collectStrings(item, out, depth + 1);
    }
    return;
  }
  if (value is Map) {
    for (final item in value.values) {
      _collectStrings(item, out, depth + 1);
    }
  }
}

int _qualityRank(String url) {
  final type = Uri.tryParse(url)?.queryParameters['type'];
  switch (type) {
    case '4':
      return 1080;
    case '3':
      return 720;
    case '2':
      return 480;
    case '1':
      return 360;
    case '0':
      return 240;
  }
  return 480;
}

String _pickSource(List<String> sources) {
  String? best;
  var bestRank = -1;
  String? any;
  var anyRank = -1;
  for (final source in sources) {
    final rank = _qualityRank(source);
    if (rank <= 720 && rank > bestRank) {
      bestRank = rank;
      best = source;
    }
    if (rank > anyRank) {
      anyRank = rank;
      any = source;
    }
  }
  return best ?? any ?? sources.first;
}

class _CachedVideo {
  const _CachedVideo(this.future, this.at);

  final Future<VideoSource> future;
  final DateTime at;
}

final Map<String, _CachedVideo> _vkCache = {};
const _vkCacheTtl = Duration(minutes: 10);

/// Получает прямую MP4-ссылку для страницы видео VK.
///
/// VK отдаёт мобильному клиенту HTML-плеер в ответе `al_video.php`
/// с несколькими `<source type="video/mp4">`. Токены в ссылках привязаны
/// к IP и времени, поэтому запрос идёт с устройства пользователя.
Future<VideoSource> resolveVkVideo(String pageUrl) {
  final ref = parseVkVideoUrl(pageUrl);
  if (ref == null) {
    throw const VkVideoException('Это не ссылка на видео VK.');
  }
  final key = '${ref.owner}_${ref.id}';
  final now = DateTime.now();
  final cached = _vkCache[key];
  if (cached != null && now.difference(cached.at) < _vkCacheTtl) {
    return cached.future;
  }
  final future = _fetchVkVideo(ref, pageUrl);
  _vkCache[key] = _CachedVideo(future, now);
  future.then<void>(
    (_) {},
    onError: (Object _) {
      if (_vkCache[key]?.future == future) _vkCache.remove(key);
    },
  );
  return future;
}

String? _vkReason(dynamic decoded) {
  if (decoded is! Map) return null;
  final payload = decoded['payload'];
  if (payload is! List || payload.length < 2) return null;
  final items = payload[1];
  if (items is! List) return null;
  for (final item in items) {
    if (item is! String) continue;
    var message = _fixLegacy(item).trim();
    if (message.length >= 2 &&
        message.startsWith('"') &&
        message.endsWith('"')) {
      message = message
          .substring(1, message.length - 1)
          .replaceAll(r'\"', '"')
          .trim();
    }
    if (message.isEmpty || message.length > 240) continue;
    if (RegExp(r'[А-Яа-яA-Za-z]').hasMatch(message)) return message;
  }
  return null;
}

Future<VideoSource> _fetchVkVideo(
  ({int owner, int id}) ref,
  String pageUrl,
) async {
  final list = Uri.tryParse(pageUrl)?.queryParameters['list'] ?? '';
  final response = await http
      .post(
        Uri.parse('https://vk.com/al_video.php'),
        headers: {
          'User-Agent': _vkUserAgent,
          'Accept': '*/*',
          'X-Requested-With': 'XMLHttpRequest',
          'Referer': pageUrl,
        },
        body: {
          'act': 'show',
          'al': '1',
          'video': '${ref.owner}_${ref.id}',
          if (list.isNotEmpty) 'list': list,
        },
      )
      .timeout(const Duration(seconds: 20));
  if (response.statusCode < 200 || response.statusCode >= 300) {
    throw VkVideoException('VK ответил ошибкой ${response.statusCode}.');
  }
  dynamic decoded;
  try {
    List<int> bytes = response.bodyBytes;
    // VK может прислать gzip независимо от заголовков запроса.
    if (bytes.length >= 2 && bytes[0] == 0x1F && bytes[1] == 0x8B) {
      bytes = gzip.decode(bytes);
    }
    // VK отдаёт JSON в windows-1251. Декодируем как latin1 (байт в байт),
    // чтобы не терять структуру, а кириллицу в заголовке чиним отдельно.
    decoded = jsonDecode(latin1.decode(bytes));
  } catch (_) {
    throw const VkVideoException('Не удалось разобрать ответ VK.');
  }
  final strings = <String>[];
  _collectStrings(decoded, strings);
  final html = strings
      .where((s) => s.contains('<source') || s.contains('<video'))
      .join('\n');
  final sources = <String>[];
  final sourceMatches = RegExp(
    r'''<source[^>]*\bsrc=["']([^"']+)["'][^>]*>''',
    caseSensitive: false,
  ).allMatches(html);
  for (final match in sourceMatches) {
    var url = _unescapeHtml(match.group(1)!);
    if (url.startsWith('//')) url = 'https:$url';
    if (url.startsWith('http')) sources.add(url);
  }
  if (sources.isEmpty) {
    final raw = strings.join('\n');
    final fallback = RegExp(
      r'''https?:(?:\\?/){2}[^"'\s<>]+?\.mp4[^"'\s<>]*''',
      caseSensitive: false,
    ).allMatches(raw);
    for (final match in fallback) {
      final url = _unescapeHtml(match.group(0)!.replaceAll(r'\/', '/'));
      if (url.startsWith('http')) sources.add(url);
    }
  }
  if (sources.isEmpty) {
    throw VkVideoException(
      _vkReason(decoded) ??
          'VK не отдал ссылку на видео. Возможно, видео удалено или закрыто.',
    );
  }
  final posterMatch = RegExp(
    r'''<video[^>]*\bposter=["']([^"']+)["']''',
    caseSensitive: false,
  ).firstMatch(html);
  final poster = posterMatch == null
      ? null
      : _unescapeHtml(posterMatch.group(1)!);
  final durationMatch =
      RegExp(r'''data-duration=["'](\d+)["']''').firstMatch(html);
  final duration =
      durationMatch == null ? null : int.tryParse(durationMatch.group(1)!);
  String? title;
  for (final value in strings) {
    final candidate = _fixLegacy(value).trim();
    if (candidate.isEmpty || candidate.length > 160) continue;
    if (candidate.contains('<') ||
        candidate.contains('{') ||
        candidate.contains('}') ||
        candidate.contains('function') ||
        candidate.contains('addTemplates') ||
        candidate.contains('addLangKeys') ||
        candidate.contains('window.')) {
      continue;
    }
    title = candidate;
    break;
  }
  return VideoSource(
    pageUrl: pageUrl,
    directUrl: _pickSource(sources),
    posterUrl: poster,
    title: title,
    durationSeconds: duration,
    isVk: true,
  );
}

/// Получает источник для страницы VK или прямой ссылки на видео.
Future<VideoSource> resolveVideoSource(String url) async {
  final trimmed = url.trim();
  if (isVkVideoLink(trimmed)) return resolveVkVideo(trimmed);
  if (isDirectVideoLink(trimmed)) {
    final direct = trimmed.split('#').first;
    return VideoSource(pageUrl: direct, directUrl: direct);
  }
  throw const VkVideoException('Этот формат видео пока не поддерживается.');
}

final RegExp _urlPattern = RegExp(r'https?://[^\s<>"]+', caseSensitive: false);

List<String> extractUrls(String text) {
  final out = <String>[];
  for (final match in _urlPattern.allMatches(text)) {
    var url = match.group(0)!;
    url = url.replaceFirst(RegExp(r'[.,;:!?)\]}>]+$'), '');
    if (url.isNotEmpty && !out.contains(url)) out.add(url);
  }
  return out;
}

/// Возвращает ссылки на видео (VK или прямые файлы), найденные в тексте.
List<String> extractPlayableVideoLinks(String text) => extractUrls(text)
    .where((url) => isVkVideoLink(url) || isDirectVideoLink(url))
    .toList();

/// Убирает из текста ссылки, которые показаны видеокарточкой.
String stripLinks(String text, Iterable<String> links) {
  var out = text;
  for (final link in links) {
    out = out.replaceAll(link, '');
  }
  out = out
      .replaceAll(RegExp(r'[ \t]+\n'), '\n')
      .replaceAll(RegExp(r'[ \t]{2,}'), ' ')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
  return out;
}
