import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import 'api.dart';
import 'screens/home_screen.dart';
import 'screens/login_screen.dart';
import 'util.dart';
import 'widgets/neo_loader.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: ink,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: ink,
    systemNavigationBarIconBrightness: Brightness.light,
  ));
  runApp(const NeoApp());
}

class NeoApp extends StatelessWidget {
  const NeoApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Grustnogram Neo',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          brightness: Brightness.dark,
          scaffoldBackgroundColor: ink,
          colorScheme:
              const ColorScheme.dark(primary: Colors.white, surface: panel),
          textTheme: GoogleFonts.manropeTextTheme(ThemeData.dark().textTheme),
          useMaterial3: true,
          splashFactory: InkSparkle.splashFactory,
          appBarTheme: const AppBarTheme(
            backgroundColor: ink,
            surfaceTintColor: Colors.transparent,
          ),
        ),
        home: const Gate(),
      );
}

/// Решает, что показать при запуске: вход или ленту.
class Gate extends StatefulWidget {
  const Gate({super.key});

  @override
  State<Gate> createState() => _GateState();
}

class _GateState extends State<Gate> {
  bool checking = true;
  bool signed = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    try {
      if (await Api.hasToken()) {
        await Api.me();
        signed = true;
      }
    } on ApiException catch (e) {
      // Разлогиниваем только при явном отказе в авторизации (код 4 / 401 / 403).
      // Ошибки сервера, 404 и прочие 4xx не повод стирать сессию.
      if (e.isAuth) {
        await Api.logout();
        signed = false;
      } else {
        signed = true;
      }
    } catch (_) {
      // Нет сети или таймаут: сессию сохраняем, ошибки покажет лента.
      signed = true;
    }
    if (mounted) setState(() => checking = false);
  }

  @override
  Widget build(BuildContext context) {
    if (checking) {
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              NeoLoader(height: 150),
              SizedBox(height: 6),
              Text(
                'GRUSTNOGRAM NEO',
                style: TextStyle(
                  fontSize: 10,
                  letterSpacing: 4,
                  color: muted,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      );
    }
    return signed ? const HomeScreen() : const LoginScreen();
  }
}
