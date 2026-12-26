import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'api.dart';

/// Счётчик входящих событий личных сообщений — по нему список бесед
/// обновляется сразу, без ожидания таймера.
final ValueNotifier<int> neoInboxTick = ValueNotifier<int>(0);

/// Идентификатор беседы, открытой в данный момент (чтобы не показывать
/// уведомление о сообщении в уже открытом чате).
final ValueNotifier<String?> neoActiveChatId = ValueNotifier<String?>(null);

/// Минимальный клиент Pusher Channels на `dart:io` (WebSocket), без
/// сторонних зависимостей.
///
/// Сайт Grustnogram использует Pusher (cluster eu) и авторизует приватные
/// каналы через `POST msg.grustnogram.ru/circles/access` с access-токеном.
/// Каналы: `private-<id кружка>` (события `msg`, `reaction`, ...) и
/// `private-user-<id>` (событие `msg` — новое сообщение в любой беседе).
class Realtime {
  Realtime._();

  static final Realtime instance = Realtime._();

  static const String _key = '0f88fd47f185c425bdcf';
  static const String _cluster = 'eu';
  static const String _wsBase = 'wss://ws-$_cluster.pusher.com/app/$_key';

  static const String _eventMsg = 'msg';
  static const String _eventReaction = 'reaction';

  WebSocket? _socket;
  String? _socketId;
  bool _enabled = false;
  bool _connecting = false;
  int _retry = 0;
  Timer? _reconnectTimer;
  Timer? _pingTimer;

  final Map<String, Map<String, List<void Function(dynamic)>>> _handlers = {};
  final Set<String> _channels = {};
  final Set<String> _subscribed = {};
  final Set<String> _subscribing = {};

  bool get connected => _socket != null && _socketId != null;
  bool get enabled => _enabled;

  /// Запускает соединение (повторные вызовы безопасны).
  Future<void> start() async {
    _enabled = true;
    if (connected || _connecting) return;
    await _connect();
  }

  /// Полностью останавливает соединение и забывает подписки (выход из аккаунта).
  void stop() {
    _enabled = false;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _pingTimer?.cancel();
    _pingTimer = null;
    _connecting = false;
    _socketId = null;
    _subscribed.clear();
    _subscribing.clear();
    _channels.clear();
    _handlers.clear();
    final socket = _socket;
    _socket = null;
    try {
      socket?.close();
    } catch (_) {}
  }

  /// Переподключиться с новым токеном (после входа в аккаунт).
  Future<void> restart() async {
    final wasEnabled = _enabled;
    _closeSocket();
    _enabled = wasEnabled;
    if (_enabled) await _connect();
  }

