import 'package:flutter/material.dart';

import '../core/app_colors.dart';
import '../services/app_update_service.dart';
import '../services/github_update_service.dart';
import 'primary_button.dart';

class AppUpdateDialog extends StatefulWidget {
  final GithubReleaseInfo release;

  const AppUpdateDialog({super.key, required this.release});

  static Future<void> show(
    BuildContext context, {
    required GithubReleaseInfo release,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AppUpdateDialog(release: release),
    );
  }

  @override
  State<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<AppUpdateDialog> {
  final AppUpdateService _service = AppUpdateService();
  bool _started = false;

  @override
  Widget build(BuildContext context) {
    final isDark = AppColors.isDark(context);
    final titleColor = isDark ? AppColors.darkText : AppColors.textDark;
    final subColor = isDark ? AppColors.darkTextSecondary : AppColors.textGrey;
    final cardColor = isDark ? AppColors.darkSurface : Colors.white;
    final changes = widget.release.changeList;

    return ValueListenableBuilder<AppUpdateState>(
      valueListenable: _service.state,
      builder: (context, state, _) {
        final downloading = state.status == AppUpdateStatus.downloading;
        final installing = state.status == AppUpdateStatus.installing;
        final progress = state.total > 0
            ? (state.received / state.total).clamp(0.0, 1.0)
            : 0.0;

        return AlertDialog(
          backgroundColor: cardColor,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: isDark ? AppColors.darkSurfaceVariant : const Color(0xFFEEF2FF),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.system_update_rounded,
                  color: isDark ? AppColors.primaryDark : AppColors.primary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Pembaruan tersedia',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: titleColor,
                  ),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Versi ${state.currentVersion.isEmpty ? 'saat ini' : state.currentVersion} → ${widget.release.version}',
                    style: TextStyle(fontSize: 13, color: subColor),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Yang baru di versi ini',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: titleColor,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (changes.isEmpty)
                    Text(
                      widget.release.body.isEmpty
                          ? 'Deskripsi pembaruan belum ditulis di GitHub.'
                          : widget.release.body,
                      style: TextStyle(fontSize: 13, height: 1.45, color: subColor),
                    )
                  else
                    ...changes.map(
                      (item) => Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.check_circle_outline_rounded,
                              size: 16,
                              color: isDark ? AppColors.primaryDark : AppColors.primary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                item,
                                style: TextStyle(fontSize: 13, height: 1.35, color: subColor),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (downloading || installing) ...[
                    const SizedBox(height: 18),
                    LinearProgressIndicator(
                      value: installing ? null : progress,
                      color: isDark ? AppColors.primaryDark : AppColors.primary,
                      backgroundColor: isDark
                          ? AppColors.darkSurfaceVariant
                          : const Color(0xFFE4E7EC),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      installing
                          ? 'Menunggu konfirmasi pemasangan dari sistem...'
                          : 'Mengunduh pembaruan ${(progress * 100).round()}%',
                      style: TextStyle(fontSize: 12, color: subColor),
                    ),
                  ] else if (state.message != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      state.message!,
                      style: const TextStyle(fontSize: 12, color: Color(0xFFB91C1C)),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            if (!_started)
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text('Nanti', style: TextStyle(color: subColor)),
              ),
            if (!_started)
              PrimaryButton(
                text: 'Perbarui sekarang',
                isLoading: downloading || installing,
                onPressed: () async {
                  final navigator = Navigator.of(context);
                  setState(() => _started = true);
                  final ok = await _service.downloadAndInstall(widget.release);
                  if (ok) navigator.pop();
                },
              ),
            if (_started && !downloading && !installing)
              PrimaryButton(
                text: 'Coba lagi',
                onPressed: () => _service.downloadAndInstall(widget.release),
              ),
          ],
        );
      },
    );
  }
}
