import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../api.dart';
import '../util.dart';
import '../widgets/app_text_scale.dart';

/// Редактирование своего профиля: PUT /users/self (поля в query).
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
  String? avatarLink;
  String? localAvatar;
  bool avatarChanged = false;
  bool busy = false;
  bool uploading = false;

  @override
  void initState() {
    super.initState();
    final m = widget.me;
    name = TextEditingController(text: text(m, ['name']));
    nickname = TextEditingController(text: text(m, ['nickname']));
    about = TextEditingController(text: text(m, ['about', 'bio']));
    url = TextEditingController(text: text(m, ['url']));
    avatarLink = avatarUrl(m);
  }

  @override
  void dispose() {
    name.dispose();
    nickname.dispose();
    about.dispose();
    url.dispose();
    super.dispose();
  }

  Future<void> _pickAvatar() async {
    if (uploading || busy) return;
    try {
      final photo = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 90,
      );
      if (photo == null || !mounted) return;
      setState(() => uploading = true);
      final link = await Api.uploadPhoto(photo);
      if (!mounted) return;
      setState(() {
        avatarLink = link;
        localAvatar = photo.path;
        avatarChanged = true;
      });
      snack(context, 'Аватар загружен. Не забудьте сохранить профиль.');
    } catch (e) {
      if (mounted)
        snack(context, 'Не удалось загрузить аватар: ${cleanError(e)}');
    } finally {
      if (mounted) setState(() => uploading = false);
    }
  }

  Future<void> _save() async {
    if (busy || uploading) return;
    if (nickname.text.trim().isEmpty) {
      snack(context, 'Никнейм не может быть пустым.');
      return;
    }
    final link = url.text.trim();
    if (link.isNotEmpty) {
      final parsed = Uri.tryParse(link);
      if (parsed == null ||
          !parsed.hasAuthority ||
          (parsed.scheme != 'http' && parsed.scheme != 'https')) {
        snack(context, 'Ссылка должна начинаться с http:// или https://');
        return;
      }
    }
    setState(() => busy = true);
    try {
      await Api.editProfile(
        name: name.text.trim(),
        nickname: nickname.text.trim(),
        about: about.text.trim(),
        url: link,
        // Если аватар не меняли, поле avatar не отправляем — сервер
        // сохранит прежнюю ссылку.
        avatar: avatarChanged ? avatarLink : null,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) snack(context, cleanError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget _avatarPreview() {
    final label = name.text.trim().isEmpty ? '?' : name.text.trim();
    final local = localAvatar;
    if (local != null && local.isNotEmpty) {
      return CircleAvatar(
        radius: 46,
        backgroundColor: Colors.white12,
        backgroundImage: FileImage(File(local)),
      );
    }
    return avatar(label, radius: 46, fontSize: 30, url: avatarLink);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const NeoAppBarTitle('Редактировать профиль')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Center(
              child: Stack(
                children: [
                  GestureDetector(
                    onTap: _pickAvatar,
                    child: _avatarPreview(),
                  ),
                  Positioned(
                    right: -2,
                    bottom: -2,
                    child: Material(
                      color: Colors.white,
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: _pickAvatar,
                        child: Padding(
                          padding: const EdgeInsets.all(7),
                          child: uploading
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.black,
                                  ),
                                )
                              : const Icon(Icons.camera_alt_rounded,
                                  size: 18, color: Colors.black),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            const Center(
              child: Text(
                'Нажмите на аватар, чтобы сменить',
                style: TextStyle(color: muted, fontSize: 11),
              ),
            ),
            const SizedBox(height: 20),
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
                onPressed: busy || uploading ? null : _save,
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
