import 'package:flutter/material.dart';

const ink = Color(0xFF090909);
const panel = Color(0xFF151515);
const muted = Color(0xFF929292);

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
    return 'Что-то пошло не так. Повторите попытку.';
  }
  if (message.contains('SocketException') ||
      message.contains('ClientException') ||
      message.contains('TimeoutException')) {
    return 'Нет связи с сервером. Проверьте интернет.';
  }
  return message;
}

void snack(BuildContext context, String text) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
}

/// Первое непустое значение из списка ключей (или null).
dynamic pick(Map m, List<String> keys) {
  for (final k in keys) {
    final v = m[k];
    if (v != null && v.toString().isNotEmpty && v.toString() != 'null') {
      return v;
    }
  }
  return null;
}

String text(Map m, List<String> keys, [String fallback = '']) =>
    pick(m, keys)?.toString() ?? fallback;

bool truthy(dynamic v) => v == true || v == 1 || v == '1' || v == 'true';

Map<String, dynamic> asMap(dynamic v) =>
    v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

String initial(String s) =>
    s.isEmpty ? '•' : String.fromCharCode(s.runes.first).toUpperCase();

String? postImage(Map p) {
  final m = p['media'];
  if (m is List && m.isNotEmpty) {
    final v = m.first;
    if (v is Map) {
      final url = pick(v, ['url', 'src']);
      return url?.toString();
    }
    return v.toString();
  }
  return pick(p, ['image', 'photo', 'image_url'])?.toString();
}

String postId(Map p) => text(p, ['id', 'post_id']);

/// Ссылка на аватарку, если сервер её отдал (имя поля не подтверждено).
String? avatarUrl(Map m) =>
    pick(m, ['avatar', 'avatar_url', 'photo', 'image'])?.toString();

/// Аватарка: буква имени, поверх неё картинка, если есть корректная ссылка.
Widget avatar(String label,
    {double radius = 17, double? fontSize, String? url}) {
  final u = (url != null && url.startsWith('http')) ? url : null;
  return CircleAvatar(
    radius: radius,
    backgroundColor: Colors.white12,
    foregroundImage: u == null ? null : NetworkImage(u),
    onForegroundImageError: u == null ? null : (_, __) {},
    child: Text(initial(label), style: TextStyle(fontSize: fontSize)),
  );
}

/// Время из ISO-строки, секунд или миллисекунд Unix (или null).
DateTime? parseTime(dynamic v) {
  if (v == null) return null;
  if (v is num) {
    final n = v.toInt();
    return DateTime.fromMillisecondsSinceEpoch(n < 100000000000 ? n * 1000 : n);
  }
  final s = v.toString().trim();
  if (s.isEmpty || s == 'null') return null;
  final n = int.tryParse(s);
  if (n != null) return parseTime(n);
  return DateTime.tryParse(s)?.toLocal();
}

String _two(int n) => n.toString().padLeft(2, '0');

String hhmm(DateTime d) => '${_two(d.hour)}:${_two(d.minute)}';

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

/// Ссылки на вложения сообщения: строки или объекты с url/src.
List<String> attachmentUrls(dynamic raw) {
  if (raw is! List) return [];
  final out = <String>[];
  for (final item in raw) {
    final url = item is Map ? pick(item, ['url', 'src', 'link']) : item;
    final s = url?.toString() ?? '';
    if (s.startsWith('http')) out.add(s);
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
