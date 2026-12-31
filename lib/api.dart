import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

import 'secure_store.dart';
import 'util.dart';

/// Ошибка, которую вернул сервер или которая возникла при разборе ответа.
class ApiException implements Exception {
  ApiException(
    this.message, {
    this.status,
    this.codes = const [],
    this.unauthorized = false,
  });

  final String message;
  final int? status;

  /// Коды из поля `err` ответа сервера (нули там означают «без ошибки»).
  final List<int> codes;

  /// Сервер прямо сообщил, что сессия недействительна (HTTP 4xx и код 4).
  final bool unauthorized;

  bool get isAuth => unauthorized || status == 401 || status == 403;

  @override
  String toString() => message;
}

/// Клиент API Грустнограма.
///
/// Маршруты, поля форм и коды ошибок сверены с JavaScript-бандлами сайта
/// grustnogram.ru (модули `index-*.js`, `account-*.js`, `dialogs-*.js`,
/// `item-*.js`, `secrets-*.js`, `useCommentThread-*.js`) и сторонним
/// Python-клиентом herma123/grustnogramPythonAPI. Официальной спецификации
/// нет, поэтому ответы разбираются осторожно, а неизвестные поля игнорируются.
class Api {
  static const base = 'https://api.grustnogram.ru';
  static const msgBase = 'https://msg.grustnogram.ru';
  static const mediaBase = 'https://media.grustnogram.ru/';
  static const media = '${mediaBase}cors.php';
  static const mediaMsg = '${mediaBase}cors_msg.php';
  static const mediaSound = '${mediaBase}cors_sound.php';
  static const site = 'https://grustnogram.ru';
  static const _timeout = Duration(seconds: 30);
  static const _uploadTimeout = Duration(seconds: 90);
  static const _agent = 'GrustnogramNeo/0.7';

  /// Расшифровка кодов ошибок из поля `err` (таблица сайта).
  static const _errors = <int, String>{
    4: 'Войдите в аккаунт',
    5: 'Нет доступа',
    100: 'Эта почта уже используется',
    101: 'Этот никнейм уже занят',
    102: 'Пользователь не найден',
    103: 'Неверный пароль',
    104: 'Публикация не найдена',
    105: 'Комментарий пустой',
    106: 'Комментарий не найден',
    107: 'Нельзя удалить чужую публикацию',
    108: 'Это действие нельзя применить к себе',
    109: 'Не удалось прикрепить файлы',
    110: 'Слишком много файлов',
    111: 'Недопустимый никнейм',
    112: 'Некорректная почта',
    113: 'Не удалось загрузить аватар',
    114: 'Не удалось загрузить файл',
    115: 'Публикация не найдена',
    116: 'Это не ваш комментарий',
    117: 'Нельзя изменить чужую публикацию',
    118: 'Неверный код',
    119: 'Слишком много запросов восстановления. Попробуйте через сутки',
    120: 'Ссылка недействительна или устарела',
    121: 'Аккаунт уже активирован',
    122: 'Эта почта уже используется',
    123: 'Комментарий не найден',
    124: 'Нельзя изменить чужой комментарий',
    125: 'Время на это действие истекло',
    126: 'Кружок не найден',
    127: 'Это не ваш кружок',
    128: 'Нет доступа',
    129: 'Недопустимая длина сообщения',
    130: 'Сообщение не найдено',
    131: 'Нельзя изменить чужое сообщение',
    132: 'Нельзя удалить чужое сообщение',
    133: 'Пользователь не состоит в кружке',
    134: 'Недопустимая роль',
    135: 'Пользователь уже в кружке',
    136: 'Пользователь запретил добавлять себя в кружки',
    137: 'Это не закрытый кружок',
    138: 'Заявка уже отправлена',
    139: 'Заявка не найдена',
    140: 'Неверный ответ',
    141: 'Это закрытый кружок',
    142: 'Это личная переписка',
    143: 'Пользователь заблокировал вас',
    995: 'Не удалось позвонить. Попробуйте позже',
    996: 'Слишком много комментариев. Попробуйте позже',
    997: 'Слишком много подписок. Попробуйте позже',
    998: 'Слишком много запросов. Попробуйте позже',
    999: 'Слишком много запросов. Попробуйте позже',
  };

  // ---------- низкий уровень ----------

  static String _seg(Object? value) => Uri.encodeComponent('$value');

  /// Кодирует форму так, как это делает сайт: массивы уходят как `key[]`.
  static String _form(Map<String, Object?> data) {
    final parts = <String>[];
    void add(String key, Object? value) {
      if (value == null) return;
      if (value is Iterable) {
        for (final item in value) {
          if (item != null) add('$key[]', item);
        }
      } else if (value is Map) {
        value.forEach((k, v) => add('$key[$k]', v));
      } else {
        parts.add('${Uri.encodeQueryComponent(key)}='
            '${Uri.encodeQueryComponent(value.toString())}');
      }
    }

    data.forEach(add);
    return parts.join('&');
  }

  static Map<String, Object?> _clean(Map<String, Object?> data) {
    final out = <String, Object?>{};
    data.forEach((key, value) {
      if (value == null) return;
      if (value is String && value.isEmpty) return;
      out[key] = value;
    });
    return out;
  }

  static List<int> _codes(dynamic raw) {
    final out = <int>[];
    void parse(dynamic value) {
      if (value is List) {
        for (final item in value) {
          parse(item);
        }
      } else if (value is num) {
        out.add(value.toInt());
      } else if (value is String) {
        final parsed = int.tryParse(value.trim());
        if (parsed != null) out.add(parsed);
      }
    }

    parse(raw);
    return out;
  }

  static List<String> _messages(dynamic raw) {
    final out = <String>[];
    void parse(dynamic value) {
      if (value is List) {
        for (final item in value) {
          parse(item);
        }
      } else if (value is String) {
        final clean = value.trim();
        if (clean.isNotEmpty && clean.toLowerCase() != 'null') out.add(clean);
      }
    }

    parse(raw);
    return out;
  }

