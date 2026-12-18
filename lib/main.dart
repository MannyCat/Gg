import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:google_fonts/google_fonts.dart';

const ink = Color(0xFF090909);
const panel = Color(0xFF151515);
const muted = Color(0xFF929292);

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: ink, statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: ink,
    systemNavigationBarIconBrightness: Brightness.light,
  ));
  runApp(const NeoApp());
}

class NeoApp extends StatelessWidget {
  const NeoApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Grustnogram Neo', debugShowCheckedModeBanner: false,
    theme: ThemeData(
      brightness: Brightness.dark, scaffoldBackgroundColor: ink,
      colorScheme: const ColorScheme.dark(primary: Colors.white, surface: panel),
      textTheme: GoogleFonts.manropeTextTheme(ThemeData.dark().textTheme),
      useMaterial3: true, splashFactory: InkSparkle.splashFactory,
      appBarTheme: const AppBarTheme(backgroundColor: ink, surfaceTintColor: Colors.transparent),
    ),
    home: const Gate(),
  );
}

class Api {
  static const base = 'https://api.grustnogram.ru';
  static const media = 'https://media.grustnogram.ru/cors.php';
  static const storage = FlutterSecureStorage();

  static List<String> _fieldNames(Object? value) {
    if (value is! Map) return [];
    final names = value.keys.map((key) => key.toString()).toList();
    names.sort();
    return names;
  }

