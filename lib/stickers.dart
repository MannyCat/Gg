import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'vk_stickers.dart';

/// Вид стикера: картинка VK или стикер-реакция сайта.
enum StickerKind { vk, site }

/// Ссылка на стикер для истории недавних.
class StickerRef {
  const StickerRef.vk(this.id) : kind = StickerKind.vk;
  const StickerRef.site(this.id) : kind = StickerKind.site;

  final StickerKind kind;
  final int id;

  String get token => kind == StickerKind.vk ? 'vk:$id' : 'site:$id';

  @override
  bool operator ==(Object other) =>
      other is StickerRef && other.kind == kind && other.id == id;

  @override
  int get hashCode => Object.hash(kind, id);

  @override
  String toString() => token;
}

const _recentKey = 'neo_recent_stickers_v1';
const _legacyRecentKey = 'vk_recent_stickers';
const _vkUrlMapKey = 'neo_vk_sticker_urls_v1';
const _recentMax = 24;
const _urlMapMax = 120;

final _stickerStorage = FlutterSecureStorage();

/// Разбирает один токен недавнего стикера.
///
/// Понимает `vk:12676`, `site:1` и старый формат с просто числом ID VK.
StickerRef? parseStickerToken(String raw) {
  final value = raw.trim();
  if (value.isEmpty) return null;
  final lower = value.toLowerCase();
  if (lower.startsWith('vk:')) {
    final id = int.tryParse(value.substring(3).trim());
    return id != null && id > 0 ? StickerRef.vk(id) : null;
  }
  if (lower.startsWith('site:')) {
    final id = int.tryParse(value.substring(5).trim());
    return id != null && id > 0 ? StickerRef.site(id) : null;
  }
  final id = int.tryParse(value);
  return id != null && id > 0 ? StickerRef.vk(id) : null;
}

/// Декодирует сохранённый список недавних стикеров.
List<StickerRef> decodeRecentStickers(String? raw) {
  if (raw == null) return const [];
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed.toLowerCase() == 'null') return const [];
  final out = <StickerRef>[];
  for (final part in trimmed.split(',')) {
    final ref = parseStickerToken(part);
    if (ref != null && !out.contains(ref)) out.add(ref);
    if (out.length >= _recentMax) break;
  }
  return out;
}

/// Кодирует список недавних стикеров для хранения.
String encodeRecentStickers(List<StickerRef> items) {
  final out = <StickerRef>[];
  for (final item in items) {
    if (!out.contains(item)) out.add(item);
    if (out.length >= _recentMax) break;
  }
  return out.map((item) => item.token).join(',');
}

/// Добавляет стикер в начало списка, убирая дубликаты и лишний хвост.
List<StickerRef> mergeRecentStickers(
  List<StickerRef> current,
  StickerRef item,
) {
  final out = <StickerRef>[item];
  for (final old in current) {
    if (old != item) out.add(old);
    if (out.length >= _recentMax) break;
  }
  return out;
}

/// Загружает недавно использованные стикеры.
///
/// Если новый ключ ещё пуст, переносит старый список ID VK.
Future<List<StickerRef>> recentStickers() async {
  try {
    final raw = await _stickerStorage.read(key: _recentKey);
    final list = decodeRecentStickers(raw);
    if (list.isNotEmpty) return list;
    final legacyRaw = await _stickerStorage.read(key: _legacyRecentKey);
    final legacy = decodeRecentStickers(legacyRaw)
        .where((item) => item.kind == StickerKind.vk)
        .toList();
    if (legacy.isNotEmpty) {
      try {
        await _stickerStorage.write(
          key: _recentKey,
          value: encodeRecentStickers(legacy),
        );
        await _stickerStorage.delete(key: _legacyRecentKey);
      } catch (_) {
        // Перенос не критичен: список всё равно уже прочитан.
      }
    }
    return legacy;
  } catch (_) {
    return const [];
  }
}