  static Map<String, dynamic> _decode(http.Response response) {
    final status = response.statusCode;
    final httpOk = status >= 200 && status < 300;
    dynamic decoded;
    try {
      decoded = jsonDecode(utf8.decode(response.bodyBytes));
    } catch (_) {
      if (!httpOk)
        throw ApiException('Ошибка сервера $status.', status: status);
      throw ApiException('Сервер вернул непонятный ответ ($status).',
          status: status);
    }

    final map = decoded is Map
        ? Map<String, dynamic>.from(decoded)
        : <String, dynamic>{'data': decoded};
    final codes = _codes(map['err']);
    final messages = _messages(map['err_msg']);
    final hasError = codes.any((code) => code != 0);

    if (!httpOk || hasError) {
      String? mapped;
      for (final code in codes) {
        if (code != 0 && _errors.containsKey(code)) {
          mapped = _errors[code];
          break;
        }
      }
      String? fallback;
      if (!httpOk) {
        final top = _messages([map['message'], map['error']]);
        if (top.isNotEmpty) fallback = top.join('\n');
      }
      final text = mapped ??
          (messages.isNotEmpty ? messages.join('\n') : null) ??
          fallback ??
          (httpOk ? 'Сервер сообщил об ошибке.' : 'Ошибка сервера $status.');
      final unauthorized = status >= 400 && status < 500 && codes.contains(4);
      throw ApiException(
        text,
        status: status,
        codes: codes,
        unauthorized: unauthorized,
      );
    }
    return map;
  }

  static Future<Map<String, dynamic>> _call(
    String host,
    String path, {
    String method = 'GET',
    Map<String, Object?>? form,
    Map<String, Object?>? query,
    bool auth = true,
  }) async {
    var uri = Uri.parse('$host$path');
    if (query != null) {
      final q = <String, String>{};
      query.forEach((key, value) {
        if (value != null) q[key] = value.toString();
      });
      if (q.isNotEmpty) {
        uri = uri.replace(queryParameters: {...uri.queryParameters, ...q});
      }
    }
    final req = http.Request(method, uri);
    req.headers['accept'] = 'application/json';
    req.headers['user-agent'] = _agent;
    if (auth) {
      final token = await SecureStore.read('access_token');
      if (token != null && token.isNotEmpty) {
        req.headers['access-token'] = token;
      }
    }
    if (form != null) {
      req.headers['content-type'] =
          'application/x-www-form-urlencoded; charset=utf-8';
      req.body = _form(form);
    }
    final streamed = await req.send().timeout(_timeout);
    final response = await http.Response.fromStream(streamed);
    // В лог пишем только метод, путь и статус — без тел запросов и ответов.
    debugPrint('[api] $method ${uri.path} -> ${response.statusCode}');
    return _decode(response);
  }

  static Future<Map<String, dynamic>> _api(
    String path, {
    String method = 'GET',
    Map<String, Object?>? form,
    Map<String, Object?>? query,
  }) =>
      _call(base, path, method: method, form: form, query: query);

  static Future<Map<String, dynamic>> _msg(
    String path, {
    String method = 'GET',
    Map<String, Object?>? form,
    Map<String, Object?>? query,
  }) =>
      _call(msgBase, path, method: method, form: form, query: query);

  static Future<void> _voidApi(
    String path, {
    String method = 'GET',
    Map<String, Object?>? form,
    Map<String, Object?>? query,
  }) async {
    await _api(path, method: method, form: form, query: query);
  }

  static Future<void> _voidMsg(
    String path, {
    String method = 'GET',
    Map<String, Object?>? form,
    Map<String, Object?>? query,
  }) async {
    await _msg(path, method: method, form: form, query: query);
  }

  /// POST JSON на msg-хост — так сайт отправляет сообщения вместе с вложениями
  /// (`attachments`). Сервер сохраняет вложения только из JSON-тела запроса.
  static Future<Map<String, dynamic>> _msgJson(
    String path,
    Map<String, Object?> body,
  ) =>
      _jsonCall(msgBase, path, body);

  /// POST JSON на основной API. Сайт отправляет так тела репостов,
  /// комментариев и реакций; сервер разбирает их из `php://input`.
  static Future<Map<String, dynamic>> _apiJson(
    String path,
    Map<String, Object?> body,
  ) =>
      _jsonCall(base, path, body);

  static Future<Map<String, dynamic>> _jsonCall(
    String host,
    String path,
    Map<String, Object?> body, {
    String method = 'POST',
  }) async {
    final req = http.Request(method, Uri.parse('$host$path'));
    req.headers['accept'] = 'application/json';
    req.headers['content-type'] = 'application/json; charset=utf-8';
    req.headers['user-agent'] = _agent;
    final token = await SecureStore.read('access_token');
    if (token != null && token.isNotEmpty) req.headers['access-token'] = token;
    req.body = jsonEncode(body);
    final streamed = await req.send().timeout(_timeout);
    final response = await http.Response.fromStream(streamed);
    debugPrint('[api] $method $path (json) -> ${response.statusCode}');
    return _decode(response);
  }

  /// Загрузка файла на media.grustnogram.ru.
  static Future<Map<String, dynamic>> _upload(
    String url,
    XFile file, {
    void Function(int sent, int total)? onProgress,
  }) async {
    final bytes = await file.readAsBytes();
    return _uploadBytes(
      url,
      bytes,
      file.name.isEmpty ? 'photo.jpg' : file.name,
      onProgress: onProgress,
    );
  }

  /// Загрузка готовых байтов на media.grustnogram.ru.
  ///
  /// [video] включает определение видеотипов (`video/mp4` и т. п.),
  /// [onProgress] вызывается по мере отправки байтов (для процентов загрузки).
  static Future<Map<String, dynamic>> _uploadBytes(
    String url,
    List<int> bytes,
    String filename, {
    bool video = false,
    Duration? timeout,
    void Function(int sent, int total)? onProgress,
  }) async {
    final token = await SecureStore.read('access_token');
    if (token == null || token.isEmpty) {
      throw ApiException('Сессия завершена. Войдите снова.',
          status: 401, unauthorized: true);
    }
    final file = imageUploadInfo(bytes, filename, video: video);
    final req = _ProgressMultipartRequest('POST', Uri.parse(url),
        onProgress: onProgress);
    req.headers.addAll({
      'accept': 'application/json, text/plain, */*',
      'user-agent': _agent,
      'access-token': token,
    });
    req.files.add(http.MultipartFile.fromBytes(
      'file',
      bytes,
      filename: file.filename,
      contentType: file.contentType,
    ));
    final streamed = await req.send().timeout(timeout ?? _uploadTimeout);
    final response = await http.Response.fromStream(streamed);
    debugPrint('[upload] ${Uri.parse(url).path} -> ${response.statusCode}');
    return _decode(response);
  }

