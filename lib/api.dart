import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

/// Ошибка, которую вернул сервер или которая возникла при разборе ответа.
class ApiException implements Exception {
  ApiException(this.message, {this.status});
  final String message;
  final int? status;

  bool get isAuth => status == 401 || status == 403;

  @override
  String toString() => message;
}

/// Клиент API Грустнограма.
///
/// Маршруты и формат запросов (form-urlencoded, заголовок `access-token`)
/// сверены со сторонним Python-клиентом herma123/grustnogramPythonAPI.
/// Официальной спецификации нет. Методы, помеченные «не подтверждено»,
/// в том клиенте отсутствуют и могут не работать.
class Api {
  static const base = 'https://api.grustnogram.ru';
  static const msgBase = 'https://msg.grustnogram.ru';
  static const media = 'https://media.grustnogram.ru/cors.php';
  static const storage = FlutterSecureStorage();
  static const _timeout = Duration(seconds: 30);
  static const _agent = 'GrustnogramNeo/0.5';

  // ---------- низкий уровень ----------

  static String _form(Map<String, Object?> data) {
    final out = <String, Object>{};
    data.forEach((key, value) {
      if (value == null) return;
      if (value is Iterable) {
        out[key] = value.map((e) => e.toString()).toList();
      } else {
        out[key] = value.toString();
      }
    });
    return Uri(queryParameters: out).query;
  }

  static Map<String, dynamic> _decode(http.Response r) {
    dynamic decoded;
    try {
      decoded = jsonDecode(utf8.decode(r.bodyBytes));
    } catch (_) {
      throw ApiException(
        'Сервер вернул непонятный ответ (${r.statusCode}).',
        status: r.statusCode,
      );
    }
    final ok = r.statusCode >= 200 && r.statusCode < 300;
    String? serverError;
    if (decoded is Map) {
      // Поле message считаем ошибкой только при неуспешном HTTP-статусе.
      final fields = ok ? ['err_msg', 'error'] : ['err_msg', 'error', 'message'];
      for (final field in fields) {
        final raw = decoded[field];
        final messages = <String>[];
        if (raw is List) {
          messages.addAll(raw.whereType<String>());
        } else if (raw is String) {
          messages.add(raw);
        }
        final clean = messages
            .map((m) => m.trim())
            .where((m) => m.isNotEmpty && m.toLowerCase() != 'null')
            .toList();
        if (clean.isNotEmpty) {
          serverError = clean.join('\n');
          break;
        }
      }
    }
    if (!ok) {
      throw ApiException(
        serverError ?? 'Ошибка сервера ${r.statusCode}.',
        status: r.statusCode,
      );
    }
    if (serverError != null) {
      throw ApiException(serverError, status: r.statusCode);
    }
    return decoded is Map<String, dynamic> ? decoded : {'data': decoded};
  }

  static Future<Map<String, dynamic>> _call(
    String host,
    String path, {
    String method = 'GET',
    Map<String, Object?>? form,
    Map<String, String>? query,
    bool auth = true,
  }) async {
    var uri = Uri.parse('$host$path');
    if (query != null && query.isNotEmpty) {
      uri = uri.replace(queryParameters: {...uri.queryParameters, ...query});
    }
    final req = http.Request(method, uri);
    req.headers['accept'] = 'application/json';
    req.headers['user-agent'] = _agent;
    if (auth) {
      final token = await storage.read(key: 'access_token');
      if (token != null) req.headers['access-token'] = token;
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
    Map<String, String>? query,
  }) =>
      _call(base, path, method: method, form: form, query: query);

  static Future<Map<String, dynamic>> _msg(
    String path, {
    String method = 'GET',
    Map<String, Object?>? form,
    Map<String, String>? query,
  }) =>
      _call(msgBase, path, method: method, form: form, query: query);

  static dynamic payload(Map<String, dynamic> response) =>
      response.containsKey('data') ? response['data'] : response;

  static List<dynamic> listPayload(Map<String, dynamic> response) {
    final d = payload(response);
    if (d is List) return d;
    if (d is Map) {
      for (final k in [
        'posts', 'items', 'users', 'comments', 'notifications',
        'followers', 'circles', 'messages', 'dialogs', 'results', 'data',
      ]) {
        if (d[k] is List) return d[k] as List;
      }
    }
    return [];
  }

  static Map<String, dynamic> _map(Map<String, dynamic> response, String error) {
    final d = payload(response);
    if (d is! Map) throw ApiException(error);
    return Map<String, dynamic>.from(d);
  }

  // ---------- сессия ----------

  static Future<bool> hasToken() async =>
      (await storage.read(key: 'access_token')) != null;

  static Future<void> login(String email, String password) async {
    final response = await _call(
      base,
      '/sessions',
      method: 'POST',
      query: {'v': '2'},
      form: {'email': email, 'password': password},
      auth: false,
    );
    final data = response['data'] ?? response;
    final token = data is Map ? data['access_token'] : null;
    if (token is! String ||
        token.trim().isEmpty ||
        token.trim().toLowerCase() == 'null') {
      throw ApiException('Сервер не вернул токен авторизации.');
    }
    await storage.write(key: 'access_token', value: token);
  }

  static Future<void> logout() => storage.delete(key: 'access_token');