  static Future<Map<String, dynamic>> _decode(http.Response r, {String? diagnosticContext}) async {
    dynamic decoded;
    try {
      decoded = jsonDecode(utf8.decode(r.bodyBytes));
    } catch (_) {
      if (diagnosticContext != null) {
        debugPrint('[auth] $diagnosticContext HTTP ${r.statusCode}; response_fields=[]; error=invalid_json');
      }
      throw Exception('Сервер вернул непонятный ответ (${r.statusCode}).');
    }
    String? serverError;
    if (decoded is Map) {
      for (final field in ['err_msg', 'error', 'message']) {
        final rawError = decoded[field];
        if (rawError is List) {
          final messages = rawError
              .whereType<String>()
              .map((value) => value.trim())
              .where((value) => value.isNotEmpty && value.toLowerCase() != 'null')
              .toList();
          if (messages.isNotEmpty) {
            serverError = messages.join('\n');
            break;
          }
        } else if (rawError is String &&
            rawError.trim().isNotEmpty &&
            rawError.trim().toLowerCase() != 'null') {
          serverError = rawError.trim();
          break;
        }
      }
    }
    if (diagnosticContext != null) {
      final data = decoded is Map ? decoded['data'] : null;
      final errorFields = decoded is Map
          ? ['err_msg', 'error', 'message']
              .where((field) => decoded.containsKey(field))
              .toList()
          : <String>[];
      final errorDescription = serverError != null
          ? 'server_error_present'
          : (r.statusCode < 200 || r.statusCode >= 300
              ? 'http_error_without_message'
              : 'none');
      debugPrint(
        '[auth] $diagnosticContext HTTP ${r.statusCode}; '
        'response_fields=${_fieldNames(decoded)}; data_fields=${_fieldNames(data)}; '
        'error_fields=$errorFields; error=$errorDescription',
      );
    }
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw Exception(serverError ?? 'Ошибка сервера ${r.statusCode}.');
    }
    if (serverError != null) throw Exception(serverError);
    return decoded is Map<String, dynamic> ? decoded : {'data': decoded};
  }

  static Future<Map<String, dynamic>> request(String path, {String method = 'GET', Map<String, dynamic>? body, Map<String, String>? query}) async {
    final token = await storage.read(key: 'access_token');
    final uri = Uri.parse('$base$path').replace(queryParameters: query);
    final headers = <String, String>{'accept': 'application/json', 'user-agent': 'GrustnogramNeo/0.4'};
    if (body != null) headers['content-type'] = 'application/json';
    if (token != null) headers['access-token'] = token;
    late http.Response response;
    final encoded = body == null ? null : jsonEncode(body);
    switch (method) {
      case 'POST': response = await http.post(uri, headers: headers, body: encoded).timeout(const Duration(seconds: 30)); break;
      case 'PUT': response = await http.put(uri, headers: headers, body: encoded).timeout(const Duration(seconds: 30)); break;
      case 'DELETE': response = await http.delete(uri, headers: headers, body: encoded).timeout(const Duration(seconds: 30)); break;
      default: response = await http.get(uri, headers: headers).timeout(const Duration(seconds: 30));
    }
    return _decode(
      response,
      diagnosticContext: path == '/users/self' ? 'GET /users/self' : null,
    );
  }

  static dynamic payload(Map<String, dynamic> response) => response.containsKey('data') ? response['data'] : response;
  static List<dynamic> listPayload(Map<String, dynamic> response) {
    dynamic d = payload(response);
    if (d is List) return d;
    if (d is Map) {
      for (final k in ['posts', 'items', 'users', 'comments', 'notifications', 'results', 'data']) {
        if (d[k] is List) return d[k] as List;
      }
    }
    return [];
  }

  static Future<void> login(String email, String password) async {
    final uri = Uri.parse('$base/sessions').replace(queryParameters: {'v': '2'});
    debugPrint(
      '[auth] POST /sessions?v=2 '
      'content-type=application/x-www-form-urlencoded; charset=utf-8',
    );
    final r = await http.post(
      uri,
      headers: {'accept': 'application/json', 'user-agent': 'GrustnogramNeo/0.4'},
      body: {'email': email, 'password': password},
    ).timeout(const Duration(seconds: 30));
    final response = await _decode(r, diagnosticContext: 'POST /sessions?v=2');
    final data = response['data'] ?? response;
    final token = data is Map ? data['access_token'] : null;
    if (token is! String || token.trim().isEmpty || token.trim().toLowerCase() == 'null') {
      throw Exception('Сервер не вернул токен авторизации.');
    }
    await storage.write(key: 'access_token', value: token);
  }
  static Future<Map<String, dynamic>> me() async {
    final d = payload(await request('/users/self'));
    if (d is! Map) throw Exception('Не удалось прочитать профиль.');
    return Map<String, dynamic>.from(d);
  }
  static Future<void> logout() => storage.delete(key: 'access_token');
  static Future<Map<String, dynamic>> status() async => Map<String, dynamic>.from(payload(await request('/status')) as Map);
  static Future<List<dynamic>> notifications() async => listPayload(await request('/notifications'));
  static Future<List<dynamic>> feed() async => listPayload(await request('/posts'));

  static Future<String> uploadPhoto(XFile photo) async {
    final token = await storage.read(key: 'access_token');
    if (token == null) throw Exception('Сессия завершена. Войдите снова.');
    final req = http.MultipartRequest('POST', Uri.parse(media));
    req.headers.addAll({'accept': 'application/json, text/plain, */*', 'user-agent': 'GrustnogramNeo/0.4', 'access-token': token});
    req.files.add(http.MultipartFile.fromBytes('file', await photo.readAsBytes(), filename: photo.name.isEmpty ? 'photo.jpg' : photo.name));
    final streamed = await req.send().timeout(const Duration(seconds: 90));
    final response = await http.Response.fromStream(streamed);
    final d = payload(await _decode(response));
    if (d is! String || d.isEmpty) throw Exception('Сервис загрузки не вернул ссылку на фото.');
    return d;
  }
  static Future<Map<String, dynamic>> publish(String imageUrl, String caption) async =>
    request('/posts', method: 'POST', body: {'filter': 1, 'text': caption, 'media': [imageUrl]});
  static Future<void> deletePost(Object id) async => request('/posts/$id', method: 'DELETE');

  // The following social routes are best-effort candidates. Grustnogram has not published
  // a public API specification; each method reports a server error rather than faking success.
  static Future<void> breakHeart(Object postId) async {
    Object? last;
    for (final route in ['/posts/$postId/like', '/posts/$postId/likes']) {
      try { await request(route, method: 'POST'); return; } catch (e) { last = e; }
    }
    throw Exception('Не удалось отправить разбитое сердце: $last');
  }
  static Future<List<dynamic>> comments(Object postId) async {
    Object? last;
    for (final route in ['/posts/$postId/comments', '/comments?post_id=$postId']) {
      try { return listPayload(await request(route)); } catch (e) { last = e; }
    }
    throw Exception('Получение комментариев не поддержано API: $last');
  }
  static Future<void> addComment(Object postId, String text) async {
    Object? last;
    for (final route in ['/posts/$postId/comments', '/comments']) {
      try { await request(route, method: 'POST', body: {'text': text, 'post_id': postId}); return; } catch (e) { last = e; }
    }
    throw Exception('Отправка комментария не поддержана API: $last');
  }
  static Future<List<dynamic>> searchUsers(String q) async {
    Object? last;
    for (final route in ['/users/search', '/users']) {
      try { return listPayload(await request(route, query: {'q': q, 'search': q})); } catch (e) { last = e; }
    }
    throw Exception('Поиск пользователей пока недоступен через API: $last');
  }
  static Future<Map<String, dynamic>> user(String nickname) async {
    final d = payload(await request('/users/$nickname'));
    if (d is! Map) throw Exception('Профиль не найден.');
    return Map<String, dynamic>.from(d);
  }
  static Future<void> follow(Object userId) async {
    Object? last;
    for (final route in ['/users/$userId/follow', '/users/$userId/followers']) {
      try { await request(route, method: 'POST'); return; } catch (e) { last = e; }
    }
    throw Exception('Подписка не поддержана API: $last');
  }
}