  /// MIME-тип и имя файла для загрузки изображения, аудио или видео.
  ///
  /// `MultipartFile.fromBytes` по умолчанию отправляет
  /// `application/octet-stream`; сервер загрузки, как и браузер, ждёт
  /// `image/*` и правильное расширение. Тип определяется по сигнатуре
  /// байтов, расширение — по нему же (или по имени, если сигнатуры нет).
  static ({http.MediaType contentType, String filename}) imageUploadInfo(
    List<int> bytes,
    String filename, {
    bool video = false,
  }) {
    final sniffed = _sniffImageExt(bytes);
    final nameExt = _extOf(filename);
    var ext = sniffed ?? nameExt;
    if (video && _videoMime(ext) == null) ext = 'mp4';
    final type = (video ? _videoMime(ext) : null) ??
        _imageMime(ext) ??
        _audioMime(ext) ??
        (video ? _videoMime(ext) : null) ??
        http.MediaType('application', 'octet-stream');

    var name = filename.trim().replaceAll('\\', '/');
    final slash = name.lastIndexOf('/');
    if (slash >= 0) name = name.substring(slash + 1);
    if (name.isEmpty) name = video ? 'video' : 'photo';
    if (sniffed != null) {
      final dot = name.lastIndexOf('.');
      if (dot > 0) name = name.substring(0, dot);
      name = '$name.${sniffed == 'jpeg' ? 'jpg' : sniffed}';
    } else if (video && _videoMime(_extOf(name)) == null) {
      final dot = name.lastIndexOf('.');
      if (dot > 0) name = name.substring(0, dot);
      name = '$name.mp4';
    }
    return (contentType: type, filename: name);
  }

  static bool _startsWith(List<int> bytes, List<int> sig) {
    if (bytes.length < sig.length) return false;
    for (var i = 0; i < sig.length; i++) {
      if (bytes[i] != sig[i]) return false;
    }
    return true;
  }

  static bool _asciiAt(List<int> bytes, int offset, String text) {
    if (bytes.length < offset + text.length) return false;
    for (var i = 0; i < text.length; i++) {
      if (bytes[offset + i] != text.codeUnitAt(i)) return false;
    }
    return true;
  }

  static String? _sniffImageExt(List<int> bytes) {
    if (_startsWith(
        bytes, const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) {
      return 'png';
    }
    if (_startsWith(bytes, const [0xFF, 0xD8, 0xFF])) return 'jpeg';
    if (_asciiAt(bytes, 0, 'GIF87a') || _asciiAt(bytes, 0, 'GIF89a')) {
      return 'gif';
    }
    if (_asciiAt(bytes, 0, 'RIFF') && _asciiAt(bytes, 8, 'WEBP')) return 'webp';
    if (_startsWith(bytes, const [0x42, 0x4D])) return 'bmp';
    if (_asciiAt(bytes, 4, 'ftyp')) {
      for (final brand in const [
        'heic',
        'heix',
        'hevc',
        'hevx',
        'mif1',
        'msf1'
      ]) {
        if (_asciiAt(bytes, 8, brand)) return 'heic';
      }
    }
    return null;
  }

  static String? _extOf(String filename) {
    final name = filename.replaceAll('\\', '/').split('/').last;
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) return null;
    return name.substring(dot + 1).toLowerCase();
  }

  static http.MediaType? _audioMime(String? ext) {
    switch (ext) {
      case 'm4a':
        return http.MediaType('audio', 'mp4');
      case 'mp3':
        return http.MediaType('audio', 'mpeg');
      case 'ogg':
      case 'opus':
        return http.MediaType('audio', 'ogg');
      case 'aac':
        return http.MediaType('audio', 'aac');
      case 'wav':
        return http.MediaType('audio', 'wav');
      case 'webm':
        return http.MediaType('audio', 'webm');
      case 'amr':
        return http.MediaType('audio', 'amr');
      case 'flac':
        return http.MediaType('audio', 'flac');
    }
    return null;
  }

  static http.MediaType? _imageMime(String? ext) {
    switch (ext) {
      case 'jpg':
      case 'jpeg':
        return http.MediaType('image', 'jpeg');
      case 'png':
        return http.MediaType('image', 'png');
      case 'gif':
        return http.MediaType('image', 'gif');
      case 'webp':
        return http.MediaType('image', 'webp');
      case 'bmp':
        return http.MediaType('image', 'bmp');
      case 'heic':
      case 'heif':
        return http.MediaType('image', 'heic');
    }
    return null;
  }

  static http.MediaType? _videoMime(String? ext) {
    switch (ext) {
      case 'mp4':
        return http.MediaType('video', 'mp4');
      case 'm4v':
        return http.MediaType('video', 'x-m4v');
      case 'webm':
        return http.MediaType('video', 'webm');
      case 'mov':
        return http.MediaType('video', 'quicktime');
      case '3gp':
        return http.MediaType('video', '3gpp');
      case 'mkv':
        return http.MediaType('video', 'x-matroska');
    }
    return null;
  }

  static String _mediaUrl(dynamic raw) {
    final url = raw is String ? raw.trim() : '';
    if (url.isEmpty) return '';
    if (url.startsWith('//')) return 'https:$url';
    if (url.startsWith('/')) return 'https://media.grustnogram.ru$url';
    return url;
  }

  static dynamic payload(Map<String, dynamic> response) =>
      response.containsKey('data') ? response['data'] : response;

  static List<dynamic> _extractList(dynamic value, [int depth = 0]) {
    if (value is List) return value;
    if (value is Map && depth < 5) {
      for (final key in const [
        'data',
        'posts',
        'items',
        'users',
        'comments',
        'notifications',
        'followers',
        'circles',
        'messages',
        'dialogs',
        'results',
        'tags',
        'replys',
        'list',
        'requests',
        'secrets',
        'reactions',
        'feeds',
        'catalog',
        'catalogItems',
        'blocks',
      ]) {
        final found = value[key];
        if (found is List) return found;
      }
      final nested = value['data'];
      if (nested is Map || nested is List) {
        return _extractList(nested, depth + 1);
      }
    }
    return const [];
  }

  static List<dynamic> listPayload(Map<String, dynamic> response) =>
      _extractList(payload(response));

  static Map<String, dynamic> _map(
      Map<String, dynamic> response, String error) {
    final data = payload(response);
    if (data is! Map) throw ApiException(error);
    return Map<String, dynamic>.from(data);
  }

  // ---------- сессия и служебное ----------

  static Future<bool> hasToken() async =>
      (await SecureStore.read('access_token'))?.isNotEmpty == true;

  static Future<void> login(String email, String password) async {
    final response = await _call(
      base,
      '/sessions',
      method: 'POST',
      query: {'v': 2},
      form: {'email': email, 'password': password, 'v': 2},
      auth: false,
    );
    final data = payload(response);
    final token = data is Map ? data['access_token'] : null;
    final status = data is Map ? data['status'] : null;
    if (token is! String ||
        token.trim().isEmpty ||
        token.trim().toLowerCase() == 'null' ||
        (status != null && status.toString() != '1')) {
      throw ApiException('Сервер не вернул токен авторизации.');
    }
    await SecureStore.write('access_token', token.trim());
  }

