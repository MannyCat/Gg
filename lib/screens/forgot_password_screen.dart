import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../api.dart';
import '../util.dart';

class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({super.key});

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  final emailController = TextEditingController();
  bool busy = false;
  bool sent = false;
  String? error;

  Future<void> submit() async {
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await Api.forgotPassword(emailController.text.trim());
      setState(() => sent = true);
    } catch (e) {
      if (mounted) setState(() => error = cleanError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    emailController.dispose();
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
                    'Восстановление пароля',
                    style: TextStyle(fontSize: 10, letterSpacing: 3, color: muted),
                  ),
                  const SizedBox(height: 52),
                  if (!sent) ...[
                    const Text(
                      'Введите ваш email',
                      style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: emailController,
                      decoration: const InputDecoration(
                        border: InputBorder.none,
                        hintText: 'your@email.com',
                        prefixIcon: Icon(Icons.email_outlined, color: muted),
                      ),
                    ),
                    const SizedBox(height: 30),
                    busy
                        ? const CircularProgressIndicator()
                        : SizedBox(
                            width: double.infinity,
                            height: 56,
                            child: FilledButton(
                              onPressed: submit,
                              style: FilledButton.styleFrom(
                                backgroundColor: Colors.white,
                                foregroundColor: Colors.black,
                              ),
                              child: const Text(
                                'Отправить',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.5,
                                ),
                              ),
                            ),
                          ),
                    if (error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        error!,
                        style: const TextStyle(color: Colors.redAccent),
                      ),
                    ],
                  ] else ...[
                    const Text(
                      'Письмо с инструкцией отправлено. '
                      'Проверьте ваш email.',
                      style: TextStyle(color: Colors.white70),
                    ),
                    const SizedBox(height: 30),
                    ElevatedButton(
                      onPressed: () {
                        Navigator.pop(context);
                      },
                      child: const Text('Назад к входу'),
                    ),
                  ],
                  const SizedBox(height: 30),
                  TextButton(
                    onPressed: () {
                      Navigator.pop(context);
                    },
                    child: const Text('Назад'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
  );
}
