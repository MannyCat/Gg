import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import 'api.dart';
import 'realtime.dart';
import 'screens/home_screen.dart';
import 'screens/login_screen.dart';
import 'settings.dart';
import 'util.dart';
import 'widgets/app_text_scale.dart';
import 'widgets/neo_loader.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  await AppSettings.load();
  _applySystemBars();
  runApp(const NeoApp());
}

void _applySystemBars() {
  SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
    statusBarColor: ink,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: ink,
    systemNavigationBarIconBrightness: Brightness.light,
  ));
}

class NeoApp extends StatelessWidget {
  const NeoApp({super.key});

  @override
  Widget build(BuildContext context) {
    // Перестраиваем всё приложение при смене AMOLED-темы или размера шрифта.
    return ValueListenableBuilder<bool>(
      valueListenable: AppSettings.amoled,
      builder: (_, amoled, __) => ValueListenableBuilder<double>(
        valueListenable: AppSettings.chatFontSize,
        builder: (_, __, ___) => MaterialApp(
          title: 'Grustnogram Neo',
          debugShowCheckedModeBanner: false,
          scaffoldMessengerKey: neoMessengerKey,
          theme: ThemeData(
            brightness: Brightness.dark,
            scaffoldBackgroundColor: ink,
            colorScheme:
                ColorScheme.dark(primary: Colors.white, surface: panel),
            textTheme: GoogleFonts.manropeTextTheme(ThemeData.dark().textTheme),
            useMaterial3: true,
            splashFactory: InkSparkle.splashFactory,
            appBarTheme: AppBarTheme(
              backgroundColor: ink,
              surfaceTintColor: Colors.transparent,
            ),
          ),
          // Единый размер шрифта для всего приложения: настройка из
          // «Настроек» умножается на системный масштаб шрифта.
          builder: neoAppTextScaleBuilder,
          home: const Gate(),
        ),
      ),
    );
  }
}

/// Решает, что показать при запуске: вход или ленту.
class Gate extends StatefulWidget {
  const Gate({super.key});

  @override
  State<Gate> createState() => _GateState();
}

class _GateState extends State<Gate> {
  /// Минимальное время показа прелоадера, чтобы надпись «neo.»
  /// успела прописаться ручкой, а не мелькнуть одним кадром.
  static const _minSplash = Duration(seconds: 3);

  bool checking = true;
  bool signed = false;
  final DateTime _startedAt = DateTime.now();

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    var hasToken = false;
    try {
      hasToken = await Api.hasToken();
    } catch (_) {
      // Хранилище недоступно или повреждено — считаем, что входа нет.
      hasToken = false;
    }
    if (hasToken) {
      try {
        await Api.me();
        signed = true;
      } on ApiException catch (e) {
        // Разлогиниваем только при явном отказе в авторизации (код 4 / 401 / 403).
        // Ошибки сервера, 404 и прочие 4xx не повод стирать сессию.
        if (e.isAuth) {
          await Api.logout(remote: false);
          signed = false;
        } else {
          signed = true;
        }
      } catch (_) {
        // Нет сети или таймаут: сессию сохраняем, ошибки покажет лента.
        signed = true;
      }
    }
    if (signed) {
      // Подключаем realtime-канал заранее, чтобы к открытию чата он уже был готов.
      Realtime.instance.start();
    }
    // Досматриваем прелоадер до конца, даже если сервер ответил мгновенно.
    final left = _minSplash - DateTime.now().difference(_startedAt);
    if (left > Duration.zero) {
      await Future<void>.delayed(left);
    }
    if (mounted) setState(() => checking = false);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 500),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      child: checking
          ? const Scaffold(
              key: ValueKey('neo-splash'),
              body: Stack(
                fit: StackFit.expand,
                children: [
                  // Едва заметное холодное свечение в центре экрана.
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: Alignment(0, -0.08),
                        radius: 0.62,
                        colors: [Color(0x1227E8FF), Color(0x00090909)],
                      ),
                    ),
                  ),
                  Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        NeoLoader(height: 150, caption: null),
                        SizedBox(height: 10),
                        Text(
                          'GRUSTNOGRAM NEO',
                          style: TextStyle(
                            fontSize: 10,
                            letterSpacing: 5.2,
                            color: Color(0x73FFFFFF),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            )
          : KeyedSubtree(
              key: const ValueKey('neo-content'),
              child: signed ? const HomeScreen() : const LoginScreen(),
            ),
    );
  }
}