  /// Регистрация нового аккаунта: POST /users.
  ///
  /// Сайт отправляет `nickname`, `email`, `password`, `password_confirm`.
  /// Если сервер сразу вернул `access_token`, сохраняем его; иначе аккаунт
  /// нужно активировать кодом из письма ([activate]).
  static Future<dynamic> register(
    String email,
    String password,
    String nickname,
  ) async {
    final response = await _call(
      base,
      '/users',
      method: 'POST',
      form: {
        'nickname': nickname,
        'email': email,
        'password': password,
        'password_confirm': password,
      },
      auth: false,
    );
    final data = payload(response);
    final token = data is Map ? data['access_token'] : null;
    if (token is String &&
        token.trim().isNotEmpty &&
        token.trim().toLowerCase() != 'null') {
      await SecureStore.write('access_token', token.trim());
    }
    return data;
  }

  /// Запрос на восстановление пароля.
  static Future<dynamic> forgotPassword(String email) async {
    return _call(
      base,
      '/auth/forgot-password',
      method: 'POST',
      form: {'email': email},
      auth: false,
    );
  }

  /// Выход: пробуем завершить сессию на сервере и в любом случае стираем токен.
  static Future<void> logout({bool remote = true}) async {
    if (remote) {
      try {
        if (await hasToken()) {
          await _api('/sessions/current', method: 'DELETE');
        }
      } catch (_) {
        // Даже если сервер недоступен, локальную сессию завершаем.
      }
    }
    await SecureStore.delete('access_token');
  }

  static Future<void> clearToken() => SecureStore.delete('access_token');

  /// Текущий access-токен (для realtime-авторизации Pusher).
  static Future<String?> token() => SecureStore.read('access_token');

  /// Достаёт код активации из строки: поддерживает и просто код,
  /// и полную ссылку из письма вида `https://grustnogram.ru/access/email/<код>`.
  static String activationCode(String raw) {
    final value = raw.trim();
    if (value.isEmpty) return '';
    final byLink = RegExp(r'/access/email/([A-Za-z0-9_-]+)').firstMatch(value);
    if (byLink != null) return byLink.group(1)!;
    final byQuery = RegExp(r'[?&]code=([A-Za-z0-9_-]+)').firstMatch(value);
    if (byQuery != null) return byQuery.group(1)!;
    return value;
  }

  /// Активация аккаунта по коду из письма: POST /activate (без токена).
  ///
  /// В ответе сервер присылает `access_token`; если его нет, бросаем ошибку,
  /// чтобы экран мог предложить войти вручную.
  static Future<bool> activate(String code) async {
    final clean = activationCode(code);
    if (clean.isEmpty) {
      throw ApiException('Введите код активации из письма.');
    }
    final response = await _call(
      base,
      '/activate',
      method: 'POST',
      form: {'code': clean},
      auth: false,
    );
    final data = payload(response);
    final token = data is Map ? data['access_token'] : null;
    if (token is String &&
        token.trim().isNotEmpty &&
        token.trim().toLowerCase() != 'null') {
      await SecureStore.write('access_token', token.trim());
      return true;
    }
    return false;
  }

  /// Авторизация приватного канала Pusher через msg.grustnogram.ru.
  ///
  /// Повторяет запрос сайта: `POST /circles/access?token=...&socket_id=...
  /// &channel_name=private-<id>` с формой `socket_id` и `channel_name`.
  static Future<({String auth, String? channelData})> pusherAuth({
    required String token,
    required String socketId,
    required String channel,
  }) async {
    final id = channel.startsWith('private-')
        ? channel.substring('private-'.length)
        : channel;
    final uri = Uri.parse('$msgBase/circles/access').replace(
      queryParameters: {
        'token': token,
        'socket_id': socketId,
        'channel_name': channel,
      },
    );
    final req = http.Request('POST', uri);
    req.headers['accept'] = 'application/json';
    req.headers['user-agent'] = _agent;
    req.headers['content-type'] =
        'application/x-www-form-urlencoded; charset=utf-8';
    req.body = 'socket_id=${Uri.encodeQueryComponent(socketId)}'
        '&channel_name=${Uri.encodeQueryComponent(channel)}';
    final streamed = await req.send().timeout(_timeout);
    final response = await http.Response.fromStream(streamed);
    debugPrint('[pusher] auth $id -> ${response.statusCode}');
    dynamic decoded;
    try {
      decoded = jsonDecode(utf8.decode(response.bodyBytes));
    } catch (_) {
      throw ApiException('Не удалось авторизовать канал чата.');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException('Не удалось авторизовать канал чата.',
          status: response.statusCode);
    }
    final map = decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    if (map == null) {
      throw ApiException('Не удалось авторизовать канал чата.');
    }
    final directAuth = map['auth'];
    final dataMap =
        map['data'] is Map ? asMap(map['data']) : <String, dynamic>{};
    final auth = directAuth is String && directAuth.isNotEmpty
        ? directAuth
        : text(dataMap, ['auth']);
    if (auth.isEmpty) {
      throw ApiException('Сервер не выдал подпись канала.');
    }
    final channelData = map['channel_data'] ?? dataMap['channel_data'];
    return (
      auth: auth,
      channelData: channelData == null ? null : '$channelData',
    );
  }