  void _closeSocket() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _pingTimer?.cancel();
    _pingTimer = null;
    _socketId = null;
    _connecting = false;
    _subscribed.clear();
    _subscribing.clear();
    final socket = _socket;
    _socket = null;
    try {
      socket?.close();
    } catch (_) {}
  }

  Future<void> _connect() async {
    if (!_enabled || _connecting || connected) return;
    _connecting = true;
    try {
      final socket = await WebSocket.connect(
        '$_wsBase?protocol=7&client=neo&version=0.13&flash=false',
      ).timeout(const Duration(seconds: 15));
      if (!_enabled) {
        await socket.close();
        _connecting = false;
        return;
      }
      _socket = socket;
      socket.listen(
        _onData,
        onDone: _onClosed,
        onError: (_) => _onClosed(),
        cancelOnError: true,
      );
    } catch (e) {
      _connecting = false;
      debugPrint('[realtime] connect failed: $e');
      _scheduleReconnect();
    }
  }

  void _onClosed() {
    if (_socket != null) {
      debugPrint('[realtime] disconnected');
    }
    _socket = null;
    _socketId = null;
    _connecting = false;
    _pingTimer?.cancel();
    _pingTimer = null;
    _subscribed.clear();
    _subscribing.clear();
    if (_enabled) _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (!_enabled) return;
    _reconnectTimer?.cancel();
    final delay = Duration(seconds: [3, 6, 12, 20, 30][_retry.clamp(0, 4)]);
    if (_retry < 4) _retry++;
    _reconnectTimer = Timer(delay, () {
      if (_enabled) _connect();
    });
  }

  void _send(Map<String, Object?> payload) {
    final socket = _socket;
    if (socket == null) return;
    try {
      socket.add(jsonEncode(payload));
    } catch (_) {}
  }

  void _onData(dynamic raw) {
    if (raw is! String) return;
    dynamic decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return;
    }
    if (decoded is! Map) return;
    final event = '${decoded['event'] ?? ''}';
    if (event == 'pusher:connection_established') {
      final data = _decodeData(decoded['data']);
      final socketId = data is Map ? '${data['socket_id'] ?? ''}' : '';
      if (socketId.isEmpty) return;
      _socketId = socketId;
      _connecting = false;
      _retry = 0;
      debugPrint('[realtime] connected');
      _pingTimer?.cancel();
      _pingTimer = Timer.periodic(const Duration(seconds: 60), (_) {
        _send({'event': 'pusher:ping', 'data': <String, Object?>{}});
      });
      _send({'event': 'pusher:ping', 'data': <String, Object?>{}});
      for (final channel in _channels) {
        _subscribeNow(channel);
      }
      return;
    }
    if (event == 'pusher:ping') {
      _send({'event': 'pusher:pong', 'data': <String, Object?>{}});
      return;
    }
    if (event == 'pusher_internal:subscription_succeeded') {
      final channel = '${decoded['channel'] ?? ''}';
      _subscribing.remove(channel);
      _subscribed.add(channel);
      return;
    }
    if (event == 'pusher_internal:subscription_error') {
      _subscribing.remove('${decoded['channel'] ?? ''}');
      return;
    }
    if (event.startsWith('pusher')) return;
    final channel = '${decoded['channel'] ?? ''}';
    final handlers = _handlers[channel]?[event];
    if (handlers == null || handlers.isEmpty) return;
    final data = _decodeData(decoded['data']);
    for (final handler in List<void Function(dynamic)>.from(handlers)) {
      try {
        handler(data);
      } catch (e) {
        debugPrint('[realtime] handler error: $e');
      }
    }
  }

  dynamic _decodeData(dynamic data) {
    if (data is String) {
      if (data.isEmpty) return null;
      try {
        return jsonDecode(data);
      } catch (_) {
        return data;
      }
    }
    return data;
  }

  Future<void> _subscribeNow(String channel) async {
    if (channel.isEmpty || !connected) return;
    if (_subscribed.contains(channel) || _subscribing.contains(channel)) return;
    final socketId = _socketId;
    if (socketId == null) return;
    _subscribing.add(channel);
    try {
      final token = await Api.token();
      if (token == null || token.isEmpty) {
        _subscribing.remove(channel);
        return;
      }
      final auth = await Api.pusherAuth(
        token: token,
        socketId: socketId,
        channel: channel,
      );
      if (!connected || _socketId != socketId) {
        _subscribing.remove(channel);
        return;
      }
      final data = <String, Object?>{
        'auth': auth.auth,
        'channel': channel,
        if (auth.channelData != null && auth.channelData!.isNotEmpty)
          'channel_data': auth.channelData,
      };
      _send({'event': 'pusher:subscribe', 'data': data});
    } catch (e) {
      _subscribing.remove(channel);
      debugPrint('[realtime] auth $channel failed: $e');
    }
  }

  /// Подписка на событие канала. Обработчик можно снять через [unsubscribe].
  void subscribe(
    String channel,
    String event,
    void Function(dynamic data) handler,
  ) {
    _channels.add(channel);
    final byEvent = _handlers.putIfAbsent(
      channel,
      () => <String, List<void Function(dynamic)>>{},
    );
    final list = byEvent.putIfAbsent(event, () => []);
    if (!list.contains(handler)) list.add(handler);
    if (connected && !_subscribed.contains(channel)) {
      _subscribeNow(channel);
    }
  }

  void unsubscribe(String channel, String event, void Function(dynamic) handler) {
    final byEvent = _handlers[channel];
    if (byEvent == null) return;
    final list = byEvent[event];
    list?.remove(handler);
    if (list != null && list.isEmpty) byEvent.remove(event);
    if (byEvent.isEmpty) {
      _handlers.remove(channel);
      _channels.remove(channel);
      _subscribed.remove(channel);
      _subscribing.remove(channel);
      if (connected) {
        _send({
          'event': 'pusher:unsubscribe',
          'data': {'channel': channel},
        });
      }
    }
  }

  /// Подписка на события беседы. Возвращает функцию отписки.
  VoidCallback watchChat(
    String chatId, {
    required void Function(Map<String, dynamic> data) onMessage,
    void Function()? onReaction,
  }) {
    if (chatId.isEmpty || chatId == '0') return () {};
    final channel = 'private-$chatId';
    void msgHandler(dynamic data) {
      if (data is Map) onMessage(Map<String, dynamic>.from(data));
    }

    void reactionHandler(dynamic data) => onReaction?.call();
    subscribe(channel, _eventMsg, msgHandler);
    if (onReaction != null) subscribe(channel, _eventReaction, reactionHandler);
    return () {
      unsubscribe(channel, _eventMsg, msgHandler);
      if (onReaction != null) {
        unsubscribe(channel, _eventReaction, reactionHandler);
      }
    };
  }

  /// Подписка на новые сообщения во всех беседах пользователя.
  VoidCallback watchInbox(
    String userId,
    void Function(Map<String, dynamic> data) onMessage,
  ) {
    if (userId.isEmpty) return () {};
    final channel = 'private-user-$userId';
    void handler(dynamic data) {
      neoInboxTick.value++;
      if (data is Map) onMessage(Map<String, dynamic>.from(data));
    }

    subscribe(channel, _eventMsg, handler);
    return () => unsubscribe(channel, _eventMsg, handler);
  }
}
