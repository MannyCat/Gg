import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_info.dart';
import '../updates.dart';
import '../util.dart';

const _accentCyan = Color(0xFF27E8FF);
const _accentMagenta = Color(0xFFFF2E88);

String formatBytes(int? bytes) {
  if (bytes == null || bytes <= 0) return '';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} КБ';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} МБ';
}

/// Открывает страницу релиза или прямой файл APK во внешнем браузере.
Future<void> openRelease(NeoRelease release, {bool preferApk = true}) async {
  final target = preferApk
      ? (release.apkUrl ?? release.pageUrl)
      : release.pageUrl;
  final uri = Uri.tryParse(target);
  if (uri == null || !uri.hasScheme) {
    throw const UpdateException('Ссылка на релиз некорректна.');
  }
  final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!ok) {
    throw const UpdateException('Не удалось открыть ссылку в браузере.');
  }
}

/// Диалог «Доступно обновление» с описанием релиза и кнопкой загрузки.
Future<void> showUpdateDialog(
  BuildContext context, {
  required NeoRelease release,
}) {
  final size = formatBytes(release.apkSize);
  final hasApk = release.apkUrl != null;
  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      final notes = release.notes;
      return AlertDialog(
        backgroundColor: const Color(0xFF14151B),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
        titlePadding: const EdgeInsets.fromLTRB(22, 22, 22, 8),
        contentPadding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
        title: Row(
          children: [
            const _GlitchBadge(),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Доступно обновление',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'NEO $release.version  ·  у вас $neoVersion',
                    style: const TextStyle(
                      fontSize: 12,
                      color: muted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (notes.isNotEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.04),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      notes,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.45,
                        color: Colors.white70,
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                Text(
                  hasApk
                      ? 'APK${size.isEmpty ? '' : ' · $size'} откроется в браузере. После загрузки установите файл, разрешив установку из этого источника.'
                      : 'Файл APK в релизе не найден — откроется страница релиза на GitHub.',
                  style: const TextStyle(fontSize: 12, color: muted, height: 1.4),
                ),
              ],
            ),
          ),
        ),
        actionsPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Позже', style: TextStyle(color: muted)),
          ),
          TextButton(
            onPressed: () async {
              try {
                await openRelease(release, preferApk: false);
              } catch (e) {
                if (dialogContext.mounted) {
                  snack(dialogContext, cleanError(e));
                }
              }
            },
            child: const Text('Релиз на GitHub'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: Colors.black,
            ),
            onPressed: () async {
              try {
                await openRelease(release, preferApk: hasApk);
              } catch (e) {
                if (dialogContext.mounted) {
                  snack(dialogContext, cleanError(e));
                }
              }
            },
            icon: Icon(
              hasApk ? Icons.download_rounded : Icons.open_in_new_rounded,
              size: 18,
            ),
            label: Text(hasApk ? 'Скачать APK' : 'Открыть релиз'),
          ),
        ],
      );
    },
  );
}

/// Диалог, когда установлена последняя версия.
Future<void> showUpToDateDialog(BuildContext context, NeoRelease release) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: const Color(0xFF14151B),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
      ),
      title: const Text(
        'Обновлений нет',
        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
      ),
      content: Text(
        'Установлена последняя версия NEO $neoVersion.\nПоследний релиз на GitHub: ${release.version}.',
        style: const TextStyle(height: 1.45, color: Colors.white70),
      ),
      actions: [
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Colors.white,
            foregroundColor: Colors.black,
          ),
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Отлично'),
        ),
      ],
    ),
  );
}

/// Диалог ошибки проверки обновлений.
Future<void> showUpdateErrorDialog(BuildContext context, String message) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: const Color(0xFF14151B),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
      ),
      title: const Text(
        'Не удалось проверить обновления',
        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
      ),
      content: Text(
        message,
        style: const TextStyle(height: 1.45, color: Colors.white70),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Закрыть'),
        ),
      ],
    ),
  );
}

class _GlitchBadge extends StatelessWidget {
  const _GlitchBadge();

  @override
  Widget build(BuildContext context) => const SizedBox(
        width: 38,
        height: 38,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: 0,
              top: 1,
              child: Text(
                'N',
                style: TextStyle(
                  fontSize: 27,
                  fontWeight: FontWeight.w900,
                  color: _accentCyan,
                  height: 1,
                ),
              ),
            ),
            Positioned(
              left: 4,
              top: 1,
              child: Text(
                'N',
                style: TextStyle(
                  fontSize: 27,
                  fontWeight: FontWeight.w900,
                  color: _accentMagenta,
                  height: 1,
                ),
              ),
            ),
            Positioned(
              left: 2,
              top: 1,
              child: Text(
                'N',
                style: TextStyle(
                  fontSize: 27,
                  fontWeight: FontWeight.w900,
                  color: Colors.white,
                  height: 1,
                ),
              ),
            ),
          ],
        ),
      );
}