/// Запоминает использованный стикер.
Future<void> rememberSticker(StickerRef item) async {
  if (item.id <= 0) return;
  try {
    final current = await recentStickers();
    final next = mergeRecentStickers(current, item);
    await _stickerStorage.write(
      key: _recentKey,
      value: encodeRecentStickers(next),
    );
  } catch (_) {
    // История недавних — удобство, а не критичная функция.
  }
}

/// Очищает список недавних стикеров.
Future<void> clearRecentStickers() async {
  try {
    await _stickerStorage.delete(key: _recentKey);
    await _stickerStorage.delete(key: _legacyRecentKey);
  } catch (_) {}
}

/// Декодирует карту «ссылка на отправленный стикер VK -> ID стикера».
Map<String, int> decodeVkStickerUrls(String? raw) {
  if (raw == null || raw.trim().isEmpty) return {};
  try {
    final data = jsonDecode(raw);
    if (data is! Map) return {};
    final out = <String, int>{};
    data.forEach((key, value) {
      final url = '$key'.trim();
      final id = value is num ? value.toInt() : int.tryParse('$value');
      if (url.isNotEmpty && id != null && id > 0) out[url] = id;
    });
    return out;
  } catch (_) {
    return {};
  }
}

/// Кодирует карту ссылок на стикеры VK, оставляя последние [max] записей.
String encodeVkStickerUrls(Map<String, int> map, {int max = _urlMapMax}) {
  final entries = map.entries.toList();
  final start = entries.length > max ? entries.length - max : 0;
  return jsonEncode({
    for (final entry in entries.sublist(start)) entry.key: entry.value,
  });
}

/// Загружает сохранённые ссылки на отправленные стикеры VK.
Future<Map<String, int>> loadVkStickerUrls() async {
  try {
    final raw = await _stickerStorage.read(key: _vkUrlMapKey);
    return decodeVkStickerUrls(raw);
  } catch (_) {
    return {};
  }
}

/// Запоминает ссылку, под которой медиасервер сохранил стикер VK.
Future<void> rememberVkStickerUrl(String url, int id) async {
  final key = url.trim();
  if (key.isEmpty || id <= 0) return;
  try {
    final raw = await _stickerStorage.read(key: _vkUrlMapKey);
    final map = decodeVkStickerUrls(raw);
    map.remove(key);
    map[key] = id;
    await _stickerStorage.write(
      key: _vkUrlMapKey,
      value: encodeVkStickerUrls(map),
    );
  } catch (_) {}
}

/// Достаёт ID стикера VK из ссылки (`vk_sticker_12676.png` и т. п.).
int? vkStickerIdFromUrl(String? url) {
  if (url == null || url.isEmpty) return null;
  final match =
      RegExp(r'vk_sticker[_-](\d+)', caseSensitive: false).firstMatch(url);
  if (match != null) {
    final id = int.tryParse(match.group(1)!);
    if (id != null && id > 0) return id;
  }
  if (url.toLowerCase().contains('vk.com/sticker/')) {
    return parseVkStickerId(url);
  }
  return null;
}

/// Определяет, является ли вложение стикером VK.
///
/// Проверяет явное поле `vk_sticker_id`, имя файла в ссылке и локальную
/// карту ссылок, сохранённых этим приложением при отправке.
int? vkStickerIdFromAttachment(
  Map<String, dynamic> attachment,
  String? url, {
  Map<String, int>? urlMap,
}) {
  final direct = attachment['vk_sticker_id'];
  if (direct != null) {
    final id = direct is num ? direct.toInt() : int.tryParse('$direct');
    if (id != null && id > 0) return id;
  }
  final fromUrl = vkStickerIdFromUrl(url);
  if (fromUrl != null) return fromUrl;
  if (url == null) return null;
  final mapped = urlMap?[url];
  return mapped != null && mapped > 0 ? mapped : null;
}

// ---------- подсказки стикеров по словам ----------

class _PackRule {
  const _PackRule(this.title, this.keys, [this.limit = 5]);

  final String title;
  final List<String> keys;
  final int limit;
}

