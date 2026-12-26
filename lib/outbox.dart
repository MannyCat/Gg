import 'dart:async';

import 'package:flutter/material.dart';

import 'api.dart';
import 'local_store.dart';
import 'util.dart';

/// Счётчик сообщений, ожидающих отправки при отсутствии сети.
final ValueNotifier<int> neoOutboxCount = ValueNotifier<int>(0);

/// Очередь исходящих сообщений: если сети нет, сообщение не теряется,
/// а сохраняется на диске и отправляется автоматически позже.
class Outbox {
  Outbox._();

  static const _key = 'send_queue';
  static bool _flushing = false;

  static Future<List<Map<String, dynamic>>> _read() async {
    final raw = await LocalStore.read(_key);
    if (raw is! List) return [];
    return raw
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  static Future<void> _write(List<Map<String, dynamic>> items) async {
    if (items.isEmpty) {
      await LocalStore.remove(_key);
    } else {
      await LocalStore.write(_key, items);
    }
    neoOutboxCount.value = items.length;
  }

  /// Количество сообщений в очереди на отправку.
  static Future<int> refreshCount() async {
    final items = await _read();
    neoOutboxCount.value = items.length;
    return items.length;
  }

  /// Ставит сообщение в очередь.
  static Future<void> enqueue({
    required Object circleId,
    Object? recipientId,
    required String body,
    Object replyTo = 0,
    List<Map<String, Object?>> attachments = const [],
  }) async {
    final items = await _read();
    items.add({
      'circleId': circleId.toString(),
      'recipientId': recipientId?.toString(),
      'body': body,
      'replyTo': replyTo.toString(),
      'attachments': attachments.map((a) => Map<String, Object?>.from(a)).toList(),
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
    await _write(items);
  }

  /// Отправляет все накопленные сообщения. Возвращает число отправленных.
  ///
  /// Останавливается на первой сетевой ошибке (сообщения остаются в очереди).
  /// Явные ошибки сервера (ApiException) снимают сообщение с очереди, чтобы
  /// оно не блокировало остальные.
  static Future<int> flush() async {
    if (_flushing) return 0;
    _flushing = true;
    var sent = 0;
    final rejected = <String>[];
    try {
      var items = await _read();
      if (items.isEmpty) {
        neoOutboxCount.value = 0;
        return 0;
      }
      final left = <Map<String, dynamic>>[];
      var networkFailed = false;
      for (var i = 0; i < items.length; i++) {
        final item = items[i];
        if (networkFailed) {
          left.add(item);
          continue;
        }
        final rawAttachments = item['attachments'];
        final attachments = rawAttachments is List
            ? rawAttachments
                .whereType<Map>()
                .map((a) => Map<String, Object?>.from(a))
                .toList()
            : <Map<String, Object?>>[];
        final circleId = '${item['circleId'] ?? '0'}';
        final recipient = item['recipientId'];
        try {
          await Api.sendMessage(
            circleId == '0' ? 0 : circleId,
            '${item['body'] ?? ''}',
            replyTo: item['replyTo'] ?? 0,
            recipientId: (recipient == null || recipient == 'null' || recipient == '0')
                ? null
                : recipient,
            attachments: attachments,
          );
          sent++;
        } on ApiException catch (e) {
          if (e.status == null || e.status == 0) {
            networkFailed = true;
            left.add(item);
          } else {
            // Сервер отклонил сообщение — убираем из очереди.
            rejected.add(e.message);
            debugPrint('[outbox] rejected: ${e.message}');
          }
        } catch (e) {
          if (isNetworkError(e)) {
            networkFailed = true;
            left.add(item);
          } else {
            rejected.add(cleanError(e));
            debugPrint('[outbox] dropped: $e');
          }
        }
      }
      items = left;
      await _write(items);
      if (sent > 0 || rejected.isNotEmpty) {
        final text = [
          if (sent > 0) 'Отправлено из очереди: $sent',
          if (rejected.isNotEmpty)
            'Не отправлено: ${rejected.length} (${rejected.first})',
        ].join('. ');
        neoMessengerKey.currentState?.showSnackBar(
          SnackBar(content: Text(text)),
        );
      }
      return sent;
    } finally {
      _flushing = false;
    }
  }
}
