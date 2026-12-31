import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../api.dart';
import '../local_store.dart';
import '../notifications.dart';
import '../outbox.dart';
import '../realtime.dart';
import '../settings.dart';
import '../stickers.dart';
import '../util.dart';
import '../vk_stickers.dart';
import '../vk_video.dart';
import '../widgets/audio_message.dart';
import '../widgets/image_viewer.dart';
import '../widgets/linkified_text.dart';
import '../widgets/app_spinner.dart';
import '../widgets/app_text_scale.dart';
import '../widgets/post_card.dart';
import '../widgets/reaction_image.dart';
import '../widgets/video_view.dart';
import '../widgets/vk_sticker_sheet.dart';
import 'profile_screen.dart';
import 'secrets_screen.dart';

/// Переписка: личный чат или сообщения кружка (msg.grustnogram.ru).
/// Для нового личного чата circleId = 0 и передаётся recipientId.
class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.circleId,
    required this.title,
    this.recipientId,
    this.peerNickname,
    this.peerName,
    this.peerAvatar,
    this.circleChat = false,
    this.onlineLabel,
    this.onOpenCircle,
    this.initialAttachment,
  });

  final Object circleId;
  final Object? recipientId;
  final String title;

  /// Вложение, прикреплённое к будущему сообщению (например, публикация
  /// или секрет, которыми поделились через «Поделиться»).
  final Map<String, Object?>? initialAttachment;

  /// Данные собеседника для личного чата: аватар в шапке и переход
  /// в профиль по нажатию на него.
  final String? peerNickname;
  final String? peerName;
  final String? peerAvatar;

  /// Это чат кружка, а не личная переписка: в шапке можно показать
  /// «N онлайн» и открыть карточку беседы с редактированием.
  final bool circleChat;
  final String? onlineLabel;
  final VoidCallback? onOpenCircle;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  /// Сервер загрузки (`cors_sound.php`) принимает файлы не больше
  /// 20 000 000 байт; более крупные отклоняет с «Too big file, dude».
  static const int _maxVideoBytes = 20000000;
  static const int _maxPhotos = 10;

  final input = TextEditingController();
  final scroll = ScrollController();
  final _searchInput = TextEditingController();
  final Map<String, GlobalKey> _messageKeys = {};
  Timer? timer;

  late Object _circleId;
  Object? _recipientId;

  List<Map<String, dynamic>> items = [];
  List<Map<String, dynamic>> reactions = [];
  Map<String, dynamic>? replyTo;
  final List<Map<String, Object?>> pendingImages = [];
  Map<String, Object?>? pendingVideo;
  Map<String, Object?>? _pendingShare;

  String? myId;
  String? error;
  bool loading = true;
  bool sending = false;
  bool uploading = false;
  String _uploadLabel = '';
  double _uploadProgress = 0;
  DateTime _lastProgressAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool loadingMore = false;
  bool loadingReactions = false;
  bool loadedOlder = false;
  bool hasMore = false;
  bool showStickers = false;
  bool loadingInfo = false;
  String? sendingSticker;
  String? _onlineLabel;
  List<int> _suggestions = [];
  List<int> _recentSiteIds = [];
  Map<String, int> _vkStickerUrls = {};
  String _lastSuggestedText = '';

  AudioRecorder? _recorder;
  Timer? _recordTimer;
  bool recording = false;
  bool sendingVoice = false;
  Duration _recordDuration = Duration.zero;
  String? _recordPath;

  // Прокрутка: кнопка «вниз» и разделитель «Новые сообщения».
  bool _showDown = false;
  int _unseen = 0;
  String? _newDividerId;

  // Поиск по чату.
  bool _searchMode = false;
  List<String> _searchHits = [];
  int _searchIndex = -1;
  String? _searchHitId;

  // Черновик и realtime.
  Timer? _draftTimer;
  Timer? _realtimeRefresh;
  VoidCallback? _realtimeUnsub;
  String? _watchedChatId;
  bool _offline = false;

  @override
  void initState() {
    super.initState();
    _circleId = widget.circleId;
    _recipientId = widget.recipientId;
    _onlineLabel = widget.onlineLabel;
    final initialAttachment = widget.initialAttachment;
    if (initialAttachment != null) {
      _pendingShare = Map<String, Object?>.from(initialAttachment);
    }
    // Чат открыт — убираем его системное уведомление, если оно висело.
    NeoNotify.cancelChat(_circleId.toString());
    input.addListener(_onInputChanged);
    scroll.addListener(_onScroll);
    neoOutboxCount.addListener(_onOutboxChanged);
    _loadStickerState();
    _loadMe();
    // Список реакций нужен сразу: сообщения могут прийти с реакциями,
    // для которых сервер отдаёт только id, а картинку надо взять отсюда.
    _loadReactions();
    _restoreDraft();
    _loadFirst();
    if (widget.circleChat) _loadCircleInfo();
    _bindRealtime();
    // Автообновление раз в 10 секунд, пока открыт чат (запасной вариант,
    // если realtime-канал недоступен).
    timer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (mounted && !sending && !_isZero(_circleId)) {
        _refresh(silent: true);
      }
    });
    Timer.run(() {
      if (!mounted) return;
      Outbox.flush().then((sent) {
        if (sent > 0 && mounted) _refresh(silent: true);
      });
      Outbox.refreshCount();
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    _recordTimer?.cancel();
    _draftTimer?.cancel();
    _realtimeRefresh?.cancel();
    _unbindRealtime();
    if (neoActiveChatId.value == _circleId.toString()) {
      neoActiveChatId.value = null;
    }
    neoOutboxCount.removeListener(_onOutboxChanged);
    _saveDraft();
    final recorder = _recorder;
    _recorder = null;
    if (recorder != null) {
      if (recording) {
        recorder.cancel().whenComplete(recorder.dispose);
      } else {
        recorder.dispose();
      }
    }
    input.removeListener(_onInputChanged);
    input.dispose();
    _searchInput.dispose();
    scroll.removeListener(_onScroll);
    scroll.dispose();
    super.dispose();
  }

  // ---------- черновики ----------

  String get _draftKey {
    if (!_isZero(_circleId)) return 'draft_c_$_circleId';
    final rid = _recipientId;
    if (rid != null && rid.toString().isNotEmpty) return 'draft_u_$rid';
    return '';
  }

  Future<void> _restoreDraft() async {
    final key = _draftKey;
    if (key.isEmpty) return;
    final saved = await LocalStore.read(key);
    if (!mounted || saved is! Map) return;
    final value = saved['text'];
    if (value is! String || value.isEmpty) return;
    // Не затираем то, что пользователь уже успел напечатать.
    if (input.text.isNotEmpty) return;
    input.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
  }

  void _scheduleDraftSave() {
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 500), _saveDraft);
  }

  void _saveDraft() {
    final key = _draftKey;
    if (key.isEmpty) return;
    final value = input.text;
    if (value.trim().isEmpty) {
      LocalStore.remove(key);
    } else {
      LocalStore.write(
          key, {'text': value, 'ts': DateTime.now().millisecondsSinceEpoch});
    }
  }

  // ---------- realtime ----------

  void _bindRealtime() {
    if (_isZero(_circleId)) return;
    final id = _circleId.toString();
    if (_watchedChatId == id) return;
    _unbindRealtime();
    _watchedChatId = id;
    neoActiveChatId.value = id;
    _realtimeUnsub = Realtime.instance.watchChat(
      id,
      onMessage: (_) => _onRealtimeEvent(),
      onReaction: () => _onRealtimeEvent(),
    );
    Realtime.instance.start();
  }

  void _unbindRealtime() {
    _realtimeUnsub?.call();
    _realtimeUnsub = null;
    _watchedChatId = null;
  }

  void _onRealtimeEvent() {
    if (!mounted) return;
    _realtimeRefresh?.cancel();
    _realtimeRefresh = Timer(const Duration(milliseconds: 250), () {
      if (mounted && !_isZero(_circleId)) _refresh(silent: true);
    });
  }

  void _onOutboxChanged() {
    if (!mounted) return;
    final before = _lastOutboxCount;
    _lastOutboxCount = neoOutboxCount.value;
    if (before > 0 && neoOutboxCount.value < before) {
      _refresh(silent: true);
    } else {
      setState(() {});
    }
  }

  int _lastOutboxCount = 0;

  // ---------- прокрутка ----------

  bool get _atBottom {
    if (!scroll.hasClients) return true;
    final pos = scroll.position;
    return pos.pixels >= pos.maxScrollExtent - 140;
  }

  void _onScroll() {
    if (!scroll.hasClients) return;
    final bottom = _atBottom;
    if (bottom) {
      if (_showDown || _unseen > 0 || _newDividerId != null) {
        setState(() {
          _showDown = false;
          _unseen = 0;
          _newDividerId = null;
        });
      }
    } else if (!_showDown) {
      setState(() => _showDown = true);
    }
  }

  Future<void> _loadStickerState() async {
    final recent = await recentStickers();
    final urls = await loadVkStickerUrls();
    if (!mounted) return;
    setState(() {
      _recentSiteIds = recent
          .where((item) => item.kind == StickerKind.site)
          .map((item) => item.id)
          .toList();
      _vkStickerUrls = urls;
    });
  }

  void _onInputChanged() {
    _scheduleDraftSave();
    final value = input.text;
    if (value == _lastSuggestedText) return;
    _lastSuggestedText = value;
    final next = suggestStickerIds(value);
    var same = next.length == _suggestions.length;
    if (same) {
      for (var i = 0; i < next.length; i++) {
        if (next[i] != _suggestions[i]) {
          same = false;
          break;
        }
      }
    }
    if (!same && mounted) setState(() => _suggestions = next);
  }

  bool _isZero(Object? v) =>
      v == null ||
      v == 0 ||
      v.toString().trim() == '0' ||
      v.toString().trim() == '';

  Future<void> _loadMe() async {
    try {
      final u = await Api.me();
      myId = pick(u, ['id', 'user_id'])?.toString();
      if (mounted) setState(() {});
    } catch (_) {
      // Без своего id опираемся на поле my у сообщений.
    }
  }

  Future<void> _loadCircleInfo() async {
    if (!widget.circleChat || _isZero(_circleId) || loadingInfo) return;
    loadingInfo = true;
    try {
      final c = await Api.circle(_circleId);
      if (!mounted) return;
      if (pick(c, ['online', 'online_count', 'users_online']) != null) {
        final n = onlineCount(c);
        setState(() => _onlineLabel = n > 0 ? '$n онлайн' : null);
      }
    } catch (_) {
      // Карточка недоступна — оставляем подпись из списка бесед.
    } finally {
      loadingInfo = false;
    }
  }

  String _idOf(Map<String, dynamic> m) => text(m, ['id']);

  List<Map<String, dynamic>> _normalize(List<dynamic> raw) {
    final list = raw.whereType<Map>().map(asMap).toList();
    final nums = list.map((m) => int.tryParse(_idOf(m))).toList();
    if (nums.isNotEmpty && !nums.contains(null)) {
      list.sort((a, b) => int.parse(_idOf(a)).compareTo(int.parse(_idOf(b))));
      return list;
    }
    // Сервер отдаёт новые сообщения первыми — разворачиваем.
    return list.reversed.toList();
  }

  void _sortItems() {
    final nums = items.map((m) => int.tryParse(_idOf(m))).toList();
    if (nums.isNotEmpty && !nums.contains(null)) {
      items.sort((a, b) => int.parse(_idOf(a)).compareTo(int.parse(_idOf(b))));
    }
  }

  /// Сравнивает сообщения целиком (текст, реакции, правки, вложения), чтобы
  /// обновлять список и при неизменном наборе id.
  bool _sameMessage(Map<String, dynamic> a, Map<String, dynamic> b) {
    if (identical(a, b)) return true;
    if (_idOf(a) != _idOf(b)) return false;
    try {
      return jsonEncode(a) == jsonEncode(b);
    } catch (_) {
      return false;
    }
  }

  bool _sameMessageList(
      List<Map<String, dynamic>> a, List<Map<String, dynamic>> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_sameMessage(a[i], b[i])) return false;
    }
    return true;
  }

  Future<void> _loadFirst() async {
    if (mounted) {
      setState(() {
        loading = true;
        error = null;
      });
    }
    if (_isZero(_circleId)) {
      if (mounted) setState(() => loading = false);
      return;
    }
    try {
      final raw = await Api.circleMessages(_circleId, limit: 50);
      if (!mounted) return;
      final list = _normalize(raw);
      setState(() {
        items = list;
        loadedOlder = false;
        hasMore = list.length >= 50;
        _offline = false;
        error = null;
      });
      LocalStore.saveChat(_circleId, list);
      _markRead();
      _toBottom();
      _bindRealtime();
    } catch (e) {
      if (!mounted) return;
      // Нет сети — показываем сохранённую переписку, если она есть.
      if (isNetworkError(e)) {
        final cached = await LocalStore.readChat(_circleId);
        if (!mounted) return;
        if (cached.isNotEmpty) {
          setState(() {
            items = _normalize(cached);
            loading = false;
            _offline = true;
            error = null;
          });
          _toBottom();
          return;
        }
      }
      setState(() => error = cleanError(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _refresh({bool silent = false}) async {
    if (_isZero(_circleId)) return;
    if (widget.circleChat) _loadCircleInfo();
    try {
      final raw = await Api.circleMessages(_circleId, limit: 50);
      if (!mounted) return;
      final list = _normalize(raw);
      final known = items.map(_idOf).toSet();
      final fresh = list
          .where((m) =>
              _idOf(m).isNotEmpty && !known.contains(_idOf(m)) && !_isMine(m))
          .toList();
      final freshIds = list.map(_idOf).toSet();
      final hasNew = freshIds.any((id) => !known.contains(id));
      final atBottom = _atBottom;
      if (!loadedOlder) {
        // Сравниваем полностью: реакции, правки и текст могли измениться
        // без изменения количества и крайних id сообщений.
        final changed = !_sameMessageList(items, list);
        if (changed) {
          // Сообщения, пришедшие в уже открытую переписку, показываем
          // разделителем «Новые сообщения», если пользователь не внизу.
          final divider = (!atBottom && fresh.isNotEmpty)
              ? (_newDividerId ?? _idOf(fresh.first))
              : _newDividerId;
          setState(() {
            items = list;
            _offline = false;
            if (!atBottom && fresh.isNotEmpty) {
              _unseen += fresh.length;
              _newDividerId = divider;
              _showDown = true;
            }
          });
        }
      } else if (list.isNotEmpty) {
        // Догружена история: обновляем известные сообщения по id (реакции,
        // правки, текст), не теряя старые сообщения вне последней страницы.
        final byId = <String, Map<String, dynamic>>{
          for (final m in items) _idOf(m): m,
        };
        var changed = false;
        for (final m in list) {
          final id = _idOf(m);
          final prev = byId[id];
          if (prev == null || !_sameMessage(prev, m)) {
            byId[id] = m;
            changed = true;
          }
        }
        if (changed) {
          final merged = byId.values.toList();
          setState(() {
            items = merged;
            _offline = false;
            _sortItems();
            if (!atBottom && fresh.isNotEmpty) {
              _unseen += fresh.length;
              _newDividerId ??= _idOf(fresh.first);
              _showDown = true;
            }
          });
        }
      } else if (_offline) {
        setState(() => _offline = false);
      }
      // Обновляем офлайн-копию переписки.
      if (items.isNotEmpty) LocalStore.saveChat(_circleId, items);
      if (hasNew && mounted) {
        if (atBottom) {
          _markRead();
          _toBottom();
        } else if (_unseen > 0 &&
            neoActiveChatId.value == _circleId.toString()) {
          // Чат открыт, но пользователь листает историю — счётчик новых
          // сообщений показывается на кнопке «вниз», а не сбрасывается.
        }
      }
      // Если в очереди есть сообщения и сеть появилась — отправляем.
      Outbox.flush().ignore();
      if (error != null && mounted) setState(() => error = null);
    } catch (e) {
      if (mounted) {
        if (!silent && items.isEmpty) setState(() => error = cleanError(e));
        if (isNetworkError(e) && items.isNotEmpty && !_offline) {
          setState(() => _offline = true);
        }
      }
    }
  }

  Future<void> _loadMore() async {
    if (loadingMore || !hasMore || _isZero(_circleId) || items.isEmpty) return;
    setState(() => loadingMore = true);
    try {
      final oldest = items.first;
      final raw = await Api.circleMessages(
        _circleId,
        limit: 30,
        lastMsgId: _idOf(oldest),
      );
      final list = _normalize(raw);
      final known = items.map(_idOf).toSet();
      final older = list.where((m) => !known.contains(_idOf(m))).toList();
      if (!mounted) return;
      setState(() {
        items = [...older, ...items];
        _sortItems();
        loadedOlder = true;
        if (older.isEmpty || list.length < 30) hasMore = false;
      });
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    } finally {
      if (mounted) setState(() => loadingMore = false);
    }
  }

  Future<void> _markRead() async {
    if (_isZero(_circleId)) return;
    try {
      await Api.setRead(_circleId);
    } catch (_) {
      // Отметка о прочтении не влияет на переписку.
    }
  }

  void _toBottom({bool animated = false}) {
    if (_unseen > 0 || _newDividerId != null || _showDown) {
      setState(() {
        _unseen = 0;
        _newDividerId = null;
        _showDown = false;
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (scroll.hasClients) {
        if (animated) {
          scroll.animateTo(
            scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
          );
        } else {
          scroll.jumpTo(scroll.position.maxScrollExtent);
        }
      }
      Future.delayed(const Duration(milliseconds: 120), () {
        if (mounted && scroll.hasClients) {
          if (animated) {
            scroll.animateTo(
              scroll.position.maxScrollExtent,
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut,
            );
          } else {
            scroll.jumpTo(scroll.position.maxScrollExtent);
          }
        }
      });
    });
  }

  Future<void> _loadReactions() async {
    if (reactions.isNotEmpty || loadingReactions) return;
    setState(() => loadingReactions = true);
    try {
      final raw = await Api.reactions();
      if (mounted) {
        setState(() => reactions = raw.whereType<Map>().map(asMap).toList());
      }
    } catch (_) {
      // Стикеры недоступны — не блокируем чат.
    } finally {
      if (mounted) setState(() => loadingReactions = false);
    }
  }

  Future<void> _toggleStickers() async {
    final next = !showStickers;
    setState(() => showStickers = next);
    if (next) await _loadReactions();
  }

  void _onUploadProgress(int sent, int total) {
    if (!mounted || total <= 0) return;
    final now = DateTime.now();
    if (sent < total && now.difference(_lastProgressAt).inMilliseconds < 120) {
      return;
    }
    _lastProgressAt = now;
    setState(() => _uploadProgress = (sent / total).clamp(0.0, 1.0));
  }

  Future<void> _pickImage() async {
    if (uploading ||
        sending ||
        sendingSticker != null ||
        recording ||
        sendingVoice) {
      return;
    }
    final remaining = _maxPhotos - pendingImages.length;
    if (remaining <= 0) {
      snack(
          context, 'К сообщению можно прикрепить не больше $_maxPhotos фото.');
      return;
    }
    try {
      final photos = await ImagePicker().pickMultiImage(
        imageQuality: 85,
        limit: remaining,
      );
      if (photos.isEmpty || !mounted) return;
      final selected = photos.take(remaining).toList();
      setState(() {
        uploading = true;
        _uploadLabel = selected.length > 1
            ? 'Загрузка фото 1 из ${selected.length}'
            : 'Загрузка фото';
        _uploadProgress = 0;
      });
      var failed = 0;
      String? lastError;
      for (var i = 0; i < selected.length; i++) {
        if (!mounted) return;
        setState(() {
          _uploadLabel = selected.length > 1
              ? 'Загрузка фото ${i + 1} из ${selected.length}'
              : 'Загрузка фото';
          _uploadProgress = 0;
        });
        final photo = selected[i];
        try {
          final data = await Api.uploadMessagePhoto(
            photo,
            onProgress: _onUploadProgress,
          );
          final url = text(data, ['url']);
          if (url.isEmpty) {
            failed++;
            continue;
          }
          if (!mounted) return;
          setState(() {
            pendingImages.add({
              'type': 'img',
              'url': url,
              'h': data['h'],
              'w': data['w'],
            });
          });
        } catch (e) {
          failed++;
          lastError = cleanError(e);
        }
      }
      if (failed > 0 && mounted) {
        snack(
          context,
          failed == selected.length
              ? 'Не удалось загрузить фото: ${lastError ?? 'неизвестная ошибка'}'
              : 'Не загружено фото: $failed'
                  '${lastError == null ? '' : ' ($lastError)'}',
        );
      }
    } catch (e) {
      if (mounted)
        snack(context, 'Не удалось загрузить фото: ${cleanError(e)}');
    } finally {
      if (mounted) {
        setState(() {
          uploading = false;
          _uploadLabel = '';
          _uploadProgress = 0;
        });
      }
    }
  }

  String _videoSizeLabel(Object? raw) {
    final size = raw is num ? raw.toInt() : int.tryParse('$raw');
    if (size == null || size <= 0) return '';
    // Десятичные мегабайты — как в ограничении сервера (20 000 000 байт).
    if (size >= 1000 * 1000) {
      return '${(size / 1000000).toStringAsFixed(1)} МБ';
    }
    return '${(size / 1024).ceil()} КБ';
  }

  Future<void> _chooseVideoSource() async {
    if (uploading ||
        sending ||
        sendingSticker != null ||
        recording ||
        sendingVoice) {
      return;
    }
    if (pendingVideo != null) {
      snack(context, 'Видео уже прикреплено. Отправьте его или уберите.');
      return;
    }
    FocusScope.of(context).unfocus();
    final source = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: panel,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.videocam_outlined),
                title: const Text('Снять видео'),
                subtitle: const Text(
                  'Камера · до 60 секунд',
                  style: TextStyle(color: muted, fontSize: 12),
                ),
                onTap: () => Navigator.pop(sheetContext, 'camera'),
              ),
              ListTile(
                leading: const Icon(Icons.video_library_outlined),
                title: const Text('Выбрать из галереи'),
                subtitle: const Text(
                  'Готовый ролик до 20 МБ',
                  style: TextStyle(color: muted, fontSize: 12),
                ),
                onTap: () => Navigator.pop(sheetContext, 'gallery'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || source == null) return;
    await _pickVideo(fromCamera: source == 'camera');
  }

  Future<void> _pickVideo({bool fromCamera = false}) async {
    if (uploading ||
        sending ||
        sendingSticker != null ||
        recording ||
        sendingVoice) {
      return;
    }
    try {
      final picker = ImagePicker();
      final video = fromCamera
          ? await picker.pickVideo(
              source: ImageSource.camera,
              maxDuration: const Duration(seconds: 60),
            )
          : await picker.pickVideo(source: ImageSource.gallery);
      if (video == null || !mounted) return;
      final length = await video.length();
      if (length <= 0) {
        if (mounted) snack(context, 'Не удалось прочитать видео.');
        return;
      }
      if (length > _maxVideoBytes) {
        if (mounted) {
          snack(
            context,
            'Видео слишком большое (${_videoSizeLabel(length)}, максимум 20 МБ). '
            'Запишите ролик короче или выберите видео меньшего размера.',
          );
        }
        return;
      }
      setState(() {
        uploading = true;
        _uploadLabel = 'Загрузка видео';
        _uploadProgress = 0;
      });
      final bytes = await video.readAsBytes();
      final name = video.name.trim().isEmpty ? 'video.mp4' : video.name.trim();
      final data = await Api.uploadMessageVideo(
        bytes,
        filename: name,
        onProgress: _onUploadProgress,
      );
      final url = text(data, ['url']);
      if (!mounted) return;
      if (url.isEmpty) {
        snack(context, 'Сервис загрузки не вернул ссылку на видео.');
      } else {
        setState(() {
          pendingVideo = {
            'url': url,
            'name': name,
            'size': length,
          };
        });
      }
    } catch (e) {
      if (mounted) {
        snack(context, 'Не удалось загрузить видео: ${cleanError(e)}');
      }
    } finally {
      if (mounted) {
        setState(() {
          uploading = false;
          _uploadLabel = '';
          _uploadProgress = 0;
        });
      }
    }
  }

  Future<void> _startRecording() async {
    if (recording ||
        sendingVoice ||
        sending ||
        uploading ||
        sendingSticker != null) {
      return;
    }
    if (pendingImages.isNotEmpty ||
        pendingVideo != null ||
        _pendingShare != null) {
      snack(context, 'Сначала отправьте вложение или уберите его.');
      return;
    }
    FocusScope.of(context).unfocus();
    try {
      final recorder = _recorder ??= AudioRecorder();
      if (!await recorder.hasPermission()) {
        if (mounted) {
          snack(context, 'Нужно разрешение на использование микрофона.');
        }
        return;
      }
      final dir = await getTemporaryDirectory();
      final path =
          '${dir.path}/neo_voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
      await recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 64000,
          sampleRate: 44100,
          numChannels: 1,
        ),
        path: path,
      );
      if (!mounted) {
        await recorder.cancel();
        return;
      }
      setState(() {
        recording = true;
        _recordDuration = Duration.zero;
        _recordPath = path;
        showStickers = false;
      });
      _recordTimer?.cancel();
      _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted || !recording) return;
        final next = _recordDuration + const Duration(seconds: 1);
        setState(() => _recordDuration = next);
        if (next >= const Duration(minutes: 2)) {
          _finishRecording();
        }
      });
    } catch (e) {
      await _resetRecording();
      if (mounted) snack(context, 'Не удалось начать запись: ${cleanError(e)}');
    }
  }

  Future<void> _resetRecording() async {
    _recordTimer?.cancel();
    _recordTimer = null;
    final recorder = _recorder;
    try {
      if (recorder != null && await recorder.isRecording()) {
        await recorder.cancel();
      }
    } catch (_) {}
    final path = _recordPath;
    _recordPath = null;
    if (path != null) {
      try {
        final file = File(path);
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
    if (mounted) {
      setState(() {
        recording = false;
        _recordDuration = Duration.zero;
      });
    }
  }

  Future<void> _cancelRecording() async {
    if (!recording) return;
    await _resetRecording();
  }

  Future<void> _finishRecording() async {
    if (!recording || sendingVoice) return;
    _recordTimer?.cancel();
    _recordTimer = null;
    final expectedPath = _recordPath;
    final recorder = _recorder;
    setState(() {
      recording = false;
      sendingVoice = true;
    });
    String? path;
    try {
      path = await recorder?.stop();
    } catch (_) {
      path = expectedPath;
    }
    path ??= expectedPath;
    if (!mounted) return;
    try {
      if (path == null || path.isEmpty) {
        throw ApiException('Запись не сохранилась.');
      }
      final file = File(path);
      if (!await file.exists()) {
        throw ApiException('Файл записи не найден.');
      }
      final bytes = await file.readAsBytes();
      if (bytes.length < 800) {
        throw ApiException('Запись слишком короткая.');
      }
      final data = await Api.uploadMessageAudio(bytes, filename: 'voice.m4a');
      final url = text(data, ['url']);
      if (url.isEmpty) {
        throw ApiException(
          'Сервис загрузки не вернул ссылку на голосовое.',
        );
      }
      final body = input.text.trim();
      final replyTarget = replyTo == null ? 0 : text(replyTo!, ['id'], '0');
      // Сервер чата сохраняет только вложения img/post/secret/reaction,
      // а type=audio молча отбрасывает (возвращает attachments: []).
      // Поэтому голосовое отправляем ссылкой в тексте: приложение узнаёт
      // аудио-ссылку (метка #voice гарантирует подпись «Голосовое
      // сообщение»), скрывает её из текста и рисует плеер в пузыре.
      final link = url.contains('#voice') ? url : '$url#voice';
      final voiceBody = body.isEmpty ? link : '$body\n$link';
      await _dispatch(voiceBody, [], replyTo: replyTarget);
      if (!mounted) return;
      input.clear();
      setState(() {
        replyTo = null;
        pendingImages.clear();
        showStickers = false;
      });
    } catch (e) {
      if (mounted) {
        snack(context, 'Не удалось отправить голосовое: ${cleanError(e)}');
      }
    } finally {
      try {
        final file = File(path ?? '');
        if (path != null && path.isNotEmpty && await file.exists()) {
          await file.delete();
        }
      } catch (_) {}
      if (mounted) {
        setState(() {
          sendingVoice = false;
          _recordDuration = Duration.zero;
          _recordPath = null;
        });
      }
    }
  }

  Future<void> _dispatch(
    String body,
    List<Map<String, Object?>> attachments, {
    Object replyTo = 0,
  }) async {
    final wasNew = _isZero(_circleId);
    final oldDraftKey = _draftKey;
    final target = _circleId;
    final recipient = _recipientId;
    final result = await Api.sendMessage(
      target,
      body,
      replyTo: replyTo,
      recipientId: recipient,
      attachments: attachments,
    );
    if (!mounted) return;
    if (wasNew) {
      final fresh = pick(result, ['id_circle']) ??
          pick(asMap(result['data']), ['id_circle']);
      if (fresh != null && !_isZero(fresh)) {
        final oldId = _circleId.toString();
        setState(() {
          _circleId = fresh;
          _recipientId = null;
          error = null;
        });
        if (oldDraftKey.isNotEmpty) LocalStore.remove(oldDraftKey);
        if (neoActiveChatId.value == oldId) {
          neoActiveChatId.value = fresh.toString();
        }
        NeoNotify.cancelChat(fresh.toString());
      }
    }
    _bindRealtime();
    if (!_isZero(_circleId)) {
      await _refresh(silent: true);
      if (items.isEmpty) await _loadFirst();
      _toBottom();
    }
  }

  Future<void> _send() async {
    if (sending ||
        uploading ||
        sendingSticker != null ||
        recording ||
        sendingVoice) {
      return;
    }
    final typed = input.text.trim();
    var body = typed;
    final video = pendingVideo;
    if (video != null) {
      final url = text(video, ['url']);
      if (url.isNotEmpty) {
        // Сервер не хранит видео во вложениях — отправляем ссылку текстом
        // с пометкой #video, как голосовые (#voice). Чат Neo распознаёт
        // такую ссылку и показывает видеоплеер прямо в пузыре.
        final link = url.contains('#video') ? url : '$url#video';
        body = typed.isEmpty ? link : '$typed\n$link';
      }
    }
    final attachments =
        pendingImages.map((img) => Map<String, Object?>.from(img)).toList();
    final shared = _pendingShare;
    if (shared != null) {
      attachments.add(Map<String, Object?>.from(shared));
    }
    if (body.isEmpty && attachments.isEmpty) return;
    final replyTarget = replyTo == null ? 0 : text(replyTo!, ['id'], '0');
    setState(() => sending = true);
    try {
      await _dispatch(body, attachments, replyTo: replyTarget);
      input.clear();
      if (mounted) {
        setState(() {
          replyTo = null;
          pendingImages.clear();
          pendingVideo = null;
          _pendingShare = null;
          showStickers = false;
        });
      }
    } catch (e) {
      if (mounted && isNetworkError(e)) {
        // Сети нет — сохраняем сообщение в очередь отправки.
        final target = _circleId;
        final recipient = _recipientId;
        try {
          await Outbox.enqueue(
            circleId: _isZero(target) ? 0 : target,
            recipientId: recipient,
            body: body,
            replyTo: replyTarget,
            attachments: attachments,
          );
          input.clear();
          if (mounted) {
            setState(() {
              replyTo = null;
              pendingImages.clear();
              pendingVideo = null;
              _pendingShare = null;
              showStickers = false;
            });
            snack(
              context,
              'Нет сети. Сообщение сохранено в очередь — отправим, '
              'когда связь появится.',
            );
          }
        } catch (_) {
          if (mounted) snack(context, cleanError(e));
        }
      } else if (mounted) {
        snack(context, cleanError(e));
      }
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> _sendSticker(Map<String, dynamic> reaction) async {
    final rawId = pick(reaction, ['id', 'reaction_id', 'id_reaction']);
    if (rawId == null || sendingSticker != null) return;
    if (pendingImages.isNotEmpty ||
        pendingVideo != null ||
        _pendingShare != null) {
      snack(context, 'Сначала отправьте вложение или уберите его.');
      return;
    }
    final id = rawId is num ? rawId.toInt() : int.tryParse('$rawId');
    setState(() => sendingSticker = 'site:$rawId');
    try {
      await _dispatch('', [
        {'type': 'reaction', 'id_reaction': rawId},
      ]);
      if (id != null && id > 0) {
        await rememberSticker(StickerRef.site(id));
        if (mounted) {
          _recentSiteIds =
              [id, ..._recentSiteIds.where((x) => x != id)].take(24).toList();
        }
      }
      if (mounted) setState(() => showStickers = false);
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    } finally {
      if (mounted) setState(() => sendingSticker = null);
    }
  }

  Future<void> _sendSiteStickerById(int id) async {
    await _sendSticker({'id': id});
  }

  Future<void> _openVkStickers() async {
    if (sending ||
        uploading ||
        sendingSticker != null ||
        recording ||
        sendingVoice) {
      return;
    }
    FocusScope.of(context).unfocus();
    await _loadReactions();
    if (!mounted) return;
    final id = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      backgroundColor: panel,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => VkStickerSheet(
        siteStickers: reactions,
        onSitePick: _sendSiteStickerById,
      ),
    );
    if (id == null || !mounted) return;
    await _sendVkSticker(id);
  }

  Future<void> _sendSuggestedSticker(int id) =>
      _sendVkSticker(id, withCaption: false);

  Future<void> _sendVkSticker(int id, {bool withCaption = true}) async {
    if (sendingSticker != null || sending || uploading) return;
    if (pendingImages.isNotEmpty ||
        pendingVideo != null ||
        _pendingShare != null) {
      snack(context, 'Сначала отправьте вложение или уберите его.');
      return;
    }
    setState(() => sendingSticker = 'vk:$id');
    try {
      final bytes = await VkStickers.fetchPng(id);
      final data = await Api.uploadMessagePhotoBytes(
        bytes,
        filename: 'vk_sticker_$id.png',
      );
      final url = text(data, ['url']);
      if (url.isEmpty) {
        throw ApiException('Сервис загрузки не вернул ссылку на стикер.');
      }
      final body = withCaption ? input.text.trim() : '';
      final replyTarget = replyTo == null ? 0 : text(replyTo!, ['id'], '0');
      await _dispatch(
          body,
          [
            {
              'type': 'img',
              'url': url,
              'h': data['h'],
              'w': data['w'],
              'vk_sticker_id': '$id',
            },
          ],
          replyTo: replyTarget);
      await rememberSticker(StickerRef.vk(id));
      await rememberVkStickerUrl(url, id);
      if (!mounted) return;
      _vkStickerUrls = {..._vkStickerUrls, url: id};
      input.clear();
      setState(() => replyTo = null);
    } catch (e) {
      if (mounted) {
        snack(context, 'Не удалось отправить стикер VK: ${cleanError(e)}');
      }
    } finally {
      if (mounted) setState(() => sendingSticker = null);
    }
  }

  // ---------- разбор сообщений ----------

  bool _isMine(Map<String, dynamic> m) {
    if (truthy(m['my'])) return true;
    final uid = pick(m, ['user_id']) ??
        pick(asMap(m['user']), ['id', 'user_id']) ??
        pick(asMap(m['author']), ['id', 'user_id']);
    return myId != null && uid != null && uid.toString() == myId;
  }

  String _author(Map<String, dynamic> m) {
    final a = m['author'];
    if (a is String && a.isNotEmpty) return a;
    final am = asMap(a);
    final direct = text(am, ['name', 'nickname']);
    if (direct.isNotEmpty) return direct;
    final user = asMap(m['user']);
    return text(user, ['name', 'nickname'], text(m, ['nickname', 'name']));
  }

  String _authorNick(Map<String, dynamic> m) {
    final a = asMap(m['author']);
    final fromAuthor = pick(a, ['nickname']);
    if (fromAuthor != null) return fromAuthor.toString();
    final user = asMap(m['user']);
    final fromUser = pick(user, ['nickname']);
    if (fromUser != null) return fromUser.toString();
    return text(m, ['nickname']);
  }

  Map<String, dynamic>? _replyOf(Map<String, dynamic> m) {
    final rid = text(m, ['reply_to']);
    if (rid.isNotEmpty && rid != '0') {
      for (final x in items) {
        if (_idOf(x) == rid) return x;
      }
    }
    final inline = asMap(m['reply_msg']);
    if (inline.isNotEmpty &&
        (text(inline, ['message', 'text']).isNotEmpty ||
            text(inline, ['id']).isNotEmpty)) {
      return inline;
    }
    return null;
  }

  void _openProfile(String nick) {
    if (nick.isEmpty) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => PublicProfile(nickname: nick)),
    );
  }

  void _openAuthorProfile(Map<String, dynamic> m) {
    final nick = _authorNick(m);
    if (nick.isEmpty) {
      snack(context, 'Не удалось определить автора сообщения.');
      return;
    }
    _openProfile(nick);
  }

  void _openPeerProfile() {
    final nick = widget.peerNickname;
    if (nick == null || nick.isEmpty) return;
    _openProfile(nick);
  }

  GlobalKey _messageKey(String id) =>
      _messageKeys.putIfAbsent(id, () => GlobalKey());

  Future<void> _jumpToMessage(String id) async {
    if (id.isEmpty || id == '0') return;
    var index = items.indexWhere((m) => _idOf(m) == id);
    var tries = 0;
    while (index < 0 && hasMore && !loadingMore && tries < 6) {
      tries++;
      final before = items.length;
      await _loadMore();
      if (!mounted) return;
      index = items.indexWhere((m) => _idOf(m) == id);
      if (index < 0 && items.length == before) break;
    }
    if (!mounted) return;
    if (index < 0) {
      snack(context, 'Сообщение не найдено среди загруженных.');
      return;
    }
    await _revealMessage(id, index);
  }

  Future<void> _revealMessage(String id, int index) async {
    for (var attempt = 0; attempt < 5; attempt++) {
      final ctx = _messageKeys[id]?.currentContext;
      if (ctx != null) {
        await Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          alignment: 0.35,
        );
        return;
      }
      if (!scroll.hasClients) return;
      final built = <MapEntry<int, double>>[];
      for (final e in _messageKeys.entries) {
        final c = e.value.currentContext;
        if (c == null) continue;
        final i = items.indexWhere((m) => _idOf(m) == e.key);
        if (i < 0) continue;
        final box = c.findRenderObject();
        if (box is! RenderBox || !box.attached) continue;
        final viewport = RenderAbstractViewport.maybeOf(box);
        if (viewport == null) continue;
        built.add(MapEntry(i, viewport.getOffsetToReveal(box, 0.0).offset));
      }
      built.sort((a, b) => a.key.compareTo(b.key));
      final pos = scroll.position;
      double target;
      if (built.length >= 2 && built.last.key > built.first.key) {
        final first = built.first;
        final last = built.last;
        final h = (last.value - first.value) / (last.key - first.key);
        target = first.value + (index - first.key) * h;
      } else if (built.length == 1) {
        final m = built.first;
        target = m.value + (index - m.key) * 60.0;
      } else {
        target = items.length <= 1
            ? 0.0
            : pos.maxScrollExtent * index / (items.length - 1);
      }
      scroll.jumpTo(
          target.clamp(pos.minScrollExtent, pos.maxScrollExtent).toDouble());
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
    }
  }

  // ---------- действия с сообщениями ----------

  Future<void> _showMessageMenu(Map<String, dynamic> m) async {
    final id = _idOf(m);
    if (id.isEmpty) return;
    final mine = _isMine(m);
    final canDelete = truthy(m['canDelete']) || mine;
    final canEdit = truthy(m['canEdit']) ||
        (mine && text(m, ['message', 'text']).isNotEmpty);
    final body = text(m, ['message', 'text']);
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: panel,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.reply_rounded),
                title: const Text('Ответить'),
                onTap: () => Navigator.pop(ctx, 'reply'),
              ),
              if (!mine && _authorNick(m).isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.person_outline_rounded),
                  title: const Text('Профиль автора'),
                  onTap: () => Navigator.pop(ctx, 'profile'),
                ),
              ListTile(
                leading: const Icon(Icons.emoji_emotions_outlined),
                title: const Text('Реакция'),
                onTap: () => Navigator.pop(ctx, 'react'),
              ),
              if (body.isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.copy_rounded),
                  title: const Text('Копировать текст'),
                  onTap: () => Navigator.pop(ctx, 'copy'),
                ),
              if (canEdit)
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('Редактировать'),
                  onTap: () => Navigator.pop(ctx, 'edit'),
                ),
              if (!mine)
                ListTile(
                  leading: const Icon(Icons.flag_outlined),
                  title: const Text('Пожаловаться'),
                  onTap: () => Navigator.pop(ctx, 'complain'),
                ),
              if (canDelete)
                ListTile(
                  leading: const Icon(Icons.delete_outline),
                  title: const Text('Удалить'),
                  onTap: () => Navigator.pop(ctx, 'delete'),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'reply':
        setState(() => replyTo = m);
      case 'profile':
        _openAuthorProfile(m);
      case 'react':
        await _pickReactionForMessage(m);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: body));
        if (mounted) snack(context, 'Текст скопирован.');
      case 'edit':
        await _editMessage(m);
      case 'complain':
        await _complainMessage(m);
      case 'delete':
        await _deleteMessage(m);
    }
  }

  Future<void> _editMessage(Map<String, dynamic> m) async {
    final id = _idOf(m);
    if (id.isEmpty) return;
    final controller =
        TextEditingController(text: text(m, ['message', 'text']));
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: panel,
        title: const Text('Редактировать сообщение'),
        content: TextField(
          controller: controller,
          maxLines: 5,
          minLines: 1,
          maxLength: 2000,
          decoration: dec('Сообщение'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value == null || value.isEmpty || !mounted) return;
    try {
      await Api.editMessage(id, value);
      if (!mounted) return;
      setState(() {
        m['message'] = value;
        m['edited'] = 1;
      });
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    }
  }

  Future<void> _deleteMessage(Map<String, dynamic> m) async {
    final id = _idOf(m);
    if (id.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: panel,
        title: const Text('Удалить сообщение?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await Api.deleteMessage(id);
      if (mounted) {
        setState(() => items.removeWhere((x) => _idOf(x) == id));
      }
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    }
  }

  Future<void> _complainMessage(Map<String, dynamic> m) async {
    final id = _idOf(m);
    if (id.isEmpty) return;
    final type = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: panel,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('Пожаловаться на сообщение',
                    style: TextStyle(fontWeight: FontWeight.w800)),
              ),
              ListTile(
                title: const Text('Спам или реклама'),
                onTap: () => Navigator.pop(ctx, 1),
              ),
              ListTile(
                title: const Text('Оскорбление или травля'),
                onTap: () => Navigator.pop(ctx, 2),
              ),
              ListTile(
                title: const Text('Запрещённый контент'),
                onTap: () => Navigator.pop(ctx, 3),
              ),
            ],
          ),
        ),
      ),
    );
    if (type == null || !mounted) return;
    try {
      await Api.complaintMessage(id, type: type);
      if (mounted) snack(context, 'Жалоба отправлена.');
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    }
  }

  String _reactionIdOf(dynamic raw) {
    final r = asMap(raw);
    return text(r, ['id_reaction', 'reaction_id', 'id']);
  }

  String _reactionUrlById(String id) {
    if (id.isEmpty) return '';
    for (final r in reactions) {
      if (text(r, ['id', 'reaction_id']) == id) return text(r, ['url']);
    }
    return '';
  }

  int _reactionCount(dynamic raw) {
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw.trim()) ?? 0;
    return 0;
  }

  List<Map<String, dynamic>> _reactionsOn(Map<String, dynamic> m) {
    final raw = m['reactions'];
    if (raw is! List) return [];
    final out = <Map<String, dynamic>>[];
    for (final item in raw.whereType<Map>()) {
      final r = asMap(item);
      final rid = _reactionIdOf(r);
      final url = text(r, ['url']);
      final resolved = url.isNotEmpty ? url : _reactionUrlById(rid);
      if (resolved.isEmpty && rid.isEmpty) continue;
      // Как и сайт, не показываем реакции с нулевым счётчиком: сервер
      // может ненадолго оставлять их в списке после снятия.
      final count = _reactionCount(r['count']);
      if (r['count'] != null && count <= 0) continue;
      out.add({
        'id': rid,
        'url': resolved,
        'my': truthy(r['my']),
        'count': r['count'],
      });
    }
    return out;
  }

  bool _hasMyReaction(Map<String, dynamic> m) =>
      _reactionsOn(m).any((r) => truthy(r['my']));

  Future<void> _pickReactionForMessage(Map<String, dynamic> m) async {
    final id = _idOf(m);
    if (id.isEmpty) return;
    await _loadReactions();
    if (!mounted) return;
    final hasMine = _hasMyReaction(m);
    var mineId = '';
    for (final r in _reactionsOn(m)) {
      if (truthy(r['my'])) {
        mineId = text(r, ['id']);
        break;
      }
    }
    final selected = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: panel,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Реакция',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              const SizedBox(height: 10),
              if (reactions.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('Список реакций недоступен.',
                      style: TextStyle(color: muted)),
                )
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: reactions.map((r) {
                    final rid = text(r, ['id', 'reaction_id']);
                    final url = text(r, ['url']);
                    final chosen = mineId.isNotEmpty && mineId == rid;
                    return InkWell(
                      onTap: () => Navigator.pop(ctx, rid),
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        width: 54,
                        height: 54,
                        padding: const EdgeInsets.all(5),
                        decoration: BoxDecoration(
                          color: chosen ? const Color(0xFF243B66) : soft,
                          borderRadius: BorderRadius.circular(12),
                          border: chosen
                              ? Border.all(
                                  color: const Color(0xFF77A5FF),
                                  width: 1.4,
                                )
                              : null,
                        ),
                        child: ReactionImage(
                          url,
                          fallback: const Icon(Icons.emoji_emotions_outlined,
                              color: muted),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              if (hasMine)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: TextButton.icon(
                    onPressed: () => Navigator.pop(ctx, '__clear__'),
                    icon: const Icon(Icons.close_rounded, size: 18),
                    label: const Text('Убрать мою реакцию'),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (selected == null || !mounted) return;
    await _applyReaction(m, selected == '__clear__' ? '' : selected);
  }

  /// Ставит/меняет/снимает реакцию так же, как сайт: сначала снимает
  /// прежнюю свою реакцию, затем отправляет выбранную. Сервер принимает
  /// тело только в JSON, это делает [Api.sendReaction].
  Future<void> _applyReaction(Map<String, dynamic> m, String reactionId) async {
    final id = _idOf(m);
    if (id.isEmpty) return;
    var current = '';
    for (final r in _reactionsOn(m)) {
      if (truthy(r['my'])) {
        current = text(r, ['id']);
        break;
      }
    }
    final hasMine = current.isNotEmpty;
    final clearOnly = reactionId.isEmpty || (hasMine && current == reactionId);
    try {
      if (hasMine) await Api.clearReaction(id);
      if (!clearOnly) await Api.sendReaction(id, reactionId);
      await _refresh(silent: true);
    } catch (e) {
      if (mounted) {
        // Частично применённое состояние (например, старая реакция уже
        // снята) синхронизируем с сервером.
        await _refresh(silent: true);
        if (mounted) snack(context, cleanError(e));
      }
    }
  }

  Future<void> _toggleBadgeReaction(
      Map<String, dynamic> m, Map reaction) async {
    final rid = text(reaction, ['id']);
    if (rid.isEmpty) return;
    await _applyReaction(m, truthy(reaction['my']) ? '' : rid);
  }

  // ---------- интерфейс ----------

  Widget _appBarTitle() {
    final nick = widget.peerNickname ?? '';
    final online = _onlineLabel ?? '';
    if (nick.isEmpty) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.2,
            ),
          ),
          if (online.isNotEmpty)
            Text(
              online,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Color(0xFF4CD964),
                fontSize: 11,
              ),
            ),
        ],
      );
    }
    final label = (widget.peerName ?? widget.title).trim();
    return InkWell(
      onTap: _openPeerProfile,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            avatar(label.isEmpty ? nick : label,
                radius: 17, url: widget.peerAvatar),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label.isEmpty ? widget.title : label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.2,
                    ),
                  ),
                  Text(
                    online.isEmpty ? '@$nick' : '@$nick · $online',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: online.isEmpty ? muted : const Color(0xFF4CD964),
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Перестраиваем переписку при изменении размера шрифта в настройках.
    return ValueListenableBuilder<double>(
      valueListenable: AppSettings.chatFontSize,
      builder: (_, __, ___) => _buildScaffold(context),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    Widget body;
    if (loading && items.isEmpty) {
      body = const AppSpinner();
    } else if (error != null && items.isEmpty) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: muted)),
              const SizedBox(height: 10),
              OutlinedButton(
                onPressed: _loadFirst,
                child: const Text('Повторить'),
              ),
            ],
          ),
        ),
      );
    } else if (items.isEmpty) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _isZero(_circleId)
                ? 'Напишите первое сообщение.'
                : 'Сообщений пока нет.',
            style: const TextStyle(color: muted),
          ),
        ),
      );
    } else {
      final dividerPos = _newDividerId == null
          ? -1
          : items.indexWhere((m) => _idOf(m) == _newDividerId);
      final extra = dividerPos >= 0 ? 1 : 0;
      body = RefreshIndicator(
        onRefresh: () => _refresh(),
        child: ListView.builder(
          controller: scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
          itemCount: items.length + 1 + extra,
          itemBuilder: (_, index) {
            if (index == 0) {
              if (!hasMore) return const SizedBox(height: 4);
              return Center(
                child: TextButton(
                  onPressed: loadingMore ? null : _loadMore,
                  child: Text(loadingMore
                      ? 'Загружаем историю…'
                      : 'Загрузить ещё сообщения'),
                ),
              );
            }
            var pos = index - 1;
            if (dividerPos >= 0) {
              if (pos == dividerPos) return _newMessagesDivider();
              if (pos > dividerPos) pos -= 1;
            }
            final m = items[pos];
            final t = parseTime(m['created_at']);
            final prev =
                pos > 0 ? parseTime(items[pos - 1]['created_at']) : null;
            final previous = pos > 0 ? items[pos - 1] : null;
            final next = pos + 1 < items.length ? items[pos + 1] : null;
            final firstInGroup = previous == null ||
                (dividerPos >= 0 && dividerPos == pos) ||
                !_canGroupMessages(previous, m);
            final lastInGroup = next == null ||
                (dividerPos >= 0 && dividerPos == pos + 1) ||
                !_canGroupMessages(m, next);
            final mid = _idOf(m);
            return KeyedSubtree(
              key: mid.isEmpty ? null : _messageKey(mid),
              child: Column(
                children: [
                  if (t != null && (prev == null || !sameDay(t, prev)))
                    _dayChip(t),
                  _bubble(
                    m,
                    t,
                    firstInGroup: firstInGroup,
                    lastInGroup: lastInGroup,
                  ),
                ],
              ),
            );
          },
        ),
      );
      body = Stack(
        children: [
          Positioned.fill(child: body),
          if (_showDown && items.isNotEmpty)
            Positioned(right: 10, bottom: 8, child: _scrollDownButton()),
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(
        titleSpacing: _searchMode ? 0 : null,
        title: NeoFullTextScale(
          child: _searchMode ? _searchField() : _appBarTitle(),
        ),
        actions: _searchMode
            ? _searchActions()
            : [
                if (!_isZero(_circleId))
                  ValueListenableBuilder<Set<String>>(
                    valueListenable: AppSettings.mutedChats,
                    builder: (context, mutedSet, _) {
                      final chatId = _circleId.toString();
                      final chatMuted = mutedSet.contains(chatId);
                      return IconButton(
                        tooltip: chatMuted
                            ? 'Включить уведомления'
                            : 'Отключить уведомления',
                        onPressed: _toggleChatMuted,
                        icon: Icon(
                          chatMuted
                              ? Icons.notifications_off_outlined
                              : Icons.notifications_none_rounded,
                        ),
                      );
                    },
                  ),
                if (widget.onOpenCircle != null)
                  IconButton(
                    onPressed: widget.onOpenCircle,
                    icon: const Icon(Icons.info_outline_rounded),
                    tooltip: 'О беседе',
                  ),
                IconButton(
                  tooltip: 'Поиск по чату',
                  onPressed: items.isEmpty ? null : _toggleSearch,
                  icon: const Icon(Icons.search_rounded),
                ),
                IconButton(
                  tooltip: 'Обновить',
                  onPressed: () => _refresh(),
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
      ),
      body: Column(
        children: [
          if (_offline) _offlineBanner(),
          Expanded(child: body),
          _outboxBanner(),
          _composer(),
        ],
      ),
    );
  }

  Widget _newMessagesDivider() => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            const Expanded(
              child: Divider(color: Color(0xFF4C8DFF), thickness: 1, height: 1),
            ),
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 10),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: const Color(0xFF1D3A6E),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Text(
                'Новые сообщения',
                style: TextStyle(
                  color: Color(0xFFBBD4FF),
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.3,
                ),
              ),
            ),
            const Expanded(
              child: Divider(color: Color(0xFF4C8DFF), thickness: 1, height: 1),
            ),
          ],
        ),
      );

  Widget _scrollDownButton() => Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: () => _toBottom(animated: true),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xF01B1B1B),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: Colors.white12),
              boxShadow: const [
                BoxShadow(
                  color: Colors.black54,
                  blurRadius: 10,
                  offset: Offset(0, 3),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_unseen > 0) ...[
                  Container(
                    constraints: const BoxConstraints(minWidth: 20),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFF4C8DFF),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      _unseen > 99 ? '99+' : '$_unseen',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                const Icon(Icons.keyboard_arrow_down_rounded,
                    color: Colors.white, size: 22),
              ],
            ),
          ),
        ),
      );

  Widget _offlineBanner() => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        color: const Color(0xFF2A2110),
        child: const Row(
          children: [
            Icon(Icons.cloud_off_rounded, size: 14, color: Color(0xFFFFC266)),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Нет сети — показана сохранённая переписка. Новые сообщения можно отправить, они уйдут автоматически.',
                style: TextStyle(color: Color(0xFFFFD79A), fontSize: 11),
              ),
            ),
          ],
        ),
      );

  Widget _outboxBanner() {
    final count = neoOutboxCount.value;
    if (count <= 0) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 4),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF1B2233),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          const SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(strokeWidth: 1.6),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'В очереди отправки: $count. Отправим при появлении сети.',
              style: const TextStyle(fontSize: 11, color: Color(0xFFBFD3FF)),
            ),
          ),
          TextButton(
            onPressed: () => Outbox.flush(),
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            child: const Text('Отправить', style: TextStyle(fontSize: 11)),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleChatMuted() async {
    final id = _circleId.toString();
    if (id.isEmpty || id == '0') return;
    final wasMuted = AppSettings.isChatMuted(id);
    await AppSettings.setChatMuted(id, !wasMuted);
    if (!mounted) return;
    snack(
      context,
      !wasMuted
          ? 'Уведомления для этого чата отключены.'
          : 'Уведомления для этого чата включены.',
    );
  }

  // ---------- поиск по чату ----------

  void _toggleSearch() {
    setState(() {
      _searchMode = !_searchMode;
      if (!_searchMode) {
        _searchInput.clear();
        _searchHits = [];
        _searchIndex = -1;
        _searchHitId = null;
      }
    });
  }

  void _runSearch(String raw) {
    final query = raw.trim().toLowerCase();
    if (query.isEmpty) {
      setState(() {
        _searchHits = [];
        _searchIndex = -1;
        _searchHitId = null;
      });
      return;
    }
    final hits = <String>[];
    for (final m in items) {
      if (truthy(m['system'])) continue;
      final id = _idOf(m);
      if (id.isEmpty) continue;
      final body = text(m, ['message', 'text']).toLowerCase();
      final preview = _messagePreview(m).toLowerCase();
      if (body.contains(query) || preview.contains(query)) hits.add(id);
    }
    setState(() {
      _searchHits = hits;
      _searchIndex = hits.isEmpty ? -1 : hits.length - 1;
      _searchHitId = hits.isEmpty ? null : hits.last;
    });
    if (hits.isNotEmpty) _jumpToHit();
  }

  Future<void> _jumpToHit() async {
    final index = _searchIndex;
    if (index < 0 || index >= _searchHits.length) return;
    await _jumpToMessage(_searchHits[index]);
  }

  Future<void> _stepSearch(int delta) async {
    final hits = _searchHits;
    if (hits.isEmpty) return;
    final next = (_searchIndex + delta) % hits.length;
    final wrapped = next < 0 ? next + hits.length : next;
    setState(() {
      _searchIndex = wrapped;
      _searchHitId = hits[wrapped];
    });
    await _jumpToHit();
  }

  Widget _searchField() => TextField(
        controller: _searchInput,
        autofocus: true,
        style: const TextStyle(fontSize: 16),
        textInputAction: TextInputAction.search,
        decoration: const InputDecoration(
          hintText: 'Поиск по сообщениям…',
          border: InputBorder.none,
          isDense: true,
          prefixIcon: Icon(Icons.search_rounded, size: 20, color: muted),
          prefixIconConstraints: BoxConstraints(minWidth: 34, minHeight: 34),
        ),
        onChanged: _runSearch,
        onSubmitted: (_) => _stepSearch(-1),
      );

  List<Widget> _searchActions() {
    final total = _searchHits.length;
    final label = total == 0 ? '0' : '${_searchIndex + 1}/$total';
    return [
      Center(
        child: Text(
          label,
          style: const TextStyle(
            color: muted,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      IconButton(
        tooltip: 'Раньше',
        visualDensity: VisualDensity.compact,
        onPressed: total == 0 ? null : () => _stepSearch(-1),
        icon: const Icon(Icons.keyboard_arrow_up_rounded),
      ),
      IconButton(
        tooltip: 'Позже',
        visualDensity: VisualDensity.compact,
        onPressed: total == 0 ? null : () => _stepSearch(1),
        icon: const Icon(Icons.keyboard_arrow_down_rounded),
      ),
      IconButton(
        tooltip: 'Закрыть поиск',
        visualDensity: VisualDensity.compact,
        onPressed: _toggleSearch,
        icon: const Icon(Icons.close_rounded),
      ),
    ];
  }

  Widget _dayChip(DateTime d) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
          ),
          child: Text(
            dayLabel(d),
            style: const TextStyle(
              color: Colors.white54,
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.2,
            ),
          ),
        ),
      );

  Widget _stickerOnlyImage(Map<String, dynamic> a) {
    final type = text(a, ['type']).toLowerCase();
    if (type == 'reaction') {
      final rid = _reactionIdOf(a);
      final url = text(a, ['url']).isNotEmpty
          ? text(a, ['url'])
          : _reactionUrlById(rid);
      return ReactionImage(
        url,
        width: 132,
        height: 132,
        fallback: const Icon(
          Icons.emoji_emotions_outlined,
          color: muted,
          size: 42,
        ),
      );
    }
    final url = mediaUrlOf(a) ?? mediaUrlOf(a['data']) ?? '';
    return GestureDetector(
      onTap: url.isEmpty ? null : () => ImageViewer.open(context, url),
      child: Image.network(
        url,
        width: 148,
        height: 148,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, __, ___) => const SizedBox(
          width: 148,
          height: 148,
          child: Center(
            child: Icon(Icons.broken_image_outlined, color: muted, size: 36),
          ),
        ),
      ),
    );
  }

  bool _sameSender(Map<String, dynamic> a, Map<String, dynamic> b) {
    if (_isMine(a) != _isMine(b)) return false;
    final an = _authorNick(a);
    final bn = _authorNick(b);
    if (an != bn) return false;
    return _author(a) == _author(b);
  }

  bool _canGroupMessages(Map<String, dynamic> a, Map<String, dynamic> b) {
    if (truthy(a['system']) || truthy(b['system'])) return false;
    if (!_sameSender(a, b)) return false;
    final at = parseTime(a['created_at']);
    final bt = parseTime(b['created_at']);
    if (at == null || bt == null) return false;
    return bt.difference(at).abs() <= const Duration(minutes: 5);
  }

  Widget _bubble(
    Map<String, dynamic> m,
    DateTime? when, {
    bool firstInGroup = true,
    bool lastInGroup = true,
  }) {
    final message = text(m, ['message', 'text']);
    if (truthy(m['system'])) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 24),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.055),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white54,
                fontSize: 11.5,
                height: 1.35,
              ),
            ),
          ),
        ),
      );
    }
    final mine = _isMine(m);
    final author = _author(m);
    final nick = _authorNick(m);
    final reply = _replyOf(m);
    final attachments = attachmentMaps(m['attachments']);
    final reactionsOn = _reactionsOn(m);
    final videoLinks = extractPlayableVideoLinks(message);
    final audioLinks = extractUrls(message)
        .where((url) => isAudioLink(url) && !videoLinks.contains(url))
        .toList();
    final shownMessage = videoLinks.isEmpty && audioLinks.isEmpty
        ? message
        : stripLinks(message, [...videoLinks, ...audioLinks]);
    final fg = mine ? Colors.white : const Color(0xFFF2F3F7);
    final subtle = mine ? Colors.white70 : Colors.white38;
    final peerAvatar = avatarUrl(m);
    final hasAuthor =
        author.isNotEmpty || nick.isNotEmpty || peerAvatar != null;

    // Стикер без подписи и цитаты показываем как стикер: без пузыря,
    // на прозрачном фоне, крупно.
    final stickerOnly = message.trim().isEmpty &&
        reply == null &&
        attachments.length == 1 &&
        _isStickerAttachment(attachments.first);
    if (stickerOnly) {
      final content = GestureDetector(
        onLongPress: () => _showMessageMenu(m),
        behavior: HitTestBehavior.opaque,
        child: Column(
          crossAxisAlignment:
              mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!mine && firstInGroup && (author.isNotEmpty || nick.isNotEmpty))
              GestureDetector(
                onTap: () => _openAuthorProfile(m),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(
                    author.isNotEmpty
                        ? (nick.isEmpty ? author : '$author · @$nick')
                        : '@$nick',
                    style: const TextStyle(
                      color: Color(0xFF9DC0FF),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            _stickerOnlyImage(attachments.first),
            if (reactionsOn.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Wrap(
                  spacing: 5,
                  runSpacing: 4,
                  children: reactionsOn
                      .map((r) => _reactionBadge(m, r, false))
                      .toList(),
                ),
              ),
            if (when != null || truthy(m['edited']))
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  [
                    if (when != null) hhmm(when),
                    if (truthy(m['edited'])) 'изменено',
                  ].join(' · '),
                  style: const TextStyle(color: muted, fontSize: 10),
                ),
              ),
          ],
        ),
      );
      final showAvatar = !mine && lastInGroup && hasAuthor;
      Widget row;
      if (showAvatar) {
        row = Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              onTap: () => _openAuthorProfile(m),
              child: avatar(
                author.isNotEmpty ? author : nick,
                radius: 16,
                fontSize: 13,
                url: peerAvatar,
              ),
            ),
            const SizedBox(width: 8),
            Flexible(child: content),
          ],
        );
      } else {
        row = Align(
          alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
          child: Padding(
            padding: EdgeInsets.only(left: !mine && hasAuthor ? 40 : 0),
            child: content,
          ),
        );
      }
      return Padding(
        padding: EdgeInsets.only(bottom: lastInGroup ? 10 : 3),
        child: row,
      );
    }

    final radius = BorderRadius.only(
      topLeft: Radius.circular(mine ? 20 : (firstInGroup ? 20 : 8)),
      topRight: Radius.circular(mine ? (firstInGroup ? 20 : 8) : 20),
      bottomLeft: Radius.circular(mine ? 20 : (lastInGroup ? 8 : 20)),
      bottomRight: Radius.circular(mine ? (lastInGroup ? 8 : 20) : 20),
    );
    final bubbleColor =
        Color.alphaBlend(Colors.white.withValues(alpha: 0.075), panel);
    final bubble = GestureDetector(
      onLongPress: () => _showMessageMenu(m),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * (mine ? 0.80 : 0.74),
        ),
        decoration: BoxDecoration(
          gradient: mine
              ? const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF4F7BFF), Color(0xFF6A54F5)],
                )
              : null,
          color: mine ? null : bubbleColor,
          borderRadius: radius,
          border: _searchMode && _searchHitId == _idOf(m)
              ? Border.all(color: const Color(0xFF9BC1FF), width: 1.8)
              : Border.all(
                  color: mine
                      ? Colors.white.withValues(alpha: 0.16)
                      : Colors.white.withValues(alpha: 0.07),
                ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: mine ? 0.28 : 0.18),
              blurRadius: 14,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!mine && firstInGroup && (author.isNotEmpty || nick.isNotEmpty))
              GestureDetector(
                onTap: () => _openAuthorProfile(m),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 5),
                  child: Text.rich(
                    TextSpan(
                      children: [
                        if (author.isNotEmpty)
                          TextSpan(
                            text: author,
                            style: const TextStyle(
                              color: Color(0xFFF2F3F7),
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.1,
                            ),
                          ),
                        if (nick.isNotEmpty)
                          TextSpan(
                            text: author.isNotEmpty ? '  @$nick' : '@$nick',
                            style: const TextStyle(
                              color: Color(0xFF91B4F5),
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            if (reply != null)
              _quote(
                reply,
                mine,
                onTap: () {
                  final rid = text(m, ['reply_to']);
                  _jumpToMessage(
                      rid.isNotEmpty && rid != '0' ? rid : text(reply, ['id']));
                },
              ),
            _attachmentsBlock(attachments, mine),
            if (shownMessage.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: LinkifiedText(
                  shownMessage,
                  linkStyle: mine
                      ? const TextStyle(
                          color: Colors.white,
                          decoration: TextDecoration.underline,
                          decorationColor: Colors.white70,
                        )
                      : null,
                  style: TextStyle(
                    color: fg,
                    height: 1.38,
                    letterSpacing: 0.05,
                    // Масштаб задаётся глобально в MaterialApp.builder,
                    // поэтому здесь базовый размер, а не значение настройки.
                    fontSize: AppSettings.baseFontSize,
                  ),
                ),
              ),
            ...videoLinks.map(
              (link) => Padding(
                padding: const EdgeInsets.only(top: 7, bottom: 2),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 230),
                  child: VideoView(url: link, compact: true),
                ),
              ),
            ),
            ...audioLinks.map(
              (link) => AudioMessagePlayer(
                url: link.split('#').first,
                mine: mine,
                voice: link.contains('#voice'),
              ),
            ),
            if (when != null || truthy(m['edited']))
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (truthy(m['edited']))
                        Text(
                          'изменено · ',
                          style: TextStyle(color: subtle, fontSize: 10),
                        ),
                      if (when != null)
                        Text(
                          hhmm(when),
                          style: TextStyle(
                            color: subtle,
                            fontSize: 10,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      if (mine)
                        Padding(
                          padding: const EdgeInsets.only(left: 3),
                          child: Icon(
                            Icons.done_all_rounded,
                            size: 14,
                            color: subtle,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );

    final messageColumn = Column(
      crossAxisAlignment:
          mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        bubble,
        if (reactionsOn.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Wrap(
              spacing: 5,
              runSpacing: 4,
              children: reactionsOn
                  .map((r) => _reactionBadge(m, r, mine))
                  .toList(),
            ),
          ),
      ],
    );

    final showAvatar = !mine && lastInGroup && hasAuthor;
    Widget row;
    if (!mine) {
      row = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showAvatar) ...[
            GestureDetector(
              onTap: () => _openAuthorProfile(m),
              child: avatar(
                author.isNotEmpty ? author : nick,
                radius: 16,
                fontSize: 13,
                url: peerAvatar,
              ),
            ),
            const SizedBox(width: 8),
          ] else if (hasAuthor)
            const SizedBox(width: 40),
          Flexible(child: messageColumn),
        ],
      );
    } else {
      row = Align(
        alignment: Alignment.centerRight,
        child: messageColumn,
      );
    }
    return Padding(
      padding: EdgeInsets.only(bottom: lastInGroup ? 12 : 3),
      child: row,
    );
  }

  Widget _reactionBadge(
      Map<String, dynamic> m, Map<String, dynamic> reaction, bool mine) {
    final url = text(reaction, ['url']);
    final count = int.tryParse(text(reaction, ['count'])) ?? 1;
    final my = truthy(reaction['my']);
    final bg = my
        ? (mine
            ? Colors.white.withValues(alpha: 0.24)
            : const Color(0xFF27477F))
        : (mine
            ? Colors.black.withValues(alpha: 0.16)
            : Colors.white.withValues(alpha: 0.07));
    return GestureDetector(
      onTap: () => _toggleBadgeReaction(m, reaction),
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4.5),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: my
                ? (mine
                    ? Colors.white.withValues(alpha: 0.34)
                    : const Color(0xFF6F9BFF).withValues(alpha: 0.6))
                : Colors.white.withValues(alpha: 0.07),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (url.isNotEmpty)
              ReactionImage(
                url,
                width: 18,
                height: 18,
                fallback: Icon(
                  Icons.emoji_emotions_outlined,
                  size: 16,
                  color: mine ? Colors.white70 : muted,
                ),
              ),
            if (count > 1)
              Padding(
                padding: const EdgeInsets.only(left: 3),
                child: Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: my ? FontWeight.w700 : FontWeight.w500,
                    color: mine
                        ? Colors.white
                        : (my ? Colors.white : Colors.white60),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Короткое описание сообщения для цитаты и баннера ответа.
  String _messagePreview(Map<String, dynamic> m) {
    final body = text(m, ['message', 'text']);
    if (body.isNotEmpty) return body;
    final attachments = attachmentMaps(m['attachments']);
    if (attachments.length == 1 && _isStickerAttachment(attachments.first)) {
      return 'Стикер';
    }
    return attachments.isEmpty ? '' : 'Вложение';
  }

  Widget _quote(Map<String, dynamic> r, bool mine,
      {required VoidCallback onTap}) {
    final who = _author(r);
    final nick = _authorNick(r);
    final preview = _messagePreview(r);
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        margin: const EdgeInsets.only(bottom: 7),
        decoration: BoxDecoration(
          color: mine
              ? Colors.white.withValues(alpha: 0.14)
              : Colors.white.withValues(alpha: 0.055),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: Colors.white.withValues(alpha: mine ? 0.10 : 0.06),
            width: 0.8,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                width: 3,
                color: mine ? Colors.white70 : const Color(0xFF78A6FF),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (who.isNotEmpty || nick.isNotEmpty)
                        GestureDetector(
                          onTap: () => _openAuthorProfile(r),
                          child: Text(
                            nick.isEmpty ? who : '@$nick',
                            style: TextStyle(
                              color:
                                  mine ? Colors.white : const Color(0xFFA9C8FF),
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      Text(
                        preview.isEmpty ? 'Сообщение' : preview,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: mine ? Colors.white70 : Colors.white54,
                          fontSize: 12,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  bool _isStickerAttachment(Map<String, dynamic> a) {
    final type = text(a, ['type']).toLowerCase();
    if (type == 'reaction') {
      final rid = _reactionIdOf(a);
      return rid.isNotEmpty || text(a, ['url']).isNotEmpty;
    }
    if (type == 'post' || type == 'secret') return false;
    final url = mediaUrlOf(a) ?? mediaUrlOf(a['data']);
    if (url == null) return false;
    return vkStickerIdFromAttachment(a, url, urlMap: _vkStickerUrls) != null;
  }

  bool _isPlainImageAttachment(Map<String, dynamic> a) {
    final type = text(a, ['type']).toLowerCase();
    if (type == 'reaction' || type == 'post' || type == 'secret') return false;
    final url = mediaUrlOf(a) ?? mediaUrlOf(a['data']);
    if (url == null || url.isEmpty) return false;
    if (vkStickerIdFromAttachment(a, url, urlMap: _vkStickerUrls) != null) {
      return false;
    }
    if (isVideoUrl(url) || isVkVideoLink(url) || isAudioLink(url)) return false;
    return type == 'img' || type.isEmpty || looksLikeImage(url);
  }

  /// Несколько фото в одном сообщении показываем сеткой 2–3 колонки,
  /// одиночные — как раньше крупной картинкой.
  Widget _attachmentsBlock(
    List<Map<String, dynamic>> attachments,
    bool mine,
  ) {
    if (attachments.isEmpty) return const SizedBox.shrink();
    final plainImages = attachments.where(_isPlainImageAttachment).toList();
    final useGrid = plainImages.length > 1;
    final children = <Widget>[];
    if (useGrid) {
      children.add(Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 2),
        child: _imageGrid(plainImages),
      ));
    }
    for (final a in attachments) {
      if (useGrid && _isPlainImageAttachment(a)) continue;
      children.add(_attachment(a, mine));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }

  Widget _imageGrid(List<Map<String, dynamic>> images) {
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: images.map((img) {
        final url = mediaUrlOf(img) ?? mediaUrlOf(img['data']) ?? '';
        return GestureDetector(
          onTap: url.isEmpty ? null : () => ImageViewer.open(context, url),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.network(
              url,
              width: 116,
              height: 116,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.medium,
              errorBuilder: (_, __, ___) => Container(
                width: 116,
                height: 116,
                color: const Color(0xFF202020),
                child: const Center(
                  child: Icon(Icons.broken_image_outlined, color: muted),
                ),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _attachment(Map<String, dynamic> a, bool mine) {
    final type = text(a, ['type']).toLowerCase();
    if (type == 'reaction') {
      final rid = _reactionIdOf(a);
      final url = text(a, ['url']).isNotEmpty
          ? text(a, ['url'])
          : _reactionUrlById(rid);
      if (url.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 2),
        child: ReactionImage(
          url,
          width: 112,
          height: 112,
          fallback: Icon(
            Icons.emoji_emotions_outlined,
            color: mine ? Colors.white70 : muted,
            size: 36,
          ),
        ),
      );
    }
    if (type == 'post' || type == 'secret') {
      return _forwardedCard(a, type, mine);
    }
    final url = mediaUrlOf(a) ?? mediaUrlOf(a['data']);
    // Стикер VK рисуем как стикер: без пузыря, рамки и тёмной подложки.
    final vkStickerId = url == null
        ? null
        : vkStickerIdFromAttachment(a, url, urlMap: _vkStickerUrls);
    if (url != null && vkStickerId != null) {
      return Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 2),
        child: GestureDetector(
          onTap: () => ImageViewer.open(context, url),
          child: Image.network(
            url,
            width: 140,
            height: 140,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, __, ___) => const SizedBox(
              width: 140,
              height: 140,
              child: Center(
                child: Icon(Icons.broken_image_outlined, color: muted),
              ),
            ),
          ),
        ),
      );
    }
    final isAudio =
        type == 'audio' || type == 'voice' || (url != null && isAudioLink(url));
    if (isAudio) {
      final audioUrl = url ?? text(a, ['url', 'link', 'text']);
      if (audioUrl.isNotEmpty) {
        final data = asMap(a['data']);
        final rawDuration = pick(a, ['duration']) ?? pick(data, ['duration']);
        final seconds = rawDuration is num
            ? rawDuration.toInt()
            : int.tryParse('${rawDuration ?? ''}') ?? 0;
        final voice =
            truthy(a['voice']) || truthy(data['voice']) || type == 'voice';
        return AudioMessagePlayer(
          url: audioUrl,
          mine: mine,
          durationSeconds: seconds > 0 ? seconds : null,
          voice: voice,
        );
      }
    }
    // Check video BEFORE image — VK video URLs must not fall into image branch
    if (url != null && (isVideoUrl(url) || isVkVideoLink(url))) {
      return Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 2),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 230),
          child: VideoView(url: url, compact: true),
        ),
      );
    }
    if (url != null && (type == 'img' || type.isEmpty || looksLikeImage(url))) {
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: GestureDetector(
          onTap: () => ImageViewer.open(context, url),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Image.network(
              url,
              width: 230,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => Container(
                width: 180,
                height: 100,
                color: const Color(0xFF202020),
                child: const Center(
                  child: Icon(Icons.broken_image_outlined, color: muted),
                ),
              ),
            ),
          ),
        ),
      );
    }
    final label = type == 'audio' ? 'Аудио' : 'Вложение';
    final target = url ?? text(a, ['url', 'link', 'text']);
    return InkWell(
      onTap: target.isEmpty
          ? null
          : () async {
              await Clipboard.setData(ClipboardData(text: target));
              if (mounted) snack(context, 'Ссылка на вложение скопирована.');
            },
      child: Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.attach_file_rounded,
              size: 17,
              color: mine ? Colors.white70 : muted,
            ),
            const SizedBox(width: 5),
            Text(
              target.isEmpty
                  ? label
                  : '$label · нажмите, чтобы скопировать ссылку',
              style: TextStyle(
                fontSize: 12,
                color: mine ? Colors.white70 : muted,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _forwardedSlug(
      Map<String, dynamic> a, Map<String, dynamic> data, String type) {
    var slug = text(data, ['url']);
    if (slug.isEmpty) {
      final direct = text(a, ['url', 'link']);
      if (direct.isNotEmpty && !direct.startsWith('http')) slug = direct;
    }
    if (slug.isEmpty) {
      final link = text(a, ['url', 'link']);
      if (link.startsWith('http')) {
        final marker = type == 'secret' ? '/s/' : '/p/';
        final idx = link.indexOf(marker);
        if (idx >= 0) {
          slug = link
              .substring(idx + marker.length)
              .split('?')
              .first
              .split('#')
              .first
              .replaceAll(RegExp(r'/+$'), '');
        }
      }
    }
    return slug;
  }

  Widget _forwardedCard(Map<String, dynamic> a, String type, bool mine) {
    final isPost = type == 'post';
    final data = asMap(a['data']);
    final label = isPost ? 'Публикация' : 'Секрет';
    final snippet = isPost
        ? text(data, ['text', 'message', 'title', 'caption'])
        : text(data, ['secret', 'text', 'message', 'title']);
    final user = asMap(data['user']);
    final nick = text(user, ['nickname'], text(data, ['nickname']));
    final thumb = isPost && data.isNotEmpty ? postThumb(data) : null;
    final slug = _forwardedSlug(a, data, type);
    final fg = Colors.white;
    final subtleColor = mine ? Colors.white70 : muted;
    final accent = mine ? Colors.white : Colors.lightBlueAccent;

    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 2),
      child: Material(
        color: mine
            ? Colors.white.withValues(alpha: 0.13)
            : Colors.white.withValues(alpha: 0.055),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: Colors.white.withValues(alpha: mine ? 0.12 : 0.06),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _openForwarded(data, type, slug),
          child: SizedBox(
            width: 230,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
                  child: Row(
                    children: [
                      Icon(
                        isPost ? Icons.article_outlined : Icons.lock_outline,
                        size: 15,
                        color: subtleColor,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: subtleColor,
                        ),
                      ),
                      if (nick.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '@$nick',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: subtleColor,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (thumb != null && thumb.isNotEmpty)
                  Image.network(
                    thumb,
                    width: 230,
                    height: 130,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                  ),
                if (snippet.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
                    child: Text(
                      snippet,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.35,
                        color: fg,
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 2, 10, 8),
                  child: Row(
                    children: [
                      Text(
                        isPost ? 'Открыть публикацию' : 'Открыть секрет',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: accent,
                        ),
                      ),
                      Icon(Icons.arrow_forward_rounded,
                          size: 12, color: accent),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openForwarded(Map<String, dynamic> data, String type, String slug) {
    final initial = data.isEmpty ? null : Map<String, dynamic>.from(data);
    if (slug.isEmpty && initial == null) {
      snack(context, 'Не удалось открыть вложение.');
      return;
    }
    if (type == 'secret') {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => SecretDetailScreen(
            url: slug,
            initial: initial,
          ),
        ),
      );
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PostDetailScreen(
          url: slug,
          initial: initial,
          myId: myId,
        ),
      ),
    );
  }

  Future<void> _openAttachSheet() async {
    if (uploading ||
        sending ||
        sendingSticker != null ||
        recording ||
        sendingVoice) {
      return;
    }
    FocusScope.of(context).unfocus();
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: panel,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: muted.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  _attachOption(
                    sheetContext,
                    icon: Icons.image_outlined,
                    label: 'Фото',
                    value: 'photo',
                  ),
                  _attachOption(
                    sheetContext,
                    icon: Icons.video_library_outlined,
                    label: 'Видео',
                    value: 'video',
                  ),
                  _attachOption(
                    sheetContext,
                    label: 'Стикер VK',
                    value: 'vk',
                    vk: true,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'photo') {
      await _pickImage();
    } else if (action == 'video') {
      await _chooseVideoSource();
    } else if (action == 'vk') {
      await _openVkStickers();
    }
  }

  Widget _attachOption(
    BuildContext sheetContext, {
    IconData? icon,
    required String label,
    required String value,
    bool vk = false,
  }) {
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => Navigator.pop(sheetContext, value),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 54,
                height: 54,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: soft,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: vk
                    ? Container(
                        width: 28,
                        height: 28,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: const Color(0xFF0077FF),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Text(
                          'VK',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -0.4,
                          ),
                        ),
                      )
                    : Icon(
                        icon ?? Icons.attach_file_rounded,
                        size: 26,
                        color: Colors.white,
                      ),
              ),
              const SizedBox(height: 8),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _composer() {
    final reply = replyTo;
    final busySticker = sendingSticker != null;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (uploading) _uploadBanner(),
            if (reply != null) _replyBanner(reply),
            if (pendingImages.isNotEmpty) _pendingImagesBanner(),
            if (pendingVideo != null) _pendingVideoBanner(),
            if (_pendingShare != null) _pendingShareBanner(),
            if (!showStickers && !recording && _suggestions.isNotEmpty)
              _suggestionsBar(),
            if (showStickers) _stickerBar(),
            if (recording)
              _recordingBar()
            else
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  IconButton(
                    tooltip: 'Прикрепить',
                    onPressed:
                        uploading || sending || busySticker || sendingVoice
                            ? null
                            : _openAttachSheet,
                    icon: uploading
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.attach_file_rounded),
                  ),
                  IconButton(
                    onPressed: sendingVoice ? null : _toggleStickers,
                    icon: Icon(
                      showStickers
                          ? Icons.keyboard_alt_outlined
                          : Icons.emoji_emotions_outlined,
                    ),
                  ),
                  Expanded(
                    child: TextField(
                      controller: input,
                      minLines: 1,
                      maxLines: 4,
                      enabled: !sendingVoice,
                      decoration: dec(
                        sendingVoice ? 'Отправка голосового…' : 'Сообщение…',
                      ),
                      onSubmitted: (_) =>
                          sending || sendingVoice ? null : _send(),
                    ),
                  ),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: input,
                    builder: (_, value, __) {
                      if (sendingVoice) {
                        return const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        );
                      }
                      if (value.text.trim().isEmpty &&
                          pendingImages.isEmpty &&
                          pendingVideo == null &&
                          _pendingShare == null) {
                        return IconButton(
                          tooltip: 'Голосовое сообщение',
                          onPressed: uploading || sending || busySticker
                              ? null
                              : _startRecording,
                          icon: const Icon(Icons.mic_none_rounded),
                        );
                      }
                      return IconButton(
                        onPressed:
                            uploading || sending || busySticker ? null : _send,
                        icon: sending || busySticker
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.send_rounded),
                      );
                    },
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  String _recordLabel(Duration value) {
    final minutes = value.inMinutes.toString().padLeft(2, '0');
    final seconds = (value.inSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  Widget _recordingBar() {
    return Container(
      margin: const EdgeInsets.only(right: 4, top: 2),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF241416),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF5A2228)),
      ),
      child: Row(
        children: [
          const Icon(Icons.fiber_manual_record,
              color: Colors.redAccent, size: 14),
          const SizedBox(width: 8),
          Text(
            _recordLabel(_recordDuration),
            style: const TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 14,
            ),
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Запись голосового…',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: muted, fontSize: 12),
            ),
          ),
          IconButton(
            tooltip: 'Отменить',
            visualDensity: VisualDensity.compact,
            onPressed: _cancelRecording,
            icon: const Icon(Icons.delete_outline_rounded, color: muted),
          ),
          IconButton(
            tooltip: 'Отправить',
            visualDensity: VisualDensity.compact,
            onPressed: _finishRecording,
            icon: const Icon(Icons.send_rounded, color: Colors.lightBlueAccent),
          ),
        ],
      ),
    );
  }

  Widget _replyBanner(Map<String, dynamic> r) {
    final nick = _authorNick(r);
    final preview = _messagePreview(r);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6, left: 6, right: 6),
      child: Row(
        children: [
          const Icon(Icons.reply_rounded, size: 18, color: muted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${nick.isEmpty ? _author(r) : '@$nick'}: '
              '${preview.isEmpty ? 'сообщение' : preview}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: muted, fontSize: 12),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: () => setState(() => replyTo = null),
            icon: const Icon(Icons.close, size: 18, color: muted),
          ),
        ],
      ),
    );
  }

  Widget _uploadBanner() {
    final percent = (_uploadProgress * 100).round().clamp(0, 100);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6, left: 10, right: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(strokeWidth: 1.8),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _uploadLabel.isEmpty ? 'Загрузка…' : _uploadLabel,
                  style: const TextStyle(color: muted, fontSize: 12),
                ),
              ),
              Text(
                '$percent%',
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: _uploadProgress > 0 ? _uploadProgress : null,
              minHeight: 4,
              backgroundColor: soft,
            ),
          ),
        ],
      ),
    );
  }

  Widget _pendingShareBanner() {
    final a = _pendingShare;
    if (a == null) return const SizedBox.shrink();
    final type = text(a, ['type']).toLowerCase();
    final isPost = type == 'post';
    final data = asMap(a['data']);
    final user = asMap(data['user']);
    final nick = text(user, ['nickname'], text(data, ['nickname']));
    final snippet = isPost
        ? text(data, ['text', 'caption', 'message'])
        : text(data, ['secret', 'text', 'message']);
    final label = isPost ? 'Публикация' : 'Секрет';
    final title = [
      label,
      if (nick.isNotEmpty) '@$nick',
      if (snippet.isNotEmpty) snippet.replaceAll('\n', ' '),
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 6, left: 6, right: 6),
      child: Row(
        children: [
          Icon(
            isPost ? Icons.article_outlined : Icons.lock_outline,
            size: 18,
            color: muted,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: muted, fontSize: 12),
            ),
          ),
          IconButton(
            tooltip: 'Убрать вложение',
            visualDensity: VisualDensity.compact,
            onPressed: () => setState(() => _pendingShare = null),
            icon: const Icon(Icons.close, size: 18, color: muted),
          ),
        ],
      ),
    );
  }

  Widget _pendingImagesBanner() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6, left: 8),
      child: SizedBox(
        height: 56,
        child: Row(
          children: [
            const Icon(Icons.photo_library_outlined, size: 17, color: muted),
            const SizedBox(width: 6),
            Text(
              'Фото: ${pendingImages.length}',
              style: const TextStyle(
                color: muted,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: pendingImages.length,
                separatorBuilder: (_, __) => const SizedBox(width: 6),
                itemBuilder: (_, i) {
                  final img = pendingImages[i];
                  final url = text(img, ['url']);
                  return Stack(
                    children: [
                      GestureDetector(
                        onTap: url.isEmpty
                            ? null
                            : () => ImageViewer.open(context, url),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.network(
                            url,
                            width: 56,
                            height: 56,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => const SizedBox(
                              width: 56,
                              height: 56,
                              child: ColoredBox(
                                color: Color(0xFF202020),
                                child: Icon(
                                  Icons.broken_image_outlined,
                                  color: muted,
                                  size: 20,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        right: 2,
                        top: 2,
                        child: GestureDetector(
                          onTap: () =>
                              setState(() => pendingImages.removeAt(i)),
                          child: Container(
                            width: 18,
                            height: 18,
                            decoration: const BoxDecoration(
                              color: Color(0xCC000000),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.close,
                              size: 12,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pendingVideoBanner() {
    final video = pendingVideo ?? <String, dynamic>{};
    final name = text(video, ['name']);
    final size = _videoSizeLabel(video['size']);
    final label = [
      name.isEmpty ? 'Видео прикреплено' : name,
      if (size.isNotEmpty) size,
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 6, left: 8),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: soft,
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(
              Icons.videocam_outlined,
              color: muted,
              size: 26,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: muted, fontSize: 12),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: () => setState(() => pendingVideo = null),
            icon: const Icon(Icons.close, size: 18, color: muted),
          ),
        ],
      ),
    );
  }

  Widget _suggestionsBar() {
    final busy = sendingSticker != null || sending || uploading;
    return SizedBox(
      height: 68,
      child: Row(
        children: [
          const Padding(
            padding: EdgeInsets.only(left: 8, right: 2),
            child: Text(
              'Стикеры\nпо словам',
              style: TextStyle(color: muted, fontSize: 10, height: 1.15),
            ),
          ),
          Expanded(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
              itemCount: _suggestions.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (_, i) {
                final id = _suggestions[i];
                final sending = sendingSticker == 'vk:$id';
                return InkWell(
                  onTap: busy ? null : () => _sendSuggestedSticker(id),
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    width: 56,
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: soft,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: sending
                        ? const Center(
                            child: SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                        : Image.network(
                            vkStickerUrl(id, size: 128),
                            fit: BoxFit.contain,
                            filterQuality: FilterQuality.medium,
                            errorBuilder: (_, __, ___) => const Icon(
                              Icons.broken_image_outlined,
                              color: muted,
                              size: 20,
                            ),
                          ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  List<Map<String, dynamic>> _orderedSiteReactions() {
    if (_recentSiteIds.isEmpty) return reactions;
    final out = <Map<String, dynamic>>[];
    final used = <String>{};
    for (final recentId in _recentSiteIds) {
      for (final r in reactions) {
        final id = text(r, ['id', 'reaction_id']);
        if (id == '$recentId' && !used.contains(id)) {
          out.add(r);
          used.add(id);
          break;
        }
      }
    }
    for (final r in reactions) {
      final id = text(r, ['id', 'reaction_id']);
      if (!used.contains(id)) out.add(r);
    }
    return out;
  }

  Widget _stickerBar() {
    if (loadingReactions && reactions.isEmpty) {
      return const SizedBox(
        height: 64,
        child: Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    if (reactions.isEmpty) {
      return const SizedBox(
        height: 44,
        child: Center(
          child: Text('Стикеры недоступны',
              style: TextStyle(color: muted, fontSize: 12)),
        ),
      );
    }
    final ordered = _orderedSiteReactions();
    return SizedBox(
      height: 74,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        itemCount: ordered.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final r = ordered[i];
          final id = text(r, ['id', 'reaction_id']);
          final url = text(r, ['url']);
          final busy = sendingSticker == 'site:$id';
          return InkWell(
            onTap:
                busy || sendingSticker != null ? null : () => _sendSticker(r),
            borderRadius: BorderRadius.circular(12),
            child: Container(
              width: 60,
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: soft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: busy
                  ? const Center(
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : ReactionImage(
                      url,
                      fallback: const Icon(
                        Icons.emoji_emotions_outlined,
                        color: muted,
                      ),
                    ),
            ),
          );
        },
      ),
    );
  }
}