const _packRules = <_PackRule>[
  _PackRule(
      'Смайлы', ['смайл', 'смайлик', 'эмодзи', 'эмоци', 'emoji', 'smile'], 6),
  _PackRule('Кот',
      ['кот', 'котик', 'кошка', 'кошк', 'кошеч', 'кошач', 'котен', 'котей', 'cat', 'kitten', 'kitty']),
  _PackRule('Пёс',
      ['пес', 'собак', 'собач', 'щен', 'щеноч', 'псина', 'dog', 'puppy']),
  _PackRule('Фрукты',
      ['фрукт', 'яблок', 'яблоч', 'банан', 'апельсин', 'лимон', 'fruit', 'apple', 'banana']),
  _PackRule('Енот', ['енот', 'енотик', 'raccoon']),
  _PackRule('Футбол', ['футбол', 'мяч', 'гол', 'football', 'soccer']),
  _PackRule('Лиса', ['лиса', 'лисиц', 'лисичк', 'fox']),
  _PackRule('Мишка', ['мишка', 'мишк', 'медвед', 'медв', 'bear']),
  _PackRule('Цыплёнок',
      ['цыплен', 'цыплят', 'цыпочк', 'куриц', 'курочк', 'chick', 'chicken']),
  _PackRule('Осьминог', ['осьминог', 'спрут', 'octopus']),
  _PackRule('Поросёнок', ['поросен', 'поросят', 'хрюш', 'pig']),
  _PackRule('Панда', ['панда', 'panda']),
  _PackRule('Барашек', ['бараш', 'овца', 'овечк', 'овен', 'sheep', 'lamb']),
  _PackRule('Хомяк', ['хомяк', 'хомяч', 'hamster']),
  _PackRule('Надписи', ['надпис', 'text'],
      6),
  _PackRule('Олень', ['олень', 'олен', 'deer']),
  _PackRule('Блондинка',
      ['блондинк', 'блонд', 'девушк', 'девчонк', 'girl']),
  _PackRule('Парень', ['парень', 'парен', 'мужчин', 'boy', 'guy']),
  _PackRule('Писатели', ['писател', 'поэт', 'writer']),
  _PackRule('Погода', ['погод', 'дожд', 'снег', 'солнц', 'weather', 'rain']),
  _PackRule('Фея', ['фея', 'феи', 'fairy']),
  _PackRule('Ёжик', ['ежик', 'ежик', 'ежа', 'ежи', 'hedgehog']),
  _PackRule('Пингвин', ['пингвин', 'penguin']),
  _PackRule('Хаски', ['хаски', 'husky']),
  _PackRule('Утята',
      ['утята', 'утят', 'утен', 'утенок', 'утк', 'duck', 'duckling']),
  _PackRule('Чайки', ['чайк', 'птиц', 'птичк', 'seagull', 'bird']),
  _PackRule('Свинка', ['свин', 'свинь', 'свинк', 'piglet']),
  _PackRule('Бык', ['бык', 'бычок', 'bull']),
  _PackRule('Жаба', ['жаба', 'жаб', 'лягуш', 'toad', 'frog']),
  _PackRule('Котик', ['котик']),
  _PackRule('Корова', ['корова', 'коров', 'cow']),
  _PackRule('Огонь', ['огонь', 'огон', 'пламя', 'пожар', 'костер', 'fire', 'flame']),
  _PackRule('Кролик',
      ['кролик', 'крольч', 'заяц', 'зайц', 'зайк', 'rabbit', 'bunny', 'hare']),
];

List<int> _packFirst(String title, int limit) {
  for (final pack in vkStickerPacks) {
    if (pack.title == title) return pack.ids.take(limit).toList();
  }
  return const [];
}

final Map<String, List<int>> _stickerKeywords = _buildStickerKeywords();
final Map<String, List<String>> _packAliases = _buildPackAliases();