  static Future<bool> ping() async {
    try {
      await _call(base, '/ping', auth: false);
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<Map<String, dynamic>> status() async =>
      _map(await _api('/status'), 'Не удалось прочитать статус.');

  static Future<List<dynamic>> notifications({
    int limit = 50,
    String? type,
    Object? lastId,
  }) async =>
      listPayload(await _api('/notifications',
          query: _clean({
            'limit': limit,
            'type': type,
            'last_notification_id': lastId,
          })));

  // ---------- пользователи и профиль ----------

  static Future<Map<String, dynamic>> me() async =>
      _map(await _api('/users/self'), 'Не удалось прочитать профиль.');

  static Future<Map<String, dynamic>> user(String nickname) async =>
      _map(await _api('/users/${_seg(nickname)}'), 'Профиль не найден.');

  static Future<List<dynamic>> searchUsers(String query,
          {int limit = 30, int offset = 0}) async =>
      listPayload(await _api('/users', query: {
        'q': query,
        'limit': limit,
        'offset': offset,
      }));

  static Future<void> editProfile({
    required String name,
    required String nickname,
    required String about,
    required String url,
    String? avatar,
  }) async {
    // Сервер игнорирует тело PUT /users/self (form/multipart/JSON), поэтому
    // передаём поля в query-строке — так профиль и аватар реально
    // сохраняются. Пустое поле url отправляем явно, чтобы его можно было
    // очистить; avatar не отправляем, если он не менялся.
    await _api('/users/self', method: 'PUT', query: {
      'name': name,
      'nickname': nickname,
      'about': about,
      'url': url,
      if (avatar != null && avatar.isNotEmpty) 'avatar': avatar,
    });
  }

  static Future<void> updateAvatar(String avatarUrl) async {
    await _api('/users/self', method: 'PUT', query: {'avatar': avatarUrl});
  }

  static Future<void> follow(Object userId) =>
      _voidApi('/users/${_seg(userId)}/follow', method: 'POST');

  static Future<void> unfollow(Object userId) =>
      _voidApi('/users/${_seg(userId)}/follow', method: 'DELETE');

  static Future<List<dynamic>> followers(Object userId,
          {int limit = 10, Object? offsetId}) async =>
      listPayload(await _api('/followers/${_seg(userId)}', query: {
        'id': userId,
        'limit': limit,
        'offset_id': offsetId,
      }));

  static Future<List<dynamic>> following(Object userId,
          {int limit = 10, Object? offsetId}) async =>
      listPayload(await _api('/follow/${_seg(userId)}', query: {
        'id': userId,
        'limit': limit,
        'offset_id': offsetId,
      }));

  static Future<void> favoriteUser(Object userId) =>
      _voidApi('/users/${_seg(userId)}/favorite', method: 'POST');

  static Future<void> unfavoriteUser(Object userId) =>
      _voidApi('/users/${_seg(userId)}/favorite', method: 'DELETE');

  static Future<void> blockUser(Object userId) =>
      _voidApi('/users/${_seg(userId)}/block', method: 'POST');

  static Future<void> unblockUser(Object userId) =>
      _voidApi('/users/${_seg(userId)}/block', method: 'DELETE');

  static Future<List<dynamic>> blockedUsers() async =>
      listPayload(await _api('/users/blocked'));

  static Future<void> complaintUser(Object userId, {int type = 1}) =>
      _voidApi('/users/${_seg(userId)}/complaint',
          method: 'POST', query: {'type': type});

  // ---------- лента и публикации ----------

  /// Лента: `warm` — тёплое (по умолчанию), `own` — своё, `new` — новое,
  /// `hell` — неизведанное, `grustober` — Грустябрь.
  ///
  /// Возвращает страницу вместе с курсором `last_post_id` из ответа сервера:
  /// для `warm`/`new` это timestamp последней записи, для `own`/`hell`/
  /// `grustober` — id записи. Передавать его обратно нужно в `offset_post_id`.
  static Future<({List<dynamic> items, Object? lastPostId})> feedPage({
    int limit = 20,
    String tab = 'warm',
    Object? offsetPostId,
  }) async {
    final query = <String, Object?>{'limit': limit};
    switch (tab) {
      case 'own':
        query['my'] = 1;
      case 'new':
        query['new'] = 1;
      case 'hell':
        query['my'] = 2;
        query['hell'] = 1;
      case 'grustober':
        query['grustober'] = 1;
      default:
        query['my'] = 0;
    }
    if (offsetPostId != null) query['offset_post_id'] = offsetPostId;
    final map = await _api('/posts', query: query);
    final cursor = pick(map, ['last_post_id', 'lastPostId']);
    final numericCursor = cursor == null ? null : int.tryParse('$cursor');
    return (
      items: listPayload(map),
      lastPostId: numericCursor != null && numericCursor == 0
          ? null
          : (numericCursor ?? cursor),
    );
  }

  static Future<List<dynamic>> feed({
    int limit = 20,
    String tab = 'warm',
    Object? offsetPostId,
  }) async =>
      (await feedPage(
        limit: limit,
        tab: tab,
        offsetPostId: offsetPostId,
      ))
          .items;

  static Future<List<dynamic>> favoritePosts(
          {int limit = 20, int offset = 0}) async =>
      listPayload(await _api('/posts', query: {
        'fav': 1,
        'limit': limit,
        'offset': offset,
      }));

  static Future<List<dynamic>> userPosts(Object userId,
          {int limit = 20, int offset = 0}) async =>
      listPayload(await _api('/posts', query: {
        'id_user': userId,
        'limit': limit,
        'offset': offset,
      }));

  static Future<List<dynamic>> circlePosts(Object circleId,
          {int limit = 20, int offset = 0}) async =>
      listPayload(await _api('/posts', query: {
        'id_circle': circleId,
        'limit': limit,
        'offset': offset,
      }));

  static Future<List<dynamic>> searchPosts(String query,
          {int limit = 20, int offset = 0}) async =>
      listPayload(await _api('/posts', query: {
        'q': query,
        'limit': limit,
        'offset': offset,
      }));

  static Future<Map<String, dynamic>> postByUrl(String url) async =>
      _map(await _api('/p/${_seg(url)}'), 'Публикация не найдена.');

  static Future<void> publish({
    required String text,
    List<String> images = const [],
    int filter = 0,
    Object? circleId = 0,
    bool circleOnly = false,
  }) =>
      _voidApi('/posts', method: 'POST', form: {
        'filter': filter,
        'text': text,
        if (images.isNotEmpty) 'media': images,
        'id_circle': circleId ?? 0,
        'circle_only': circleOnly ? 1 : 0,
      });

  // Тело PUT-запроса сервер не разбирает, поэтому поля передаём в query.
  static Future<void> editPost(Object id, String text) =>
      _voidApi('/posts/${_seg(id)}', method: 'PUT', query: {'text': text});

  static Future<void> deletePost(Object id) =>
      _voidApi('/posts/${_seg(id)}', method: 'DELETE');

  static Future<void> likePost(Object id) =>
      _voidApi('/posts/${_seg(id)}/like', method: 'POST');

  static Future<void> unlikePost(Object id) =>
      _voidApi('/posts/${_seg(id)}/like', method: 'DELETE');

  static Future<void> favoritePost(Object id) =>
      _voidApi('/posts/${_seg(id)}/favorite', method: 'POST');

  static Future<void> unfavoritePost(Object id) =>
      _voidApi('/posts/${_seg(id)}/favorite', method: 'DELETE');

  static Future<void> repostPost(Object id, {String comment = ''}) async {
    await _apiJson('/posts/${_seg(id)}/repost', {
      'repost_comment': comment,
    });
  }

  static Future<List<dynamic>> postLikes(Object id,
          {int limit = 50, int offset = 0}) async =>
      listPayload(await _api('/posts/${_seg(id)}/likes', query: {
        'id': id,
        'limit': limit,
        'offset': offset,
      }));

  static Future<void> viewPost(Object id) =>
      _voidApi('/posts/${_seg(id)}/view', method: 'POST', form: {'web': 1});

  static Future<void> complaintPost(Object id, {int type = 1}) =>
      _voidApi('/posts/${_seg(id)}/complaint',
          method: 'POST', query: {'type': type});

  // ---------- комментарии к публикациям ----------

  static Future<List<dynamic>> comments(Object postId,
          {Object? lastCommentId}) async =>
      listPayload(await _api('/posts/${_seg(postId)}/comments',
          query: _clean({
            'id': postId,
            'last_comment_id': lastCommentId,
          })));

  static Future<void> addComment(Object postId, String text,
          {Object replyTo = 0}) =>
      _voidApi('/posts/${_seg(postId)}/comments', method: 'POST', form: {
        'comment': text,
        'reply_to': replyTo,
        'privated': 0,
      });

  static Future<void> deleteComment(Object id) =>
      _voidApi('/posts/comments/${_seg(id)}', method: 'DELETE');

  static Future<void> editComment(Object id, String text) =>
      _voidApi('/comments/${_seg(id)}',
          method: 'PUT', query: {'comment': text});

  static Future<void> likeComment(Object id) =>
      _voidApi('/comments/${_seg(id)}/like', method: 'POST');

  static Future<void> unlikeComment(Object id) =>
      _voidApi('/comments/${_seg(id)}/like', method: 'DELETE');

  static Future<List<dynamic>> commentReplies(Object postId, Object replyId,
          {Object? lastCommentId}) async =>
      listPayload(
          await _api('/posts/${_seg(postId)}/commentsreply/${_seg(replyId)}',
              query: _clean({
                'id': postId,
                'replay_id': replyId,
                'last_comment_id': lastCommentId,
              })));

  static Future<void> complaintComment(Object id, {int type = 1}) =>
      _voidApi('/posts/comments/${_seg(id)}/complaint',
          method: 'POST', query: {'type': type});

  // ---------- секреты ----------

  static Future<List<dynamic>> secrets({
    int limit = 20,
    int offset = 0,
    Object? offsetPostId,
    String? q,
    int? notall,
    String? sort,
  }) async =>
      listPayload(await _api('/secrets',
          query: _clean({
            'limit': limit,
            'notall': notall ?? 1,
            if (offset > 0) 'offset': offset,
            'offset_post_id': offsetPostId,
            'q': q,
            'sort': sort,
          })));

  static Future<List<dynamic>> favoriteSecrets(
          {int limit = 20, int offset = 0}) async =>
      listPayload(await _api('/secrets', query: {
        'fav': 1,
        'limit': limit,
        'offset': offset,
      }));

  static Future<Map<String, dynamic>> publishSecret(
    String secret, {
    bool commentOff = false,
    List<String> tags = const [],
  }) async {
    final response = await _api('/secrets', method: 'POST', form: {
      'secret': secret,
      'comment_off': commentOff ? 1 : 0,
      if (tags.isNotEmpty) 'tags': tags,
    });
    final data = payload(response);
    return data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};
  }

  static Future<Map<String, dynamic>> secretByUrl(String url) async =>
      _map(await _api('/s/${_seg(url)}'), 'Секрет не найден.');

  static Future<List<dynamic>> secretTags({String? q}) async =>
      listPayload(await _api('/secrets/tags', query: _clean({'q': q})));

  static Future<void> likeSecret(Object id) =>
      _voidApi('/secrets/${_seg(id)}/like', method: 'POST');

  static Future<void> unlikeSecret(Object id) =>
      _voidApi('/secrets/${_seg(id)}/like', method: 'DELETE');

  static Future<void> favoriteSecret(Object id) =>
      _voidApi('/secrets/${_seg(id)}/favorite', method: 'POST');

  static Future<void> unfavoriteSecret(Object id) =>
      _voidApi('/secrets/${_seg(id)}/favorite', method: 'DELETE');

  static Future<void> repostSecret(Object id, {String comment = ''}) async {
    await _apiJson('/secrets/${_seg(id)}/repost', {
      'repost_comment': comment,
    });
  }

  static Future<void> viewSecret(Object id) =>
      _voidApi('/secrets/${_seg(id)}/view',
          method: 'POST', form: {'web': 1}, query: {'web': 1});

  static Future<void> complaintSecret(Object id, {int type = 1}) =>
      _voidApi('/secrets/${_seg(id)}/complaint',
          method: 'POST', query: {'type': type});

  static Future<List<dynamic>> secretComments(Object secretId,
          {Object? lastCommentId}) async =>
      listPayload(await _api('/secrets/${_seg(secretId)}/comments',
          query: _clean({
            'id': secretId,
            'last_comment_id': lastCommentId,
          })));

  static Future<void> addSecretComment(Object secretId, String text,
          {Object replyTo = 0}) =>
      _voidApi('/secrets/${_seg(secretId)}/comments', method: 'POST', form: {
        'comment': text,
        'reply_to': replyTo,
      });

  static Future<void> deleteSecretComment(Object id) =>
      _voidApi('/secrets/comments/${_seg(id)}', method: 'DELETE');

  static Future<void> editSecretComment(Object id, String text) =>
      _voidApi('/secrets/comments/${_seg(id)}',
          method: 'PUT', query: {'comment': text});

  static Future<void> likeSecretComment(Object id) =>
      _voidApi('/scomments/${_seg(id)}/like', method: 'POST');

  static Future<void> unlikeSecretComment(Object id) =>
      _voidApi('/scomments/${_seg(id)}/like', method: 'DELETE');

  static Future<List<dynamic>> secretCommentReplies(
          Object secretId, Object replyId, {Object? lastCommentId}) async =>
      listPayload(await _api(
          '/secrets/${_seg(secretId)}/commentsreply/${_seg(replyId)}',
          query: _clean({
            'id': secretId,
            'replay_id': replyId,
            'last_comment_id': lastCommentId,
          })));

  static Future<void> complaintSecretComment(Object id, {int type = 1}) =>
      _voidApi('/secrets/comments/${_seg(id)}/complaint',
          method: 'POST', query: {'type': type});

  // ---------- кружки и сообщения ----------

  static Future<List<dynamic>> dialogs({
    int limit = 20,
    int type = 0,
    String? q,
    bool my = false,
    Object? lastMsgTime,
  }) async =>
      listPayload(await _msg('/dialogs',
          query: _clean({
            'type': type,
            'limit': limit,
            'q': q,
            'my': my ? 1 : null,
            'last_msg_time': lastMsgTime,
          })));

  static Future<List<dynamic>> reactions() async =>
      listPayload(await _api('/reactions'));

  static Future<List<dynamic>> circleList({
    int limit = 10,
    int? type,
    bool own = false,
    String? q,
    Object? lastCircleId,
  }) async =>
      listPayload(await _api('/circles',
          query: _clean({
            'type': type,
            'own': own ? 1 : null,
            'limit': limit,
            'q': q,
            'last_circle_id': lastCircleId,
          })));

  static Future<List<dynamic>> circleTags() async =>
      listPayload(await _api('/circles/tags'));

  static Future<Map<String, dynamic>> circle(Object id) async =>
      _map(await _api('/circles/${_seg(id)}'), 'Кружок не найден.');

  static Future<List<dynamic>> circleUsers(Object id,
          {int limit = 50, int offset = 0, String? q}) async =>
      listPayload(await _api('/circles/${_seg(id)}/users',
          query: _clean({
            'limit': limit,
            'offset': offset,
            'q': q,
          })));

  static Future<Map<String, dynamic>> createCircle(
      Map<String, Object?> data) async {
    final response = await _api('/circles', method: 'POST', form: data);
    final result = payload(response);
    return result is Map
        ? Map<String, dynamic>.from(result)
        : <String, dynamic>{};
  }

  static Future<Map<String, dynamic>> updateCircle(
      Object id, Map<String, Object?> data) async {
    final response = await _api('/circles/${_seg(id)}',
        method: 'PUT', query: {...data, 'id': id});
    final result = payload(response);
    return result is Map
        ? Map<String, dynamic>.from(result)
        : <String, dynamic>{};
  }

  static Future<void> deleteCircle(Object id) =>
      _voidApi('/circles/${_seg(id)}', method: 'DELETE');

  static Future<void> enjoyCircle(Object id) =>
      _voidApi('/circles/${_seg(id)}/enjoy', method: 'POST', form: {'id': id});

  static Future<void> leaveCircle(Object id) =>
      _voidApi('/circles/${_seg(id)}/left', method: 'POST', form: {'id': id});

  static Future<void> requestCircle(Object id, String request) =>
      _voidApi('/circles/${_seg(id)}/request',
          method: 'POST', form: {'id': id, 'request': request});

  static Future<List<dynamic>> circleRequests(Object id) async =>
      listPayload(await _api('/circles/${_seg(id)}/requests'));

  static Future<void> answerCircleRequest(
    Object circleId,
    Object requestId, {
    required Object result,
  }) =>
      _voidApi(
        '/circles/${_seg(circleId)}/request/${_seg(requestId)}',
        method: 'PUT',
        query: {'result': result},
      );

  static Future<void> circleNotifications(Object id, bool enabled) =>
      _voidApi('/circles/${_seg(id)}/notifications',
          method: 'PUT', query: {'id': id, 'notifications': enabled ? 1 : 0});

  static Future<void> circlePostsView(Object id, bool enabled) =>
      _voidApi('/circles/${_seg(id)}/posts',
          method: 'PUT', query: {'id': id, 'posts_view': enabled ? 1 : 0});

  static Future<void> pinCircle(Object id, bool pinned) =>
      _voidMsg('/circles/${_seg(id)}/pin',
          method: 'PUT', query: {'pinned': pinned ? 1 : 0});

  static Future<void> reportCircle(Object id, {int type = 1}) =>
      _voidApi('/circles/${_seg(id)}/complaint',
          method: 'POST', form: {'id': id, 'type': type});

  static Future<List<dynamic>> circleMessages(Object id,
          {int limit = 50, Object? lastMsgId}) async =>
      listPayload(await _msg('/circles/${_seg(id)}/messages',
          query: _clean({
            'id': id,
            'limit': limit,
            'last_msg_id': lastMsgId,
          })));

  /// Отправка сообщения в кружок или личную переписку.
  ///
  /// Как и на сайте: путь и `id` — это id кружка/диалога (0 для нового
  /// личного чата), `id_user` — id получателя только для нового чата.
  /// Возвращает payload ответа (там может быть `id_circle` нового диалога).
  static Future<Map<String, dynamic>> sendMessage(
    Object circleId,
    String text, {
    Object replyTo = 0,
    Object? recipientId,
    List<Map<String, Object?>> attachments = const [],
  }) async {
    final target =
        circleId is num ? circleId.toInt() : int.tryParse('$circleId') ?? 0;
    final body = <String, Object?>{
      'id': target,
      'message': text,
      'reply_to': replyTo,
      'my': 1,
      'id_user': recipientId ?? 0,
      'reply_msg': <String, Object?>{},
      'attachments': attachments,
      'reactions': <Object?>[],
      'created_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
    };
    // Возвращаем весь ответ: сайт берёт id нового диалога из id_circle
    // на верхнем уровне, а не из data.
    return _msgJson('/circles/${_seg(target)}/messages', body);
  }

  static Future<void> complaintMessage(Object id, {int type = 1}) =>
      _voidMsg('/circles/message/${_seg(id)}/complaint',
          method: 'POST', form: {'id': id, 'type': type});

  static Future<void> editMessage(Object id, String text) =>
      _voidMsg('/circles/message/${_seg(id)}',
          method: 'PUT', query: {'id': id, 'message': text});

  static Future<void> deleteMessage(Object id) =>
      _voidMsg('/circles/message/${_seg(id)}', method: 'DELETE');

  static Future<void> sendReaction(
    Object messageId,
    Object reactionId,
  ) async {
    // msg-хаб, как и сайт, принимает реакцию только JSON-телом.
    final messageValue = int.tryParse('$messageId') ?? messageId;
    final reactionValue = int.tryParse('$reactionId') ?? reactionId;
    await _msgJson(
      '/messages/${_seg(messageId)}/reaction/${_seg(reactionId)}',
      {
        'message_id': messageValue,
        'reaction_id': reactionValue,
      },
    );
  }

  static Future<void> clearReaction(Object messageId) =>
      _voidMsg('/messages/${_seg(messageId)}/reaction', method: 'DELETE');

  static Future<void> setRead(Object circleId) =>
      _voidMsg('/circles/${_seg(circleId)}/read',
          method: 'POST', form: {'id': circleId});

  static Future<void> clearChat(Object circleId) =>
      _voidApi('/circles/${_seg(circleId)}/messages', method: 'DELETE');

  // ---------- загрузка изображений ----------

  /// POST media/cors.php — возвращает URL загруженного фото.
  static Future<String> uploadPhoto(XFile photo) async {
    final response = await _upload(media, photo);
    final url = _mediaUrl(payload(response));
    if (url.isEmpty) {
      throw ApiException('Сервис загрузки не вернул ссылку на фото.');
    }
    return url;
  }

  /// POST media/cors_msg.php — возвращает `{url, h, w}` для вложения чата.
  static Future<Map<String, dynamic>> uploadMessagePhoto(
    XFile photo, {
    void Function(int sent, int total)? onProgress,
  }) async {
    final response = await _upload(mediaMsg, photo, onProgress: onProgress);
    final data = payload(response);
    final url = _mediaUrl(data);
    if (url.isEmpty) {
      throw ApiException('Сервис загрузки не вернул ссылку на изображение.');
    }
    return {
      'url': url,
      'h': response['h'],
      'w': response['w'],
    };
  }

  /// POST media/cors_msg.php с готовыми байтами (например, стикером VK).
  static Future<Map<String, dynamic>> uploadMessagePhotoBytes(
    List<int> bytes, {
    String filename = 'image.png',
    void Function(int sent, int total)? onProgress,
  }) async {
    final response =
        await _uploadBytes(mediaMsg, bytes, filename, onProgress: onProgress);
    final data = payload(response);
    final url = _mediaUrl(data);
    if (url.isEmpty) {
      throw ApiException('Сервис загрузки не вернул ссылку на изображение.');
    }
    return {
      'url': url,
      'h': response['h'],
      'w': response['w'],
    };
  }

  static bool _isFormatError(Object error) {
    final value = error.toString().toLowerCase();
    return value.contains('format') ||
        value.contains('формат') ||
        value.contains('wrong type') ||
        value.contains('неверный тип') ||
        value.contains('тип файла') ||
        value.contains('extension') ||
        value.contains('расширен');
  }

  static bool _isTooBigError(Object error) {
    final value = error.toString().toLowerCase();
    return value.contains('too big') || value.contains('слишком больш');
  }

  static String _audioUploadUrl(dynamic data) {
    final direct = _mediaUrl(data);
    if (direct.isNotEmpty) return direct;
    if (data is Map) {
      for (final key in const ['url', 'src', 'link', 'file', 'path']) {
        final value = _mediaUrl(data[key]);
        if (value.isNotEmpty) return value;
      }
    }
    return '';
  }

  /// Загрузка аудио и голосовых сообщений.
  ///
  /// `cors_msg.php` принимает только изображения и отвечает `wrong format`
  /// на аудио, поэтому звук загружается через отдельные загрузчики:
  /// сначала `cors_sound.php`, затем общий `cors.php` (если первый не
  /// принимает файл). Если сервер не принимает расширение/тип m4a,
  /// пробуются варианты имени mp3 и ogg с тем же содержимым.
  static Future<Map<String, dynamic>> uploadMessageAudio(
    List<int> bytes, {
    String filename = 'voice.m4a',
  }) async {
    final names = <String>[
      filename,
      if (filename != 'voice.mp3') 'voice.mp3',
      if (filename != 'voice.ogg') 'voice.ogg',
    ];
    Object? lastError;
    for (final endpoint in const [mediaSound, media]) {
      for (final name in names) {
        try {
          final response = await _uploadBytes(endpoint, bytes, name);
          final url = _audioUploadUrl(payload(response));
          if (url.isEmpty) {
            throw ApiException('Сервис загрузки не вернул ссылку на аудио.');
          }
          return {'url': url};
        } catch (e) {
          lastError = e;
          if (!_isFormatError(e)) rethrow;
        }
      }
    }
    throw lastError ?? ApiException('Не удалось загрузить аудио.');
  }

  /// Загрузка видео из галереи для отправки в чат.
  ///
  /// Отдельного видеозагрузчика у сервера нет: `cors.php` и `cors_msg.php`
  /// принимают только изображения и отвечают `Wrong format.` на mp4.
  /// Проверено на живом сервере: `cors_sound.php` принимает mp4-файл,
  /// если он назван `video.m4a` с типом `audio/mp4`, и сохраняет его байты
  /// без изменений. Поэтому сначала пробуем этот вариант (клиент всё равно
  /// отправляет ссылку с пометкой `#video`, а плеер определяет формат по
  /// содержимому). Если сервер изменит правила, пробуем обычное имя
  /// `video.mp4` на `cors_sound.php` и `cors.php`.
  static Future<Map<String, dynamic>> uploadMessageVideo(
    List<int> bytes, {
    String filename = 'video.mp4',
    void Function(int sent, int total)? onProgress,
  }) async {
    final attempts = <({String endpoint, String name, bool asVideo})>[
      // Рабочий способ: mp4 под аудио-именем на звуковом загрузчике.
      (endpoint: mediaSound, name: 'video.m4a', asVideo: false),
      // Запасные варианты, если сервер начнёт принимать видео напрямую.
      (endpoint: mediaSound, name: 'video.mp4', asVideo: true),
      (endpoint: media, name: 'video.mp4', asVideo: true),
    ];
    Object? lastError;
    for (final attempt in attempts) {
      try {
        final response = await _uploadBytes(
          attempt.endpoint,
          bytes,
          attempt.name,
          video: attempt.asVideo,
          timeout: const Duration(seconds: 300),
          onProgress: onProgress,
        );
        final url = _audioUploadUrl(payload(response));
        if (url.isEmpty) {
          throw ApiException('Сервис загрузки не вернул ссылку на видео.');
        }
        return {'url': url};
      } catch (e) {
        lastError = e;
        if (e is ApiException && e.unauthorized) rethrow;
        if (e is ApiException && _isTooBigError(e)) {
          throw ApiException(
            'Видео слишком большое: сервер принимает файлы до 20 МБ.',
          );
        }
        // Сетевые ошибки не лечатся сменой адреса или имени файла.
        if (e is! ApiException) rethrow;
      }
    }
    throw lastError ?? ApiException('Не удалось загрузить видео.');
  }
}

/// Multipart-запрос с уведомлением о прогрессе отправки байтов.
class _ProgressMultipartRequest extends http.MultipartRequest {
  _ProgressMultipartRequest(super.method, super.url, {this.onProgress});

  final void Function(int sent, int total)? onProgress;

  @override
  http.ByteStream finalize() {
    final stream = super.finalize();
    final callback = onProgress;
    if (callback == null) return stream;
    final total = contentLength;
    var sent = 0;
    return http.ByteStream(
      stream.transform(
        StreamTransformer<List<int>, List<int>>.fromHandlers(
          handleData: (data, sink) {
            sent += data.length;
            try {
              callback(sent, total);
            } catch (_) {}
            sink.add(data);
          },
        ),
      ),
    );
  }
}