class Gate extends StatefulWidget { const Gate({super.key}); @override State<Gate> createState() => _GateState(); }
class _GateState extends State<Gate> {
  bool checking = true, signed = false;
  @override void initState() { super.initState(); _check(); }
  Future<void> _check() async {
    try { final t = await Api.storage.read(key: 'access_token'); if (t != null) { await Api.me(); signed = true; } }
    catch (_) { await Api.logout(); }
    if (mounted) setState(() => checking = false);
  }
  @override Widget build(BuildContext context) => checking ? const Scaffold(body: Center(child: CircularProgressIndicator())) : signed ? const Home() : const Login();
}

class Login extends StatefulWidget { const Login({super.key}); @override State<Login> createState() => _LoginState(); }
class _LoginState extends State<Login> {
  final email = TextEditingController(), pass = TextEditingController();
  bool busy = false, obscure = true; String? error;
  Future<void> submit() async {
    FocusScope.of(context).unfocus(); setState(() { busy = true; error = null; });
    try { await Api.login(email.text.trim(), pass.text); await Api.me(); if (mounted) Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const Home())); }
    catch (e) { if (mounted) setState(() => error = cleanError(e)); }
    finally { if (mounted) setState(() => busy = false); }
  }
  @override void dispose() { email.dispose(); pass.dispose(); super.dispose(); }
  @override Widget build(BuildContext context) => Scaffold(body: SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(26, 40, 26, 24), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    const Spacer(), Text('neo.', style: GoogleFonts.manrope(fontSize: 68, fontWeight: FontWeight.w800, letterSpacing: -6)), const SizedBox(height: 7), const Text('ТИШЕ. ЧЕСТНЕЕ. БЛИЖЕ.', style: TextStyle(fontSize: 10, letterSpacing: 3, color: muted)),
    const SizedBox(height: 52), const Text('С возвращением', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800)), const SizedBox(height: 8), const Text('Войди в свой Грустнограм', style: TextStyle(color: muted)), const SizedBox(height: 28),
    _input(email, 'Электронная почта', keyboard: TextInputType.emailAddress), const SizedBox(height: 12),
    TextField(controller: pass, obscureText: obscure, style: const TextStyle(color: Colors.white), decoration: _dec('Пароль').copyWith(suffixIcon: IconButton(onPressed: () => setState(() => obscure = !obscure), icon: Icon(obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined)))),
    if (error != null) Padding(padding: const EdgeInsets.only(top: 14), child: Text(error!, style: const TextStyle(color: Colors.redAccent))), const SizedBox(height: 22),
    SizedBox(width: double.infinity, height: 56, child: FilledButton(onPressed: busy ? null : submit, style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black), child: busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('ВОЙТИ', style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: 1.5)))),
    const SizedBox(height: 16), const Text('Пароль используется только для входа. В приложении хранится токен сессии в защищённом хранилище.', style: TextStyle(color: Colors.white38, fontSize: 11, height: 1.5)), const Spacer(), const Center(child: Text('НЕОФИЦИАЛЬНЫЙ КЛИЕНТ', style: TextStyle(color: Colors.white30, fontSize: 9, letterSpacing: 1.5))),
  ]))));
}