Map<String, List<String>> _buildPackAliases() {
  final out = <String, List<String>>{};
  for (final rule in _packRules) {
    final list = out.putIfAbsent(rule.title, () => []);
    for (final key in rule.keys) {
      final normalized = normalizeStickerWord(key);
      if (!list.contains(normalized)) list.add(normalized);
    }
  }
  return out;
}

Map<String, List<int>> _buildStickerKeywords() {
  final keywords = <String, List<int>>{};
  for (final rule in _packRules) {
    final ids = _packFirst(rule.title, rule.limit);
    if (ids.isEmpty) continue;
    for (final key in rule.keys) {
      keywords[normalizeStickerWord(key)] = ids;
    }
  }

  void put(List<String> keys, List<int> ids) {
    for (final key in keys) {
      keywords[normalizeStickerWord(key)] = ids;
    }
  }

  // Стикеры-надписи VK (набор «Надписи», ID 620–667).
  put(['привет', 'здравств', 'хай', 'hello', 'hi'], [620, 102, 105]);
  put(['пока', 'bye', 'goodbye'], [664]);
  put(['спасиб', 'благодар', 'thanks', 'thank'], [630]);
  put(['пожалуйст', 'please'], [636]);
  put(['извин', 'прости', 'сорри', 'sorry'], [626]);
  put(['любл', 'любов', 'love'], [627, 667, 625]);
  put(['целова', 'целу', 'поцелу', 'чмок', 'kiss'], [625]);
  put(['ок', 'окей', 'ok', 'оке'], [622]);
  put(['да', 'yes', 'ага', 'угу'], [621]);
  put(['нет', 'неа', 'no'], [633]);
  put(['крут', 'класс', 'супер', 'cool'], [623, 126, 628]);
  put(['awesome'], [628]);
  put(['вау', 'wow'], [635, 631]);
  put(['нрав', 'лайк', 'like'], [624]);
  put(['навсегда', 'forever'], [634]);
  put(['может', 'maybe'], [638]);
  put(['спокой', 'calm'], [639]);
  put(['позвони', 'звони'], [640]);
  put(['горяч', 'секс', 'hot'], [641]);
  put(['стоп', 'хватит', 'stop'], [642]);
  put(['конец'], [643]);
  put(['помог', 'помощ', 'help'], [644]);
  put(['норм', 'нормальн', 'fine'], [645]);
  put(['готов'], [646]);
  put(['что', 'чего', 'what'], [647]);
  put(['лучш', 'best'], [648, 658]);
  put(['мужик'], [649]);
  put(['почему', 'зачем', 'why'], [652]);
  put(['нокаут'], [653]);
  put(['ругательств', 'бля', 'сука', 'черт', 'fuck', 'shit'], [654]);
  put(['вечеринк', 'туса', 'тусовк', 'party'], [655]);
  put(['выздоравлив', 'поправляйся'], [656]);
  put(['маги', 'magic'], [657]);
  put(['друз', 'дружб', 'друг', 'friends', 'friend'], [658]);
  put(['уйди', 'отстань'], [659]);
  put(['занят', 'busy'], [660]);
  put(['ням', 'вкусн', 'еда', 'nom'], [661]);
  put(['время'], [662]);
  put(['кофе', 'coffee'], [663]);
  put(['письмо', 'letter'], [666]);
  put(['birthday'], [665]);

  // Смайлы-эмоции (набор «Смайлы», ID 97–130).
  put(['смешн', 'смех', 'хаха', 'лол', 'lol', 'funny'], [101, 106, 107]);
  put(['радост', 'счаст', 'улыб', 'smile'], [101, 106, 102]);
  put(['груст', 'печаль', 'sad'], [108, 109, 116]);
  put(['плак', 'плач', 'слез', 'cry'], [109, 107]);
  put(['злюсь', 'злост', 'бесит', 'angry', 'ярост'], [115, 117]);
  put(['удив', 'офиг', 'shock'], [98, 104]);
  put(['подмиг', 'флирт', 'wink'], [105, 112]);
  put(['спать', 'сон', 'устал', 'sleep', 'tired'], [97]);
  put(['очки', 'sunglasses'], [125]);
  put(['палец', 'thumbs'], [126]);
  put(['тихо', 'секрет', 'shh'], [127]);
  put(['мило', 'мил', 'cute'], [124, 102]);

  return keywords;
}

