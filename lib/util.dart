import 'package:flutter/material.dart';

import 'widgets/app_text_scale.dart';

/// Цвета темы. Меняются в рантайме при включении AMOLED-темы
/// (см. [applyNeoTheme]), поэтому это обычные переменные, а не `const`.
Color ink = const Color(0xFF090909);
Color panel = const Color(0xFF151515);
Color soft = const Color(0xFF1E1E1E);
const muted = Color(0xFF929292);

/// Применяет палитру: обычную тёмную или AMOLED (чистый чёрный фон).
void applyNeoTheme({required bool amoled}) {
  ink = amoled ? const Color(0xFF000000) : const Color(0xFF090909);
  panel = amoled ? const Color(0xFF0B0B0B) : const Color(0xFF151515);
  soft = amoled ? const Color(0xFF161616) : const Color(0xFF1E1E1E);
}

/// Похоже ли исключение на отсутствие сети/таймаут (а не на отказ сервера).
bool isNetworkError(Object e) {
  final value = e.toString();
  return value.contains('SocketException') ||
      value.contains('ClientException') ||
      value.contains('TimeoutException') ||
      value.contains('Failed host lookup') ||
      value.contains('Connection') ||
      value.contains('HandshakeException');
}

/// Глобальный ключ для снекбаров из любого места приложения
/// (например, уведомление о новом сообщении из Pusher).
final GlobalKey<ScaffoldMessengerState> neoMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

InputDecoration dec(String hint) => InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(color: Colors.white38),
      filled: true,
      fillColor: panel,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
    );

String cleanError(Object e) {
  final message = e
      .toString()
      .replaceFirst(RegExp(r'^(Exception|FormatException): '), '')
      .trim();
  if (message.isEmpty || message.toLowerCase() == 'null') {
    return 'Что-то пошло не так. Попробуйте ещё раз.';
  }
  if (message.contains('SocketException') ||
      message.contains('ClientException') ||
      message.contains('TimeoutException') ||
      message.contains('Failed host lookup') ||
      message.contains('Connection')) {
    return 'Нет связи с сервером. Проверьте интернет.';
  }
  return message;
}

void snack(BuildContext context, String text) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
}

/// Первое непустое значение из словаря (не null и не строка "null").
dynamic pick(Map m, List<String> keys) {
  for (final k in keys) {
    final v = m[k];
    if (v == null) continue;
    final s = v.toString();
    if (s.isNotEmpty && s != 'null') return v;
  }
  return null;
}

String text(Map m, List<String> keys, [String fallback = '']) =>
    pick(m, keys)?.toString() ?? fallback;

bool truthy(dynamic v) =>
    v == true || v == 1 || v == '1' || v == 'true' || v == 'True';

/// Сколько участников беседы сейчас в сети. Сервер отдаёт это поле
/// как число (`online`), иногда как список — поддерживаем оба варианта.
int onlineCount(Map m) {
  final raw = pick(m, ['online', 'online_count', 'users_online']);
  if (raw is List) return raw.length;
  if (raw is num) return raw.toInt();
  if (raw is bool) return raw ? 1 : 0;
  return int.tryParse('${raw ?? ''}') ?? 0;
}

Map<String, dynamic> asMap(dynamic v) =>
    v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

String initial(String s) {
  final t = s.trim();
  if (t.isEmpty) return '?';
  return String.fromCharCode(t.runes.first).toUpperCase();
}

// ---------- аватары ----------

/// Ссылка на аватар: сначала уменьшенные версии, потом обычные поля.
String? avatarUrl(Map m) {
  final direct = pick(m, [
    'avatar_250',
    'avatar_100',
    'avatar',
    'avatar_url',
    'user_avatar',
    'photo',
    'image',
  ]);
  if (direct is String && direct.startsWith('http')) return direct;
  final nested = m['user'];
  if (nested is Map) return avatarUrl(asMap(nested));
  return null;
}

Widget avatar(String label,
    {double radius = 17, double? fontSize, String? url}) {
  final u = (url != null && url.startsWith('http')) ? url : null;
  return CircleAvatar(
    radius: radius,
    backgroundColor: Colors.white12,
    foregroundImage: u == null ? null : NetworkImage(u),
    onForegroundImageError: u == null ? null : (_, __) {},
    // CircleAvatar сам отключает масштаб текста; возвращаем общий размер
    // шрифта Neo и вписываем инициал в круг, чтобы он не вылезал.
    child: NeoFullTextScale(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          initial(label),
          style: TextStyle(fontSize: fontSize ?? radius * 0.8),
        ),
      ),
    ),
  );
}

// ---------- время ----------

