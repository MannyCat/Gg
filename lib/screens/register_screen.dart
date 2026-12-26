import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../api.dart';
import '../util.dart';
import 'home_screen.dart';

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final email = TextEditingController();
  final pass = TextEditingController();
  final name = TextEditingController();
  final code = TextEditingController();
  bool busy = false;
  bool obscure = true;
  bool needCode = false;
  bool phonePending = false;
  String? error;
  String? notice;

  void _goHome() {
    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => const HomeScreen()),
    );
  }

  Future<void> submit() async {
    if (needCode) return _activate();
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      final nick = name.text.trim();
      final mail = email.text.trim();
      if (nick.length < 2) {
        throw ApiException('Имя пользователя должно быть не короче 2 символов.');
      }
      if (!mail.contains('@') || mail.length < 5) {
        throw ApiException('Укажите корректную электронную почту.');
      }
      if (pass.text.length < 8) {
        throw ApiException('Пароль должен быть не короче 8 символов.');
      }
      final result = await Api.register(mail, pass.text, nick);
      if (!mounted) return;
      if (await Api.hasToken()) {
        try {
          await Api.me();
        } catch (_) {
          // Токен уже сохранён; профиль догрузится на главном экране.
        }
        _goHome();
        return;
      }
      final map = asMap(result);
      if (pick(map, ['phone_key']) != null) {
        setState(() {
          phonePending = true;
          notice = 'Аккаунт создан, но сервер просит подтвердить телефон. '
              'Завершите активацию на сайте grustnogram.ru, затем войдите.';
        });
        return;
      }
      setState(() {
        needCode = true;
        notice = 'Аккаунт создан. Мы отправили код активации на почту '
            '$mail — введите его ниже (или вставьте ссылку из письма).';
      });
    } catch (e) {
      if (mounted) setState(() => error = cleanError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _activate() async {
    if (busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final raw = code.text.trim();
      if (raw.isEmpty) {
        throw ApiException('Введите код активации из письма.');
      }
      final gotToken = await Api.activate(raw);
      if (!mounted) return;
      if (gotToken) {
        try {
          await Api.me();
        } catch (_) {}
        _goHome();
        return;
      }
      // Сервер не вернул токен — пробуем войти с почтой и паролем.
      await Api.login(email.text.trim(), pass.text);
      await Api.me();
      _goHome();
    } catch (e) {
      if (mounted) setState(() => error = cleanError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    email.dispose();
    pass.dispose();
    name.dispose();
    code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(26, 40, 26, 24),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: MediaQuery.of(context).size.height - 120,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 40),
                  Text(
                    'neo.',
                    style: GoogleFonts.manrope(
                      fontSize: 68,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -6,
                    ),
                  ),
                  const SizedBox(height: 7),
                  const Text(
                    'ТИШЕ. ЧЕСТНЕЕ. БЛИЖЕ.',
                    style:
                        TextStyle(fontSize: 10, letterSpacing: 3, color: muted),
                  ),
                  const SizedBox(height: 52),
                  Text(
                    needCode ? 'Подтверди почту' : 'Создай аккаунт',
                    style: const TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    needCode
                        ? 'Остался один шаг — активация по коду из письма.'
                        : 'Зарегистрируйся в Грустнограме',
                    style: const TextStyle(color: muted),
                  ),
                  const SizedBox(height: 28),
                  if (notice != null)
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 16),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFF16243A),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(
                            Icons.mark_email_unread_outlined,
                            size: 18,
                            color: Color(0xFF9CC4FF),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              notice!,
                              style: const TextStyle(
                                color: Color(0xFFCFE0FF),
                                fontSize: 12,
                                height: 1.45,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (!needCode && !phonePending) ...[
                    TextField(
                      controller: name,
                      textCapitalization: TextCapitalization.words,
                      style: const TextStyle(color: Colors.white),
                      decoration: dec('Имя пользователя (ник)'),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: email,
                      keyboardType: TextInputType.emailAddress,
                      autocorrect: false,
                      style: const TextStyle(color: Colors.white),
                      decoration: dec('Электронная почта'),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: pass,
                      obscureText: obscure,
                      onSubmitted: (_) => busy ? null : submit(),
                      style: const TextStyle(color: Colors.white),
                      decoration: dec('Пароль (от 8 символов)').copyWith(
                        suffixIcon: IconButton(
                          onPressed: () => setState(() => obscure = !obscure),
                          icon: Icon(obscure
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined),
                        ),
                      ),
                    ),
                  ],
                  if (needCode)
                    TextField(
                      controller: code,
                      autocorrect: false,
                      minLines: 1,
                      maxLines: 3,
                      onSubmitted: (_) => busy ? null : _activate(),
                      style: const TextStyle(color: Colors.white),
                      decoration: dec('Код активации или ссылка из письма'),
                    ),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: Text(error!,
                          style: const TextStyle(color: Colors.redAccent)),
                    ),
                  const SizedBox(height: 22),
                  if (!phonePending)
                    SizedBox(
                      width: double.infinity,
                      height: 56,
                      child: FilledButton(
                        onPressed: busy ? null : submit,
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: Colors.black,
                        ),
                        child: busy
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : Text(
                                needCode
                                    ? 'АКТИВИРОВАТЬ'
                                    : 'ЗАРЕГИСТРИРОВАТЬСЯ',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.5,
                                ),
                              ),
                      ),
                    ),
                  if (needCode)
                    Center(
                      child: TextButton(
                        onPressed: busy
                            ? null
                            : () => setState(() {
                                  needCode = false;
                                  error = null;
                                  notice = null;
                                }),
                        child: const Text(
                          'Изменить данные регистрации',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                  const SizedBox(height: 10),
                  Center(
                    child: TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text(
                        'Уже есть аккаунт? Войти',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
                  const SizedBox(height: 30),
                  const Center(
                    child: Text(
                      'НЕОФИЦИАЛЬНЫЙ КЛИЕНТ',
                      style: TextStyle(
                        color: Colors.white30,
                        fontSize: 9,
                        letterSpacing: 1.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}
