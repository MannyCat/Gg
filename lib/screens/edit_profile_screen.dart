import 'package:flutter/material.dart';

import '../api.dart';
import '../util.dart';

/// Редактирование своего профиля: PUT /users/self.
/// Закрывается с результатом true, если профиль сохранён.
class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen({super.key, required this.me});

  final Map<String, dynamic> me;

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  late final TextEditingController name;
  late final TextEditingController nickname;
  late final TextEditingController about;
  late final TextEditingController url;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    final m = widget.me;
    name = TextEditingController(text: text(m, ['name']));
    nickname = TextEditingController(text: text(m, ['nickname']));
    about = TextEditingController(text: text(m, ['about', 'bio']));
    url = TextEditingController(text: text(m, ['url']));
  }

  @override
  void dispose() {
    name.dispose();
    nickname.dispose();
    about.dispose();
    url.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (nickname.text.trim().isEmpty) {
      snack(context, 'Никнейм не может быть пустым.');
      return;
    }
    setState(() => busy = true);
    try {
      await Api.editProfile(
        name: name.text.trim(),
        nickname: nickname.text.trim(),
        about: about.text.trim(),
        url: url.text.trim(),
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Редактировать профиль')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            TextField(controller: name, decoration: dec('Имя')),
            const SizedBox(height: 12),
            TextField(
              controller: nickname,
              autocorrect: false,
              decoration: dec('Никнейм'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: about,
              maxLines: 4,
              maxLength: 300,
              decoration: dec('О себе'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: url,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: dec('Ссылка'),
            ),
            const SizedBox(height: 20),
            SizedBox(
              height: 54,
              child: FilledButton(
                onPressed: busy ? null : _save,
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
                    : const Text('СОХРАНИТЬ',
                        style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ),
          ],
        ),
      );
}
