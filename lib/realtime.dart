import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';

import 'api.dart';
import 'notifications.dart';
import 'util.dart';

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
  Timer? _resubTimer;

  /// Резервный опрос бесед: сервер Grustnogram не всегда присылает
  /// Pusher-события о новых сообщениях, поэтому дополнительно проверяем
  /// `/dialogs` и сами поднимаем те же события `msg`, что и Pusher.
  static const Duration _pollInterval = Duration(seconds: 3);
  Timer? _inboxTimer;
  bool _inboxPolling = false;
  bool _inboxInitialized = false;
  bool _foreground = true;
  String? _inboxUserId;
  String _myNickname = '';
  final Map<String, String> _lastMsgIds = {};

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
    _resubTimer?.cancel();
    _resubTimer = null;
    _connecting = false;
    _socketId = null;
    _subscribed.clear();
    _subscribing.clear();
    _channels.clear();
    _handlers.clear();
    _stopInboxPolling();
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
    _resubTimer?.cancel();
    _resubTimer = null;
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
    _resubTimer?.cancel();
    _resubTimer = null;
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
      final channel = '${decoded['channel'] ?? ''}';
      _subscribing.remove(channel);
      _scheduleResubscribe();
      return;
    }
    if (event.startsWith('pusher')) return;
    final channel = '${decoded['channel'] ?? ''}';
    final data = _decodeData(decoded['data']);
    _dispatch(channel, event, data);
  }

  /// Приложение действительно на переднем плане: только в этом состоянии
  /// Dart показывает всплывающие уведомления и отмечает сообщения увиденными.
  /// В фоне этим занимается нативная служба; если Dart успеет получить
  /// Pusher-событие в фоне и пометит его увиденным, системное уведомление
  /// будет потеряно.
  bool get _isForegroundActive {
    if (!_foreground) return false;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return lifecycle == null || lifecycle == AppLifecycleState.resumed;
  }

  /// Передаёт событие подписчикам канала. Для `msg` заодно запоминает
  /// id последнего сообщения, чтобы опрос не показал уведомление дважды,
  /// если Pusher всё-таки доставил событие раньше.
  void _dispatch(String channel, String event, dynamic data) {
    if (event == _eventMsg && data is Map) {
      final map = Map<String, dynamic>.from(data);
      if (_inboxInitialized && _isForegroundActive) {
        final circleId = channel.startsWith('private-user-')
            ? text(map, ['id_circle', 'circle_id', 'chat_id', 'dialog_id'])
            : channel.startsWith('private-')
                ? channel.substring('private-'.length)
                : '';
        final msgId = text(map, ['id']);
        if (circleId.isNotEmpty && msgId.isNotEmpty) {
          _lastMsgIds[circleId] = msgId;
          // Делимся с фоновой службой: это сообщение уже обработано в
          // приложении, системное уведомление о нём не нужно.
          NeoNotify.setSeen({circleId: msgId});
        }
      }
      data = map;
    }
    final handlers = _handlers[channel]?[event];
    if (handlers == null || handlers.isEmpty) return;
    for (final handler in List<void Function(dynamic)>.from(handlers)) {
      try {
        handler(data);
      } catch (e) {
        debugPrint('[realtime] handler error: $e');
      }
    }
  }

  /// Повторная попытка подписаться на каналы, для которых не прошла
  /// авторизация Pusher (например, из-за кратковременного сбоя сети).
  void _scheduleResubscribe() {
    if (!_enabled) return;
    _resubTimer?.cancel();
    _resubTimer = Timer(const Duration(seconds: 5), () {
      if (!connected) return;
      for (final channel in List<String>.from(_channels)) {
        if (!_subscribed.contains(channel) &&
            !_subscribing.contains(channel)) {
          _subscribeNow(channel);
        }
      }
    });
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
      _scheduleResubscribe();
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
      _stopInboxPollingIfIdle();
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
  ///
  /// Помимо Pusher-канала включает резервный опрос `/dialogs`, потому что
  /// сервер может не присылать события `msg` в Pusher. [myNickname] нужен,
  /// чтобы не показывать уведомление о собственных сообщениях.
  VoidCallback watchInbox(
    String userId,
    void Function(Map<String, dynamic> data) onMessage, {
    String? myNickname,
  }) {
    if (userId.isEmpty) return () {};
    final channel = 'private-user-$userId';
    if (myNickname != null && myNickname.isNotEmpty) {
      _myNickname = myNickname;
    }
    void handler(dynamic data) {
      neoInboxTick.value++;
      if (data is Map) onMessage(Map<String, dynamic>.from(data));
    }

    subscribe(channel, _eventMsg, handler);
    _inboxUserId = userId;
    _ensureInboxPolling();
    return () {
      unsubscribe(channel, _eventMsg, handler);
      _stopInboxPollingIfIdle();
    };
  }

  /// Применяет id последних сообщений, которые уже показала фоновая служба,
  /// чтобы после возврата в приложение не показывать уведомления повторно.
  void mergeSeen(Map<String, String> ids) {
    ids.forEach((circleId, msgId) {
      if (circleId.isNotEmpty && msgId.isNotEmpty) {
        _lastMsgIds[circleId] = msgId;
      }
    });
  }

  /// Сообщает сервису, что приложение на переднем плане. В фоне опрос
  /// бесед останавливается, а при возврате сразу возобновляется.
  void setForeground(bool value) {
    if (_foreground == value) return;
    _foreground = value;
    if (!value) {
      _inboxTimer?.cancel();
      _inboxTimer = null;
    } else {
      _ensureInboxPolling();
    }
  }

  void _ensureInboxPolling() {
    if (_inboxTimer != null || _inboxUserId == null || !_foreground) return;
    _inboxTimer = Timer.periodic(_pollInterval, (_) {
      if (_inboxUserId != null) _pollInbox();
    });
    Timer.run(_pollInbox);
  }

  void _stopInboxPollingIfIdle() {
    final userId = _inboxUserId;
    if (userId != null && _handlers.containsKey('private-user-$userId')) {
      return;
    }
    _stopInboxPolling();
  }

  void _stopInboxPolling() {
    _inboxTimer?.cancel();
    _inboxTimer = null;
    _inboxPolling = false;
    _inboxInitialized = false;
    _inboxUserId = null;
    _myNickname = '';
    _lastMsgIds.clear();
  }

  Future<void> _pollInbox() async {
    final userId = _inboxUserId;
    if (userId == null || _inboxPolling || !_foreground) return;
    // В фоне не опрашиваем сервер; после возврата в приложение следующий
    // тик таймера сразу подхватит новые сообщения.
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
    _inboxPolling = true;
    try {
      final raw = await Api.dialogs(limit: 30, type: 0)
          .timeout(const Duration(seconds: 10));
      if (_inboxUserId != userId) return;
      // Пока шёл запрос, приложение могли свернуть. Не помечаем сообщения
      // увиденными и не шлём события — их подхватит фоновая служба.
      if (!_isForegroundActive) return;
      final wasInitialized = _inboxInitialized;
      final dialogs = raw.whereType<Map>().map(asMap).toList();
      final nextIds = <String, String>{};
      final own = <Map<String, dynamic>>[];
      final incoming = <Map<String, dynamic>>[];
      for (final dialog in dialogs) {
        final circleId = text(dialog, ['id']);
        if (circleId.isEmpty || circleId == '0') continue;
        final last = asMap(dialog['last_message']);
        if (last.isEmpty) continue;
        final msgId = text(last, ['id']);
        if (msgId.isEmpty || msgId == '0') continue;
        nextIds[circleId] = msgId;
        if (!wasInitialized) continue;
        if (_lastMsgIds[circleId] == msgId) continue;
        final lastUser = asMap(last['user']);
        final nick = text(
          last,
          ['nickname'],
          text(lastUser, ['nickname'], text(dialog, ['nickname'])),
        );
        final name = text(last, ['name'], text(lastUser, ['name']));
        final mine = _myNickname.isNotEmpty &&
            nick.toLowerCase() == _myNickname.toLowerCase();
        final payload = <String, dynamic>{
          ...last,
          'id': msgId,
          'id_circle': circleId,
          'my': mine ? 1 : 0,
          'message': text(last, ['message', 'text']),
          'personal': dialog['personal'] ?? 0,
          'dialog_title': text(dialog, ['title']),
          'user': <String, dynamic>{
            ...lastUser,
            'nickname': nick,
            if (name.isNotEmpty) 'name': name,
            if (text(dialog, ['avatar']).isNotEmpty)
              'avatar': text(dialog, ['avatar']),
          },
        };
        if (mine) {
          own.add(payload);
        } else {
          incoming.add(payload);
        }
      }
      var seenChanged = false;
      for (final entry in nextIds.entries) {
        if (_lastMsgIds[entry.key] != entry.value) {
          seenChanged = true;
          break;
        }
      }
      _lastMsgIds.addAll(nextIds);
      if (seenChanged) NeoNotify.setSeen(Map<String, String>.from(nextIds));
      _inboxInitialized = true;
      if (!wasInitialized) return;
      for (final payload in own) {
        _dispatch(
          'private-${text(payload, ['id_circle'])}',
          _eventMsg,
          payload,
        );
      }
      for (final payload in incoming) {
        final circleId = text(payload, ['id_circle']);
        _dispatch('private-$circleId', _eventMsg, payload);
        _dispatch('private-user-$userId', _eventMsg, payload);
      }
    } catch (e) {
      debugPrint('[realtime] inbox poll failed: $e');
    } finally {
      _inboxPolling = false;
    }
  }
}