InputDecoration _dec(String hint) => InputDecoration(hintText: hint, hintStyle: const TextStyle(color: Colors.white38), filled: true, fillColor: panel, border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none), contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18));
Widget _input(TextEditingController c, String hint, {TextInputType keyboard = TextInputType.text}) => TextField(controller: c, keyboardType: keyboard, autocorrect: false, style: const TextStyle(color: Colors.white), decoration: _dec(hint));
String cleanError(Object e) {
  final message = e.toString().replaceFirst(RegExp(r'^(Exception|FormatException): '), '').trim();
  if (message.isEmpty || message.toLowerCase() == 'null') {
    return 'Не удалось войти. Проверьте данные и повторите попытку.';
  }
  return message;
}
String? _postImage(Map p) { final m = p['media']; if (m is List && m.isNotEmpty) { final v = m.first; if (v is Map) return (v['url'] ?? v['src']).toString(); return v.toString(); } return (p['image'] ?? p['photo'] ?? p['image_url'])?.toString(); }
String _postId(Map p) => (p['id'] ?? p['post_id'] ?? '').toString();

class Home extends StatefulWidget { const Home({super.key}); @override State<Home> createState() => _HomeState(); }
class _HomeState extends State<Home> {
  int tab = 0; Map<String, dynamic>? me; List<dynamic> posts = []; List<dynamic> events = [];
  bool loading = true; String? feedError; final Set<String> hearted = {};
  @override void initState() { super.initState(); refresh(); }
  Future<void> refresh() async {
    setState(() { loading = true; feedError = null; });
    try {
      final results = await Future.wait([Api.me(), Api.feed(), Api.notifications()]);
      if (!mounted) return;
      setState(() { me = results[0] as Map<String, dynamic>; posts = results[1] as List; events = results[2] as List; });
    } catch (e) {
      // Keep profile and notifications usable even if feed route differs on server.
      try { final u = await Api.me(); final n = await Api.notifications(); if (mounted) setState(() { me = u; events = n; feedError = cleanError(e); }); }
      catch (_) { if (mounted) setState(() => feedError = cleanError(e)); }
    } finally { if (mounted) setState(() => loading = false); }
  }
  Future<void> _logout() async { await Api.logout(); if (mounted) Navigator.pushAndRemoveUntil(context, MaterialPageRoute(builder: (_) => const Login()), (_) => false); }
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('neo.', style: GoogleFonts.manrope(fontWeight: FontWeight.w900, fontSize: 29, letterSpacing: -2.5)), actions: [IconButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SearchPage())), icon: const Icon(Icons.search_rounded)), IconButton(onPressed: refresh, icon: const Icon(Icons.refresh_rounded)), PopupMenuButton<String>(onSelected: (v) { if (v == 'logout') _logout(); if (v == 'about') showAboutDialog(context: context, applicationName: 'Grustnogram Neo', applicationVersion: '0.4.0', children: const [Text('Неофициальный независимый клиент Grustnogram.')]); }, itemBuilder: (_) => const [PopupMenuItem(value: 'about', child: Text('О приложении')), PopupMenuItem(value: 'logout', child: Text('Выйти'))])]),
    body: IndexedStack(index: tab, children: [_feed(), _events(), _profile()]),
    floatingActionButton: FloatingActionButton(onPressed: _compose, backgroundColor: Colors.white, foregroundColor: Colors.black, child: const Icon(Icons.add_rounded)),
    bottomNavigationBar: NavigationBar(backgroundColor: const Color(0xFF111111), indicatorColor: Colors.white12, selectedIndex: tab, onDestinationSelected: (v) => setState(() => tab = v), destinations: const [NavigationDestination(icon: Icon(Icons.dynamic_feed_outlined), selectedIcon: Icon(Icons.dynamic_feed), label: 'Лента'), NavigationDestination(icon: Icon(Icons.notifications_none), selectedIcon: Icon(Icons.notifications), label: 'События'), NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Профиль')]),
  );
  Widget _feed() => RefreshIndicator(onRefresh: refresh, child: ListView(padding: const EdgeInsets.fromLTRB(16, 10, 16, 100), children: [
    const Text('Место, где можно быть собой.', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800)), const SizedBox(height: 5), const Text('Без лишнего шума.', style: TextStyle(color: muted)), const SizedBox(height: 22),
    if (loading) const Center(child: Padding(padding: EdgeInsets.all(30), child: CircularProgressIndicator())),
    if (feedError != null) _errorCard('Лента не загрузилась', feedError!, refresh),
    if (!loading && feedError == null && posts.isEmpty) const Padding(padding: EdgeInsets.all(30), child: Text('Пока здесь тихо.', textAlign: TextAlign.center, style: TextStyle(color: muted))),
    ...posts.whereType<Map>().map((p) => _post(Map<String, dynamic>.from(p))),
  ]));
  Widget _post(Map<String, dynamic> p) {
    final id = _postId(p); final image = _postImage(p); final author = p['user'] is Map ? Map<String, dynamic>.from(p['user']) : <String, dynamic>{};
    final nickname = (p['nickname'] ?? author['nickname'] ?? p['user_nickname'] ?? 'пользователь').toString();
    final title = (p['name'] ?? author['name'] ?? nickname).toString();
    final count = p['likes_count'] ?? p['hearts_count'] ?? p['broken_hearts'] ?? '';
    return Container(margin: const EdgeInsets.only(bottom: 20), decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(22)), clipBehavior: Clip.antiAlias, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(padding: const EdgeInsets.fromLTRB(15, 14, 15, 12), child: Row(children: [CircleAvatar(radius: 17, backgroundColor: Colors.white12, child: Text(title.isNotEmpty ? title[0].toUpperCase() : '•')), const SizedBox(width: 10), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: const TextStyle(fontWeight: FontWeight.w700)), Text('@$nickname', style: const TextStyle(fontSize: 11, color: muted))])), PopupMenuButton<String>(icon: const Icon(Icons.more_horiz, color: muted), onSelected: (v) { if (v == 'comments' && id.isNotEmpty) _openComments(id); if (v == 'delete' && id.isNotEmpty) _deletePost(id); }, itemBuilder: (_) { final ownerId = (p['user_id'] ?? author['id'] ?? author['user_id'])?.toString(); final myId = (me?['id'] ?? me?['user_id'])?.toString(); final own = ownerId != null && myId != null && ownerId == myId; return [const PopupMenuItem(value: 'comments', child: Text('Комментарии')), if (own) const PopupMenuItem(value: 'delete', child: Text('Удалить публикацию'))]; })])),
      if (image != null && image != 'null') Image.network(image, width: double.infinity, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Container(height: 220, color: const Color(0xFF202020), child: const Center(child: Icon(Icons.broken_image_outlined, color: muted))), loadingBuilder: (c, child, progress) => progress == null ? child : Container(height: 260, color: const Color(0xFF202020), child: const Center(child: CircularProgressIndicator(strokeWidth: 1.5)))),
      Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 15), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if ((p['text'] ?? '').toString().isNotEmpty) Text(p['text'].toString(), style: const TextStyle(fontSize: 14, height: 1.55)), const SizedBox(height: 12),
        Row(children: [IconButton(visualDensity: VisualDensity.compact, onPressed: id.isEmpty ? null : () async { try { await Api.breakHeart(id); if (mounted) setState(() => hearted.add(id)); } catch (e) { _snack(cleanError(e)); } }, icon: Icon(hearted.contains(id) ? Icons.heart_broken : Icons.heart_broken_outlined, color: hearted.contains(id) ? Colors.white : muted)), Text('$count', style: const TextStyle(color: muted, fontSize: 12)), const SizedBox(width: 14), IconButton(visualDensity: VisualDensity.compact, onPressed: id.isEmpty ? null : () => _openComments(id), icon: const Icon(Icons.mode_comment_outlined, color: muted)), Text('${p['comments_count'] ?? ''}', style: const TextStyle(color: muted, fontSize: 12)), const Spacer(), Text((p['created_at'] ?? '').toString().replaceFirst('T', ' ').split('.').first, style: const TextStyle(color: Colors.white30, fontSize: 10))]),
      ])),
    ]));
  }
  Widget _events() => RefreshIndicator(onRefresh: refresh, child: ListView(padding: const EdgeInsets.all(18), children: [const Text('События', style: TextStyle(fontSize: 25, fontWeight: FontWeight.w800)), const SizedBox(height: 18), if (events.isEmpty) const Padding(padding: EdgeInsets.all(28), child: Text('Пока никаких новостей.', textAlign: TextAlign.center, style: TextStyle(color: muted))), ...events.map((raw) { final item = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{}; final d = item['data'] is Map ? Map<String, dynamic>.from(item['data']) : <String, dynamic>{}; final type = item['type']?.toString() ?? ''; final nick = d['nickname']?.toString() ?? 'Кто-то'; final follow = type == 'follow'; final label = follow ? '$nick теперь подписан на тебя' : type == 'like' ? '$nick разбил сердечко твоей публикации' : 'Новое событие от $nick'; return Container(margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(15), decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(16)), child: Row(children: [CircleAvatar(backgroundColor: Colors.white10, child: Icon(follow ? Icons.person_add_alt_1 : Icons.heart_broken_outlined)), const SizedBox(width: 12), Expanded(child: Text(label, style: const TextStyle(height: 1.4))), if ((d['read']?.toString() ?? '1') == '0') const CircleAvatar(radius: 4, backgroundColor: Colors.white)])); })]));
  Widget _profile() => me == null ? const Center(child: CircularProgressIndicator()) : ListView(padding: const EdgeInsets.all(22), children: [const SizedBox(height: 25), Center(child: CircleAvatar(radius: 48, backgroundColor: Colors.white12, child: Text(((me!['name'] ?? me!['nickname'] ?? '?').toString().isNotEmpty ? (me!['name'] ?? me!['nickname']).toString()[0] : '?').toUpperCase(), style: const TextStyle(fontSize: 32)))), const SizedBox(height: 16), Center(child: Text((me!['name'] ?? me!['nickname'] ?? 'Мой профиль').toString(), style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w800))), Center(child: Text('@${me!['nickname'] ?? ''}', style: const TextStyle(color: muted))), const SizedBox(height: 14), Text((me!['about'] ?? me!['bio'] ?? '').toString(), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, height: 1.5)), const SizedBox(height: 24), Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [_stat('Подписчики', me!['followers']), _stat('Подписки', me!['follow']), _stat('Публикации', me!['posts_count'])]), const SizedBox(height: 28), OutlinedButton.icon(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SearchPage())), icon: const Icon(Icons.people_outline), label: const Text('Найти людей')), const SizedBox(height: 10), OutlinedButton.icon(onPressed: () => _snack('Редактирование профиля пока не подтверждено публичным API.'), icon: const Icon(Icons.edit_outlined), label: const Text('Редактировать профиль'))]);
  Widget _stat(String label, dynamic value) => Column(children: [Text(value?.toString() ?? '—', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)), Text(label, style: const TextStyle(fontSize: 11, color: muted))]);
  Widget _errorCard(String title, String message, VoidCallback retry) => Container(padding: const EdgeInsets.all(17), decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(18)), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Icon(Icons.info_outline, color: muted), const SizedBox(height: 10), Text(title, style: const TextStyle(fontWeight: FontWeight.bold)), const SizedBox(height: 7), Text(message, style: const TextStyle(color: muted, fontSize: 12)), TextButton(onPressed: retry, child: const Text('Повторить'))]));
  void _snack(String text) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text))); }
  Future<void> _deletePost(String id) async {
    final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(backgroundColor: panel, title: const Text('Удалить публикацию?'), content: const Text('Это действие нельзя отменить.'), actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Удалить'))]));
    if (confirmed != true) return;
    try { await Api.deletePost(id); if (mounted) { setState(() => posts.removeWhere((p) => p is Map && _postId(p) == id)); _snack('Публикация удалена.'); } } catch (e) { _snack(cleanError(e)); }
  }
  Future<void> _openComments(String id) async {
    final controller = TextEditingController();
    await showModalBottomSheet<void>(context: context, isScrollControlled: true, backgroundColor: panel, builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) => Padding(padding: EdgeInsets.fromLTRB(18, 20, 18, MediaQuery.of(ctx).viewInsets.bottom + 20), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('Комментарии', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800)), const SizedBox(height: 12), FutureBuilder<List<dynamic>>(future: Api.comments(id), builder: (c, s) { if (s.connectionState == ConnectionState.waiting) return const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator())); if (s.hasError) return Text('Комментарии недоступны: ${cleanError(s.error!)}', style: const TextStyle(color: muted)); final rows = s.data ?? []; if (rows.isEmpty) return const Padding(padding: EdgeInsets.all(12), child: Text('Комментариев пока нет.', style: TextStyle(color: muted))); return SizedBox(height: 240, child: ListView(children: rows.map((r) { final m = r is Map ? r : {}; return ListTile(dense: true, title: Text((m['nickname'] ?? m['user']?['nickname'] ?? 'Пользователь').toString()), subtitle: Text((m['text'] ?? '').toString())); }).toList())); }), const SizedBox(height: 10), Row(children: [Expanded(child: TextField(controller: controller, maxLength: 500, decoration: _dec('Написать комментарий'))), IconButton(onPressed: () async { final text = controller.text.trim(); if (text.isEmpty) return; try { await Api.addComment(id, text); controller.clear(); setSheet(() {}); _snack('Комментарий отправлен.'); } catch (e) { _snack(cleanError(e)); } }, icon: const Icon(Icons.send_rounded))])]))));
    controller.dispose();
  }
  Future<void> _compose() async {
    final picker = ImagePicker(); final photo = await picker.pickImage(source: ImageSource.gallery, imageQuality: 90);
    if (photo == null || !mounted) return;
    final caption = TextEditingController();
    final ok = await showModalBottomSheet<bool>(context: context, isScrollControlled: true, backgroundColor: panel, builder: (ctx) => Padding(padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.of(ctx).viewInsets.bottom + 22), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('Новая публикация', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)), const SizedBox(height: 14), ClipRRect(borderRadius: BorderRadius.circular(16), child: Image.file(File(photo.path), height: 230, width: double.infinity, fit: BoxFit.cover)), const SizedBox(height: 14), TextField(controller: caption, maxLines: 4, maxLength: 500, decoration: _dec('О чём молчишь сегодня?')), const SizedBox(height: 12), SizedBox(width: double.infinity, height: 52, child: FilledButton(onPressed: () => Navigator.pop(ctx, true), style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black), child: const Text('ОПУБЛИКОВАТЬ')))])));
    if (ok != true || !mounted) { caption.dispose(); return; }
    _snack('Загружаем фотографию…');
    try { final url = await Api.uploadPhoto(photo); await Api.publish(url, caption.text.trim()); caption.dispose(); await refresh(); _snack('Публикация отправлена.'); }
    catch (e) { caption.dispose(); _snack('Не удалось опубликовать: ${cleanError(e)}'); }
  }
}

