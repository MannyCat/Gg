import 'package:flutter/material.dart';

import '../app_info.dart';
import '../local_store.dart';
import '../notifications.dart';
import '../settings.dart';
import '../util.dart';
import '../widgets/app_text_scale.dart';

/// Настройки Neo: размер шрифта, AMOLED-тема, очистка кэша.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  int _cacheBytes = 0;
  bool _clearing = false;

  @override
  void initState() {
    super.initState();
    _loadSize();
  }

  Future<void> _loadSize() async {
    final size = await LocalStore.sizeBytes();
    if (mounted) setState(() => _cacheBytes = size);
  }

  String _sizeLabel(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} МБ';
    }
    if (bytes >= 1024) return '${(bytes / 1024).ceil()} КБ';
    return '$bytes Б';
  }

  Future<void> _setNotificationsEnabled(bool value) async {
    if (value) {
      final ok = await NeoNotify.requestPermission();
      if (!ok) {
        if (mounted) {
          snack(
            context,
            'Уведомления запрещены в настройках Android. Разрешите их для приложения «Grustnogram Neo».',
          );
        }
        return;
      }
    }
    await AppSettings.setNotificationsEnabled(value);
  }

  Future<void> _clearCache() async {
    if (_clearing) return;
    setState(() => _clearing = true);
    await LocalStore.clearAll();
    if (mounted) {
      setState(() {
        _clearing = false;
        _cacheBytes = 0;
      });
      snack(context, 'Кэш и черновики очищены.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const NeoAppBarTitle('Настройки')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          const Text(
            'ЧАТЫ',
            style: TextStyle(
              color: muted,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
            decoration: BoxDecoration(
              color: panel,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Размер шрифта',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    ValueListenableBuilder<double>(
                      valueListenable: AppSettings.chatFontSize,
                      builder: (_, size, __) => Text(
                        '${size.round()}',
                        style: const TextStyle(
                          color: muted,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                ValueListenableBuilder<double>(
                  valueListenable: AppSettings.chatFontSize,
                  builder: (_, size, __) => Slider(
                    value: size.clamp(12, 22),
                    min: 12,
                    max: 22,
                    divisions: 10,
                    label: '${size.round()}',
                    onChanged: (v) =>
                        AppSettings.setChatFontSize(v.roundToDouble()),
                  ),
                ),
                const Text(
                  'Пример текста',
                  style: TextStyle(color: muted, fontSize: 12),
                ),
                const SizedBox(height: 8),
                ValueListenableBuilder<double>(
                  valueListenable: AppSettings.chatFontSize,
                  builder: (_, __, ___) => Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                    decoration: BoxDecoration(
                      color: soft,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: const Text(
                      'Привет! Так выглядит текст сообщения.',
                      style: TextStyle(
                        fontSize: AppSettings.baseFontSize,
                        height: 1.35,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
          const SizedBox(height: 18),
          const Text(
            'УВЕДОМЛЕНИЯ',
            style: TextStyle(
              color: muted,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: panel,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              children: [
                ValueListenableBuilder<bool>(
                  valueListenable: AppSettings.notificationsEnabled,
                  builder: (_, enabled, __) => SwitchListTile(
                    title: const Text(
                      'Уведомления о сообщениях',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: const Text(
                      'Присылать системные уведомления о новых сообщениях, когда приложение свёрнуто или экран выключен. Для отдельной беседы уведомления можно отключить в её меню.',
                      style: TextStyle(color: muted, fontSize: 12),
                    ),
                    value: enabled,
                    onChanged: _setNotificationsEnabled,
                  ),
                ),
                const Divider(height: 1, color: Colors.white10),
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.tune_rounded, size: 20),
                  title: const Text(
                    'Системные настройки уведомлений',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded, color: muted),
                  onTap: NeoNotify.openSettings,
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          const Text(
            'ОФОРМЛЕНИЕ',
            style: TextStyle(
              color: muted,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: panel,
              borderRadius: BorderRadius.circular(16),
            ),
            child: ValueListenableBuilder<bool>(
              valueListenable: AppSettings.amoled,
              builder: (_, amoled, __) => SwitchListTile(
                title: const Text(
                  'AMOLED-тема',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: const Text(
                  'Чистый чёрный фон — экономит батарею на AMOLED-экранах',
                  style: TextStyle(color: muted, fontSize: 12),
                ),
                value: amoled,
                onChanged: (v) => AppSettings.setAmoled(v),
              ),
            ),
          ),
          const SizedBox(height: 18),
          const Text(
            'ПАМЯТЬ',
            style: TextStyle(
              color: muted,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: panel,
              borderRadius: BorderRadius.circular(16),
            ),
            child: ListTile(
              leading: const Icon(Icons.cleaning_services_outlined),
              title: const Text(
                'Очистить кэш и черновики',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                'Сохранённые сообщения, черновики и очередь отправки · '
                '${_sizeLabel(_cacheBytes)}',
                style: const TextStyle(color: muted, fontSize: 12),
              ),
              trailing: _clearing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.delete_outline_rounded),
              onTap: _clearCache,
            ),
          ),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: panel,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              children: [
                const Icon(Icons.info_outline_rounded, color: muted, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Grustnogram Neo $neoVersion ($neoBuild)',
                    style: const TextStyle(color: muted, fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
