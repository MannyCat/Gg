import 'package:flutter/material.dart';

import '../media_saver.dart';
import '../util.dart';

/// Просмотр фото на весь экран с масштабированием.
class ImageViewer extends StatelessWidget {
  const ImageViewer({super.key, required this.url});

  final String url;

  static void open(BuildContext context, String url) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ImageViewer(url: url)),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          iconTheme: const IconThemeData(color: Colors.white),
          actions: [
            IconButton(
              tooltip: 'Сохранить в галерею',
              onPressed: () => MediaSaver.saveUrl(context, url),
              icon: const Icon(Icons.download_rounded),
            ),
          ],
        ),
        body: Center(
          child: InteractiveViewer(
            minScale: 1,
            maxScale: 5,
            child: Image.network(
              url,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => const Icon(
                Icons.broken_image_outlined,
                color: muted,
                size: 48,
              ),
              loadingBuilder: (c, child, progress) => progress == null
                  ? child
                  : const Center(child: CircularProgressIndicator(strokeWidth: 1.5)),
            ),
          ),
        ),
      );
}