class SearchPage extends StatefulWidget { const SearchPage({super.key}); @override State<SearchPage> createState() => _SearchPageState(); }
class _SearchPageState extends State<SearchPage> {
  final controller = TextEditingController(); List<dynamic> users = []; bool busy = false; String? error;
  Future<void> search() async { final q = controller.text.trim(); if (q.isEmpty) return; setState(() { busy = true; error = null; }); try { final result = await Api.searchUsers(q); if (mounted) setState(() => users = result); } catch (e) { if (mounted) setState(() => error = cleanError(e)); } finally { if (mounted) setState(() => busy = false); } }
  @override void dispose() { controller.dispose(); super.dispose(); }
  @override Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Поиск людей')), body: Column(children: [Padding(padding: const EdgeInsets.all(16), child: Row(children: [Expanded(child: TextField(controller: controller, textInputAction: TextInputAction.search, onSubmitted: (_) => search(), decoration: _dec('Имя или никнейм'))), IconButton(onPressed: busy ? null : search, icon: const Icon(Icons.search))])), if (busy) const LinearProgressIndicator(), if (error != null) Padding(padding: const EdgeInsets.all(16), child: Text(error!, style: const TextStyle(color: Colors.orangeAccent))), Expanded(child: ListView(children: users.whereType<Map>().map((raw) { final u = Map<String, dynamic>.from(raw); final nick = (u['nickname'] ?? '').toString(); final name = (u['name'] ?? nick).toString(); return ListTile(leading: CircleAvatar(backgroundColor: Colors.white12, child: Text(name.isNotEmpty ? name[0].toUpperCase() : '?')), title: Text(name), subtitle: Text('@$nick', style: const TextStyle(color: muted)), trailing: const Icon(Icons.chevron_right), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PublicProfile(nickname: nick)))); }).toList()))]));
}

