/// Сведения о сборке приложения.
///
/// Версия должна совпадать с `version:` в `pubspec.yaml` (без суффикса `+N`).
const String neoVersion = '0.11.0';

/// Номер сборки (суффикс `+N` в `pubspec.yaml`).
const int neoBuild = 15;

/// Репозиторий GitHub в формате `owner/repo`, из релизов которого
/// приложение берёт обновления. Задаётся при сборке:
/// `--dart-define=GITHUB_REPO=owner/repo`.
/// В GitHub Actions подставляется автоматически (`${{ github.repository }}`).
const String neoGithubRepo = String.fromEnvironment('GITHUB_REPO');
