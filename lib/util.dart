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

Widget avatar(String label, {double radius = 17, double? fontSize}) =>
    CircleAvatar(
      radius: radius,
      backgroundColor: Colors.white12,
      child: Text(initial(label), style: TextStyle(fontSize: fontSize)),
    );