class PublicProfile extends StatefulWidget { final String nickname; const PublicProfile({super.key, required this.nickname}); @override State<PublicProfile> createState() => _PublicProfileState(); }
class _PublicProfileState extends State<PublicProfile> {
  Map<String, dynamic>? profile; String? error; bool busy = false;
  @override void initState() { super.initState(); load(); }
  Future<void> load() async { try { final u = await Api.user(widget.nickname); if (mounted) setState(() => profile = u); } catch (e) { if (mounted) setState(() => error = cleanError(e)); } }
  @override Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text('@${widget.nickname}')), body: profile == null ? Center(child: Text(error ?? 'Загружаем профиль…', style: const TextStyle(color: muted))) : ListView(padding: const EdgeInsets.all(22), children: [Center(child: CircleAvatar(radius: 45, backgroundColor: Colors.white12, child: Text((profile!['name'] ?? widget.nickname).toString()[0].toUpperCase(), style: const TextStyle(fontSize: 30)))), const SizedBox(height: 16), Center(child: Text((profile!['name'] ?? widget.nickname).toString(), style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w800))), Center(child: Text('@${profile!['nickname'] ?? widget.nickname}', style: const TextStyle(color: muted))), const SizedBox(height: 16), Text((profile!['about'] ?? profile!['bio'] ?? '').toString(), textAlign: TextAlign.center), const SizedBox(height: 22), FilledButton(onPressed: busy ? null : () async { final id = profile!['id'] ?? profile!['user_id']; if (id == null) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('В профиле нет ID пользователя.'))); return; } setState(() => busy = true); try { await Api.follow(id); if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Запрос на подписку отправлен.'))); } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(cleanError(e)))); } finally { if (mounted) setState(() => busy = false); } }, child: Text(busy ? 'Отправляем…' : 'Подписаться'))]));
}