const _phraseRules = <MapEntry<String, List<int>>>[
  MapEntry('до свидания', [664]),
  MapEntry('день рожден', [665]),
  MapEntry('днем рожден', [665]),
  MapEntry('happy birthday', [665]),
  MapEntry('happy bday', [665]),
  MapEntry('keep calm', [639]),
  MapEntry('call me', [640]),
  MapEntry('game over', [643]),
  MapEntry('knock out', [653]),
  MapEntry('go away', [659]),
  MapEntry('get better', [656]),
  MapEntry('time is money', [662]),
  MapEntry('be mine', [667]),
  MapEntry('nom nom', [661]),
  MapEntry('real man', [649]),
  MapEntry('i love you', [627, 667]),
  MapEntry('i am fine', [645]),
  MapEntry('im fine', [645]),
  MapEntry('get ready', [646]),
  MapEntry('thank you', [630]),
  MapEntry('best friends', [658]),
  MapEntry('good night', [97]),
  MapEntry('спокойной ночи', [97, 118]),
];

/// Приводит текст к нижнему регистру и заменяет `ё` на `е`.
String normalizeStickerWord(String text) =>
    text.toLowerCase().replaceAll('ё', 'е');

/// Разбивает текст сообщения на слова для подбора стикеров.
List<String> stickerTokens(String text) => RegExp(r'[0-9a-zа-я]+')
    .allMatches(normalizeStickerWord(text))
    .map((match) => match.group(0)!)
    .where((word) => word.isNotEmpty)
    .toList();

bool _wordMatchesKey(String word, String key) {
  if (word == key) return true;
  if (key.length < 3) return false;
  if (!word.startsWith(key)) return false;
  final extra = word.length - key.length;
  if (extra > 3) return false;
  if (key == 'кот' && word.startsWith('котор')) return false;
  if (key == 'что' && word != 'что') return false;
  if (key == 'пока' && word != 'пока') return false;
  if (key == 'друг' &&
      RegExp(r'^друг(ой|ая|ое|ие|их|им|ими|ого|ому|ую)$').hasMatch(word)) {
    return false;
  }
  return true;
}

/// Подбирает ID стикеров VK по словам из текста сообщения.
///
/// Результат упорядочен по появлению слов в тексте, без повторов.
List<int> suggestStickerIds(String text, {int limit = 10}) {
  if (limit <= 0) return const [];
  final normalized = normalizeStickerWord(text);
  if (normalized.trim().isEmpty) return const [];
  final result = <int>[];

  void addAll(Iterable<int> ids) {
    for (final id in ids) {
      if (result.length >= limit) return;
      if (!result.contains(id)) result.add(id);
    }
  }

  for (final phrase in _phraseRules) {
    if (normalized.contains(phrase.key)) addAll(phrase.value);
    if (result.length >= limit) return result;
  }

  for (final word in stickerTokens(text)) {
    String? bestKey;
    for (final key in _stickerKeywords.keys) {
      if (!_wordMatchesKey(word, key)) continue;
      if (bestKey == null || key.length > bestKey.length) bestKey = key;
    }
    if (bestKey != null) addAll(_stickerKeywords[bestKey]!);
    if (result.length >= limit) break;
  }
  return result;
}

/// Проверяет, подходит ли набор стикеров под поисковый запрос.
bool vkPackMatchesQuery(String title, String query) {
  final q = normalizeStickerWord(query).trim();
  if (q.isEmpty) return true;
  if (normalizeStickerWord(title).contains(q)) return true;
  final aliases = _packAliases[title] ?? const <String>[];
  for (final alias in aliases) {
    if (alias.contains(q) || (q.length >= 3 && q.contains(alias))) {
      return true;
    }
  }
  return false;
}
