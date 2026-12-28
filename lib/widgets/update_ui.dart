import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../app_info.dart';
import '../update_install.dart';
import '../updates.dart';
import '../util.dart';

const _accentCyan = Color(0xFF27E8FF);
const _accentMagenta = Color(0xFFFF2E88);
const _danger = Color(0xFFFF7A90);

String formatBytes(int? bytes) {
  if (bytes == null || bytes < 0) return '';
  if (bytes < 1024) return '$bytes Б';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} КБ';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} МБ';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} ГБ';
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

/// Диалог «Доступно обновление» с описанием релиза, загрузкой APK внутри
/// приложения и прогресс-баром.
Future<void> showUpdateDialog(
  BuildContext context, {
  required NeoRelease release,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _UpdateDialog(release: release),
  );
}

enum _UpdatePhase { idle, downloading, ready, error }

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({required this.release});

  final NeoRelease release;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  _UpdatePhase _phase = _UpdatePhase.idle;
  int _received = 0;
  int? _total;
  String? _error;
  bool _permissionNeeded = false;
  bool _installBusy = false;
  File? _apk;
  http.Client? _client;
  int _runId = 0;
  bool _cancelRequested = false;

  NeoRelease get release => widget.release;
  bool get _hasApk => release.apkUrl != null;

  ButtonStyle get _filledStyle => FilledButton.styleFrom(
        backgroundColor: Colors.white,
        foregroundColor: Colors.black,
      );

  @override
  void initState() {
    super.initState();
    _total = release.apkSize;
    _loadExisting();
  }

  /// Если APK этой версии уже скачан ранее, сразу показываем «Установить».
  Future<void> _loadExisting() async {
    if (!_hasApk) return;
    final rid = _runId;
    final file = await UpdateInstaller.findDownloaded(release);
    if (!mounted || rid != _runId || _phase != _UpdatePhase.idle) return;
    if (file == null) return;
    final length = await file.length();
    if (!mounted || rid != _runId || _phase != _UpdatePhase.idle) return;
    setState(() {
      _apk = file;
      _received = length;
      _total = release.apkSize ?? length;
      _phase = _UpdatePhase.ready;
      _error = null;
    });
  }

  Future<void> _startDownload() async {
    if (!_hasApk || _phase == _UpdatePhase.downloading) return;
    final rid = ++_runId;
    final client = http.Client();
    _client = client;
    _cancelRequested = false;
    setState(() {
      _phase = _UpdatePhase.downloading;
      _received = 0;
      _total =
          release.apkSize != null && release.apkSize! > 0 ? release.apkSize : null;
      _error = null;
      _permissionNeeded = false;
      _installBusy = false;
      _apk = null;
    });
    try {
      // Не перерисовываем диалог на каждую порцию потока (их тысячи):
      // прогресс-бар обновляется не чаще ~20 раз в секунду, а итог —
      // отдельным setState после завершения загрузки.
      var lastPaint = DateTime.fromMillisecondsSinceEpoch(0);
      const paintEvery = Duration(milliseconds: 50);
      final file = await UpdateInstaller.downloadApk(
        release,
        client: client,
        onProgress: (received, total) {
          if (!mounted || rid != _runId) return;
          final now = DateTime.now();
          final finished =
              total != null && total > 0 && received >= total;
          if (!finished && now.difference(lastPaint) < paintEvery) return;
          lastPaint = now;
          setState(() {
            _received = received;
            if (total != null && total > 0) _total = total;
          });
        },
        isCancelled: () => _cancelRequested || rid != _runId,
      );
      if (!mounted || rid != _runId) return;
      final length = await file.length();
      if (!mounted || rid != _runId) return;
      setState(() {
        _apk = file;
        _received = length;
        _total = length;
        _phase = _UpdatePhase.ready;
        _error = null;
      });
    } on UpdateException catch (e) {
      if (!mounted || rid != _runId) return;
      setState(() {
        _phase = _UpdatePhase.error;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted || rid != _runId) return;
      setState(() {
        _phase = _UpdatePhase.error;
        _error = cleanError(e);
      });
    } finally {
      if (identical(_client, client)) _client = null;
      client.close();
    }
  }

  void _cancelDownload() {
    if (_phase != _UpdatePhase.downloading) return;
    _cancelRequested = true;
    _runId++;
    final client = _client;
    _client = null;
    client?.close();
    setState(() {
      _phase = _UpdatePhase.idle;
      _received = 0;
      _total =
          release.apkSize != null && release.apkSize! > 0 ? release.apkSize : null;
      _error = null;
      _permissionNeeded = false;
    });
  }

  Future<void> _install() async {
    final apk = _apk;
    if (apk == null || _installBusy) return;
    setState(() {
      _installBusy = true;
      _error = null;
    });
    try {
      final result = await UpdateInstaller.installApk(
        apk,
        sha256: release.apkSha256,
      );
      if (!mounted) return;
      setState(() {
        _installBusy = false;
        _permissionNeeded =
            result == UpdateInstallResult.permissionRequired;
      });
      if (result == UpdateInstallResult.started) {
        snack(context, 'Открыт системный установщик Android.');
      }
    } on UpdateException catch (e) {
      if (!mounted) return;
      setState(() {
        _installBusy = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _installBusy = false;
        _error = cleanError(e);
      });
    }
  }

  Future<void> _openRelease({required bool preferApk}) async {
    if (_phase == _UpdatePhase.downloading) return;
    try {
      await openRelease(release, preferApk: preferApk);
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    }
  }

  @override
  void dispose() {
    _runId++;
    _cancelRequested = true;
    final client = _client;
    _client = null;
    client?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final downloading = _phase == _UpdatePhase.downloading;
    final notes = release.notes;
    return PopScope(
      canPop: !downloading,
      child: AlertDialog(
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
                    'NEO ${release.version}  ·  у вас $neoVersion',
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
                if (notes.isNotEmpty) const SizedBox(height: 12),
                _statusPanel(),
              ],
            ),
          ),
        ),
        actionsPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
        actions: _actions(),
      ),
    );
  }

  Widget _statusPanel() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(14),
      ),
      child: switch (_phase) {
        _UpdatePhase.idle => _idleInfo(),
        _UpdatePhase.downloading => _downloadingInfo(),
        _UpdatePhase.ready => _readyInfo(),
        _UpdatePhase.error => _errorInfo(),
      },
    );
  }

  Widget _idleInfo() {
    final size = formatBytes(release.apkSize);
    final text = _hasApk
        ? 'APK${size.isEmpty ? '' : ' · $size'} скачается прямо в приложении с прогресс-баром. После загрузки откроется системный установщик Android — подтвердите установку.'
        : 'Файл APK в релизе не найден — откроется страница релиза на GitHub.';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Обновление внутри приложения',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        Text(
          text,
          style: const TextStyle(fontSize: 12, color: muted, height: 1.4),
        ),
      ],
    );
  }

  Widget _downloadingInfo() {
    final total = _total != null && _total! > 0 ? _total! : null;
    final value = total == null
        ? null
        : (_received / total).clamp(0.0, 1.0).toDouble();
    final percent = value == null ? '…' : '${(value * 100).floor()}%';
    final bytes = total == null
        ? formatBytes(_received)
        : '${formatBytes(_received)} / ${formatBytes(total)}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Скачивание обновления',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
              ),
            ),
            Text(
              percent,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: _accentCyan,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _NeoProgressBar(value: value),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text(
                bytes,
                style: const TextStyle(
                  fontSize: 12,
                  color: muted,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const Text(
              'Можно отменить',
              style: TextStyle(fontSize: 11, color: muted),
            ),
          ],
        ),
      ],
    );
  }

  Widget _readyInfo() {
    final size = formatBytes(_received);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Row(
          children: [
            Icon(Icons.check_circle_rounded, size: 17, color: _accentCyan),
            SizedBox(width: 7),
            Expanded(
              child: Text(
                'APK готов к установке',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        const _NeoProgressBar(value: 1),
        const SizedBox(height: 8),
        Text(
          '${size.isEmpty ? '' : '$size · '}версия ${release.version}',
          style: const TextStyle(
            fontSize: 12,
            color: muted,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        if (_permissionNeeded)
          const Text(
            'Разрешите установку из этого источника в открывшихся настройках Android, затем вернитесь в приложение и нажмите «Установить».',
            style: TextStyle(fontSize: 12, color: _accentCyan, height: 1.4),
          )
        else if (_error != null)
          Text(
            _error!,
            style: const TextStyle(fontSize: 12, color: _danger, height: 1.4),
          )
        else
          const Text(
            'Нажмите «Установить» — откроется системный установщик Android. Подтвердите обновление; данные и вход сохранятся.',
            style: TextStyle(fontSize: 12, color: muted, height: 1.4),
          ),
      ],
    );
  }

  Widget _errorInfo() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Row(
          children: [
            Icon(Icons.error_outline_rounded, size: 17, color: _danger),
            SizedBox(width: 7),
            Expanded(
              child: Text(
                'Не удалось скачать обновление',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          _error ?? 'Что-то пошло не так. Попробуйте ещё раз.',
          style: const TextStyle(fontSize: 12, color: _danger, height: 1.4),
        ),
        const SizedBox(height: 6),
        const Text(
          'Можно повторить загрузку или открыть релиз на GitHub в браузере.',
          style: TextStyle(fontSize: 12, color: muted, height: 1.4),
        ),
      ],
    );
  }

  List<Widget> _actions() {
    if (_phase == _UpdatePhase.downloading) {
      return [
        TextButton(
          onPressed: _cancelDownload,
          child: const Text('Отмена', style: TextStyle(color: muted)),
        ),
      ];
    }
    final later = TextButton(
      onPressed: () => Navigator.pop(context),
      child: const Text('Позже', style: TextStyle(color: muted)),
    );
    if (!_hasApk) {
      return [
        later,
        FilledButton.icon(
          style: _filledStyle,
          onPressed: () => _openRelease(preferApk: false),
          icon: const Icon(Icons.open_in_new_rounded, size: 18),
          label: const Text('Открыть релиз'),
        ),
      ];
    }
    if (_phase == _UpdatePhase.ready) {
      final installError = _error != null;
      return [
        later,
        if (installError)
          TextButton(
            onPressed: _installBusy ? null : _startDownload,
            child: const Text('Скачать заново'),
          ),
        FilledButton.icon(
          style: _filledStyle,
          onPressed: _installBusy ? null : _install,
          icon: _installBusy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.black,
                  ),
                )
              : const Icon(Icons.system_update_alt_rounded, size: 18),
          label: const Text('Установить'),
        ),
      ];
    }
    final failed = _phase == _UpdatePhase.error;
    return [
      later,
      TextButton(
        onPressed: () => _openRelease(preferApk: false),
        child: const Text('Релиз на GitHub'),
      ),
      FilledButton.icon(
        style: _filledStyle,
        onPressed: _startDownload,
        icon: Icon(
          failed ? Icons.refresh_rounded : Icons.download_rounded,
          size: 18,
        ),
        label: Text(failed ? 'Повторить' : 'Скачать APK'),
      ),
    ];
  }
}

class _NeoProgressBar extends StatelessWidget {
  const _NeoProgressBar({this.value});

  final double? value;

  @override
  Widget build(BuildContext context) {
    final v = value;
    final percent = v == null ? null : '${(v * 100).round()}%';
    return Semantics(
      label: 'Загрузка обновления',
      value: percent,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(99),
        child: SizedBox(
          height: 10,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: Colors.white.withValues(alpha: 0.08)),
              if (v == null)
                const LinearProgressIndicator(
                  minHeight: 10,
                  backgroundColor: Colors.transparent,
                  color: _accentCyan,
                )
              else if (v > 0)
                Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: v.clamp(0.0, 1.0),
                    heightFactor: 1,
                    child: const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [_accentCyan, _accentMagenta],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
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