/// Разбирает Unix (секунды/миллисекунды), ISO-строку или числовую строку.
DateTime? parseTime(dynamic v) {
  if (v == null) return null;
  if (v is num) {
    final n = v.toInt();
    if (n <= 0) return null;
    return DateTime.fromMillisecondsSinceEpoch(
      n < 100000000000 ? n * 1000 : n,
    );
  }
  if (v is DateTime) return v.toLocal();
  var s = v.toString().trim();
  if (s.isEmpty || s == 'null' || s == '0') return null;
  final n = int.tryParse(s);
  if (n != null) return parseTime(n);
  s = s.replaceFirst(' ', 'T');
  final parsed = DateTime.tryParse(s);
  if (parsed != null) return parsed.toLocal();
  // "2024-01-02 12:30:00" без T уже обработано выше; пробуем UTC-формат.
  if (!s.endsWith('Z') && !s.contains('+')) {
    final utc = DateTime.tryParse('${s}Z');
    if (utc != null) return utc.toLocal();
  }
  return null;
}

String _two(int n) => n.toString().padLeft(2, '0');

String hhmm(DateTime d) => '${_two(d.hour)}:${_two(d.minute)}';

String fullDate(DateTime d) =>
    '${_two(d.day)}.${_two(d.month)}.${d.year} ${hhmm(d)}';

String dayLabel(DateTime d) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'Сегодня';
  if (diff == 1) return 'Вчера';
  return '${_two(d.day)}.${_two(d.month)}.${d.year}';
}

bool sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

String timeAgo(dynamic raw) {
  final d = parseTime(raw);
  if (d == null) return '';
  final now = DateTime.now();
  final diff = now.difference(d);
  if (diff.isNegative || diff.inMinutes < 1) return 'только что';
  if (diff.inMinutes < 60) return '${diff.inMinutes} мин';
  if (diff.inHours < 24) return '${diff.inHours} ч';
  if (diff.inDays < 7) return '${diff.inDays} дн';
  return '${_two(d.day)}.${_two(d.month)}.${_two(d.year % 100)}';
}

// ---------- медиа и вложения ----------

String? mediaUrlOf(dynamic v) {
  if (v == null) return null;
  if (v is String) {
    final s = v.trim();
    return s.startsWith('http') ? s : null;
  }
  if (v is Map) {
    final u = pick(v, ['url', 'src', 'image', 'photo', 'link', 'file']);
    return mediaUrlOf(u);
  }
  return null;
}

String? postImage(Map p) {
  final list = postMedia(p);
  return list.isEmpty ? null : list.first;
}

List<String> postMedia(Map p) {
  final out = <String>[];
  void collect(dynamic raw) {
    if (raw is! List) return;
    for (final item in raw) {
      final u = mediaUrlOf(item);
      if (u != null && !out.contains(u)) out.add(u);
    }
  }

  collect(p['media']);
  if (out.isEmpty) collect(p['media_250']);
  if (out.isEmpty) collect(p['images']);
  if (out.isEmpty) {
    for (final k in ['image', 'photo', 'image_url']) {
      final u = mediaUrlOf(p[k]);
      if (u != null && !out.contains(u)) out.add(u);
    }
  }
  return out;
}

String? postThumb(Map p) {
  final thumbs = p['media_250'];
  if (thumbs is List && thumbs.isNotEmpty) {
    final u = mediaUrlOf(thumbs.first);
    if (u != null) return u;
  }
  return postImage(p);
}

List<Map<String, dynamic>> attachmentMaps(dynamic raw) {
  if (raw is! List) return [];
  return raw.whereType<Map>().map(asMap).toList();
}

List<String> attachmentUrls(dynamic raw) {
  final out = <String>[];
  for (final item in attachmentMaps(raw)) {
    final type = text(item, ['type']).toLowerCase();
    if (type == 'reaction') continue;
    final u = mediaUrlOf(item) ?? mediaUrlOf(item['data']);
    if (u != null) out.add(u);
  }
  return out;
}

bool looksLikeImage(String url) {
  final path = url.split('?').first.toLowerCase();
  return path.endsWith('.jpg') ||
      path.endsWith('.jpeg') ||
      path.endsWith('.png') ||
      path.endsWith('.gif') ||
      path.endsWith('.webp');
}

bool isVideoUrl(String url) {
  if (url.isEmpty) return false;
  if (url.contains('#video')) return true;
  final path = url.split('?').first.toLowerCase();
  // Check file extensions
  final isFileVideo = path.endsWith('.mp4') ||
      path.endsWith('.m3u8') ||
      path.endsWith('.webm') ||
      path.endsWith('.mov') ||
      path.endsWith('.avi') ||
      path.endsWith('.wmv') ||
      path.endsWith('.flv') ||
      path.endsWith('.vob') ||
      path.endsWith('.mpg') ||
      path.endsWith('.mpeg') ||
      path.endsWith('.3gp') ||
      path.endsWith('.ogv') ||
      path.endsWith('.ts');
  // Check known video platforms and patterns
  final isPlatformVideo = url.contains('rutube.ru') ||
      // VK video formats: vk.com/video{id}_{owner} or vk.com/video-owner_id
      url.contains('vk.com/video') ||
      url.contains('vkvideo.ru') ||
      // YouTube formats
      url.contains('youtube.com/watch') ||
      url.contains('youtu.be') ||
      // VK embed format with parameters
      url.contains('video?') ||
      // Generic video patterns
      url.contains('?v=') ||
      // Twitter/X video
      url.contains('twitter.com/video') ||
      url.contains('x.com/video');
  return isFileVideo || isPlatformVideo;
}