  // ---------- профиль и пользователи ----------

  static Future<Map<String, dynamic>> me() async =>
      _map(await _api('/users/self'), 'Не удалось прочитать профиль.');

  static Future<Map<String, dynamic>> user(String nickname) async =>
      _map(await _api('/users/${Uri.encodeComponent(nickname)}'),
          'Профиль не найден.');

  static Future<void> editProfile({
    required String name,
    required String nickname,
    required String about,
    required String url,
  }) async {
    await _api('/users/self', method: 'PUT', form: {
      'name': name,
      'nickname': nickname,
      'about': about,
      'url': url,
    });
  }

  static Future<void> follow(Object userId) async =>
      _api('/users/$userId/follow', method: 'POST');

  static Future<void> unfollow(Object userId) async =>
      _api('/users/$userId/follow', method: 'DELETE');

  static Future<List<dynamic>> followers(Object userId, {int limit = 200}) async =>
      listPayload(await _api('/followers/$userId',
          query: {'limit': '$limit', 'id': '$userId'}));

  static Future<List<dynamic>> following(Object userId, {int limit = 200}) async =>
      listPayload(await _api('/follow/$userId',
          query: {'limit': '$limit', 'id': '$userId'}));

  // ---------- лента и публикации ----------

  static Future<List<dynamic>> feed({int limit = 20, String type = 'new'}) async =>
      listPayload(await _api('/posts', query: {type: '1', 'limit': '$limit'}));

  static Future<Map<String, dynamic>> status() async =>
      _map(await _api('/status'), 'Не удалось прочитать статус.');

  static Future<List<dynamic>> notifications() async =>
      listPayload(await _api('/notifications'));

  static Future<String> uploadPhoto(XFile photo) async {
    final token = await storage.read(key: 'access_token');
    if (token == null) {
      throw ApiException('Сессия завершена. Войдите снова.', status: 401);
    }
    final req = http.MultipartRequest('POST', Uri.parse(media));
    req.headers.addAll({
      'accept': 'application/json, text/plain, */*',
      'user-agent': _agent,
      'access-token': token,
    });
    req.files.add(http.MultipartFile.fromBytes(
      'file',
      await photo.readAsBytes(),
      filename: photo.name.isEmpty ? 'photo.jpg' : photo.name,
    ));
    final streamed = await req.send().timeout(const Duration(seconds: 90));
    final response = await http.Response.fromStream(streamed);
    final d = payload(_decode(response));
    if (d is! String || d.isEmpty) {
      throw ApiException('Сервис загрузки не вернул ссылку на фото.');
    }
    return d;
  }

  static Future<void> publish(String imageUrl, String caption) async =>
      _api('/posts', method: 'POST', form: {
        'filter': 0,
        'text': caption,
        'media': [imageUrl],
        'id_circle': 0,
        'circle_only': 0,
      });

  static Future<void> deletePost(Object id) async =>
      _api('/posts/$id', method: 'DELETE');

  static Future<void> likePost(Object id) async =>
      _api('/posts/$id/like', method: 'POST');

  static Future<void> unlikePost(Object id) async =>
      _api('/posts/$id/like', method: 'DELETE');

  static Future<void> favoritePost(Object id) async =>
      _api('/posts/$id/favorite', method: 'POST');

  static Future<void> unfavoritePost(Object id) async =>
      _api('/posts/$id/favorite', method: 'DELETE');

  static Future<void> repostPost(Object id) async =>
      _api('/posts/$id/repost', method: 'POST');

  // ---------- комментарии ----------

  /// Не подтверждено: в Python-клиенте нет чтения комментариев.
  static Future<List<dynamic>> comments(Object postId) async =>
      listPayload(await _api('/posts/$postId/comments'));

  static Future<void> addComment(Object postId, String text,
          {Object replyTo = 0}) async =>
      _api('/posts/$postId/comments', method: 'POST', form: {
        'comment': text,
        'reply_to': replyTo,
        'privated': 0,
        'attachments': <String>[],
      });

  static Future<void> deleteComment(Object id) async =>
      _api('/posts/comments/$id', method: 'DELETE');

  static Future<void> likeComment(Object id) async =>
      _api('/comments/$id/like', method: 'POST');

  static Future<void> unlikeComment(Object id) async =>
      _api('/comments/$id/like', method: 'DELETE');

  // ---------- «Кружки» и сообщения ----------

  static Future<List<dynamic>> dialogs({int limit = 100}) async =>
      listPayload(await _msg('/dialogs', query: {'type': '0', 'limit': '$limit'}));

  static Future<List<dynamic>> circleMessages(Object circleId,
          {int limit = 50}) async =>
      listPayload(await _msg('/circles/$circleId/messages',
          query: {'id': '$circleId', 'limit': '$limit'}));

  static Future<void> sendMessage(Object circleId, String text,
          {Object replyTo = 0}) async =>
      _msg('/circles/$circleId/messages', method: 'POST', form: {
        'attachments': <String>[],
        'message': text,
        'my': 1,
        'id': circleId,
        'id_user': 0,
        'reactions': <String>[],
        'reply_to': replyTo,
      });

  static Future<void> deleteMessage(Object id) async =>
      _msg('/circles/message/$id', method: 'DELETE');
}
