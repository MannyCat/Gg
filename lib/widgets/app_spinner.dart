import 'package:flutter/material.dart';

/// Нейтральный индикатор загрузки для экранов и списков.
/// Рукописный прелоадер «neo.» показывается только при запуске приложения.
class AppSpinner extends StatelessWidget {
  const AppSpinner({super.key, this.size = 26});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SizedBox(
        width: size,
        height: size,
        child: CircularProgressIndicator(
          strokeWidth: 2.2,
          color: Colors.white.withValues(alpha: 0.72),
          backgroundColor: Colors.white.withValues(alpha: 0.12),
        ),
      ),
    );
  }
}