bool isAudioLink(String url) {
  if (url.isEmpty) return false;
  if (url.contains('#voice')) return true;
  final path = url.split(RegExp(r'[?#]')).first.toLowerCase();
  return path.endsWith('.m4a') ||
      path.endsWith('.mp3') ||
      path.endsWith('.ogg') ||
      path.endsWith('.opus') ||
      path.endsWith('.aac') ||
      path.endsWith('.wav') ||
      path.endsWith('.amr') ||
      path.endsWith('.flac') ||
      path.endsWith('.weba');
}

// ---------- поля публикаций ----------

String postId(Map p) => text(p, ['id', 'post_id']);

/// Уникальный ключ записи в списках. У репоста это `repost_id`, у обычной
/// публикации — `id`: оригинал и его репост имеют одинаковый `id`, поэтому
/// без префикса они считались бы одной и той же записью.
String postRecordKey(Map p) {
  if (truthy(p['repost'])) {
    final repostId = text(p, ['repost_id']);
    if (repostId.isNotEmpty) return 'r$repostId';
  }
  return 'p${postId(p)}';
}

/// Идентификатор записи репоста (только для строк с `repost == 1`).
String postRepostId(Map p) =>
    truthy(p['repost']) ? text(p, ['repost_id']) : '';

int _countOf(dynamic v) {
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? 0;
  if (v is Map) {
    final c = v['count'] ?? v['total'] ?? v['count_likes'];
    if (c is num) return c.toInt();
    if (c is String) {
      final n = int.tryParse(c);
      if (n != null) return n;
    }
    final list = v['users'] ?? v['data'];
    if (list is List) return list.length;
  }
  return 0;
}

int likesCount(Map p) {
  final raw = p['likes'];
  if (raw != null) return _countOf(raw);
  return _countOf(p['likes_count']);
}

int commentsCount(Map p) {
  final raw = p['comments'];
  if (raw != null) return _countOf(raw);
  return _countOf(p['comments_count']);
}

List<Map<String, dynamic>> likesUsers(Map p) {
  final raw = p['likes'];
  if (raw is Map && raw['users'] is List) {
    return (raw['users'] as List).whereType<Map>().map(asMap).toList();
  }
  final extra = p['likes_users'];
  if (extra is List) return extra.whereType<Map>().map(asMap).toList();
  return [];
}

List<Map<String, dynamic>> commentData(Map p) {
  final raw = p['comments'];
  if (raw is Map && raw['data'] is List) {
    return (raw['data'] as List).whereType<Map>().map(asMap).toList();
  }
  return [];
}

List<String> tagsOf(Map p) {
  final raw = p['tags'];
  if (raw is! List) return [];
  final out = <String>[];
  for (final t in raw) {
    final s = t is Map
        ? text(t, ['tag', 'title', 'name', 'text'])
        : (t?.toString() ?? '');
    final clean = s.replaceFirst(RegExp(r'^#'), '').trim();
    if (clean.isNotEmpty && !out.contains(clean)) out.add(clean);
  }
  return out;
}

List<String> linksOf(Map p) {
  final raw = p['links'];
  if (raw is! List) return [];
  final out = <String>[];
  for (final item in raw) {
    final s = item is Map
        ? text(item, ['url', 'link', 'href'])
        : (item?.toString() ?? '');
    if (s.startsWith('http') && !out.contains(s)) out.add(s);
  }
  return out;
}

// ---------- форматирование ----------

String formatCount(int n) {
  if (n >= 1000000) {
    final v = (n / 1000000).toStringAsFixed(1).replaceFirst('.0', '');
    return '${v.replaceFirst('.', ',')} млн';
  }
  if (n >= 1000) {
    final v = (n / 1000).toStringAsFixed(1).replaceFirst('.0', '');
    return '${v.replaceFirst('.', ',')} тыс';
  }
  return '$n';
}

String plural(int n, String one, String few, String many) {
  final mod10 = n % 10;
  final mod100 = n % 100;
  if (mod10 == 1 && mod100 != 11) return one;
  if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) return few;
  return many;
}

/// Разобранное уведомление из /notifications: автор, действие и превью.
/// Автор и текст показываются отдельными зонами, чтобы клик по нику вёл
/// в профиль, а клик по телу — к публикации/секрету (как на сайте).
({String nick, String action, String preview}) eventParts(
  Map<String, dynamic> item,
) {
  final d = asMap(item['data']);
  final type = text(item, ['type']).toLowerCase();
  final nick = text(d, ['nickname'], text(item, ['nickname', 'author_nickname']))
      .replaceFirst(RegExp(r'^@'), '');
  final body = text(d, ['text', 'message', 'comment']).trim();
  String action;
  var preview = body;
  switch (type) {
    case 'follow':
    case 'follower':
      action = 'подписался на вас';
      preview = '';
    case 'like':
    case 'likes':
      action = 'разбил сердце';
      preview = '';
    case 'comment':
    case 'comments':
      action = 'оставил комментарий';
    case 'reply':
      action = 'ответил на комментарий';
    case 'repost':
      action = 'поделился вашей публикацией';
      preview = '';
    case 'link':
    case 'circle':
      action = 'погрустил о вас';
    case 'mention':
    case 'tag':
      action = 'упомянул вас';
    case 'secret':
    case 'secret_comment':
      action = 'ответил вам по секрету';
    case 'circle_request':
      action = 'приглашает в кружок';
    default:
      action = 'новое событие';
      if (preview.isEmpty) preview = text(item, ['text', 'message']).trim();
  }
  return (nick: nick, action: action, preview: preview);
}

/// Понятная подпись типа события из /notifications.
String eventLabel(Map<String, dynamic> item) {
  final parts = eventParts(item);
  final who = parts.nick.isEmpty ? 'Кто-то' : '@${parts.nick}';
  final tail = parts.preview.isEmpty ? '' : ': ${parts.preview}';
  return '$who ${parts.action}$tail';
}

/// Непрочитано ли уведомление. Сервер хранит флаг в `data.read`
/// (`"0"`/`"1"`), но встречается и верхнеуровневый `read`.
bool notificationUnread(Map<String, dynamic> item) {
  final d = asMap(item['data']);
  final raw = d['read'] ?? item['read'];
  return raw != null && !truthy(raw);
}

IconData eventIcon(Map<String, dynamic> item) {
  switch (text(item, ['type']).toLowerCase()) {
    case 'follow':
    case 'follower':
      return Icons.person_add_alt_1;
    case 'like':
    case 'likes':
      return Icons.heart_broken_outlined;
    case 'comment':
    case 'comments':
    case 'reply':
      return Icons.mode_comment_outlined;
    case 'repost':
      return Icons.repeat_rounded;
    case 'mention':
    case 'tag':
      return Icons.alternate_email_rounded;
    case 'link':
      return Icons.alternate_email_rounded;
    case 'circle':
    case 'circle_request':
      return Icons.forum_outlined;
    case 'secret_comment':
    case 'secret':
      return Icons.lock_outline_rounded;
    default:
      return Icons.notifications_none;
  }
}

String _notificationSlug(String raw, String route) {
  var value = raw.trim();
  if (value.isEmpty) return '';
  final marker = '/$route/';
  final at = value.indexOf(marker);
  if (at >= 0) value = value.substring(at + marker.length);
  return value.split('?').first.split('#').first.replaceAll(RegExp(r'/+$'), '');
}

/// Куда должна вести запись из /notifications.
///
/// Сайт использует `data.post_url` (а не `url`):
/// - like / comment / link / circle → публикация (`/p/<post_url>`);
/// - secret_comment → секрет (`/s/<post_url>`);
/// - follow → профиль автора уведомления.
/// Если цели нет, возвращается `none`, а карточка остаётся некликабельной.
({String kind, String value, String commentId}) notificationTarget(
  Map<String, dynamic> item,
) {
  final d = asMap(item['data']);
  final type = text(item, ['type']).toLowerCase();
  final nick =
      text(d, ['nickname'], text(item, ['nickname', 'author_nickname']))
          .replaceFirst(RegExp(r'^@'), '');
  final rawPost = text(d, ['post_url', 'url']);
  final commentId = text(item, ['id_comment'], text(d, ['id_comment']));
  final profile = nick.isEmpty
      ? (kind: 'none', value: '', commentId: '')
      : (kind: 'profile', value: nick, commentId: '');

  if (type == 'follow' || type == 'follower') return profile;

  if (type == 'secret_comment' || type == 'secret') {
    final slug = _notificationSlug(rawPost, 's');
    return slug.isEmpty
        ? profile
        : (kind: 'secret', value: slug, commentId: commentId);
  }

  final slug = _notificationSlug(rawPost, 'p');
  if (slug.isNotEmpty) {
    return (kind: 'post', value: slug, commentId: commentId);
  }
  return profile;
}
