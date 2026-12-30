import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/hard_shadow.dart';
import '../providers/update_providers.dart';

Future<void> showUpdateDialog(
  BuildContext context, {
  required bool force,
}) async {
  await showDialog<void>(
    context: context,
    // Penyesuaian #2: dialog biasa juga barrierDismissible false.
    // Tutup hanya lewat "Nanti Saja" atau Back (Back ditangani PopScope).
    barrierDismissible: false,
    builder: (_) => _UpdateDialog(force: force),
  );
}

class _UpdateDialog extends ConsumerStatefulWidget {
  const _UpdateDialog({required this.force});

  final bool force;

  @override
  ConsumerState<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends ConsumerState<_UpdateDialog> {
  late final UpdateController _controller;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _controller = ref.read(updateControllerProvider.notifier);
  }

  @override
  void dispose() {
    // Penyesuaian #3: unduhan dibatalkan saat dialog di-dispose dengan cara apa pun.
    // Pembatalan bukan error (ditangani controller).
    _controller.handleDialogDismissed();
    super.dispose();
  }

  void _close() {
    if (_closing) return;
    _closing = true;
    Navigator.of(context).pop();
  }

  void _cancelAndClose() {
    if (_closing) return;
    _controller.cancelDownload();
    _close();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(updateControllerProvider);
    final release = state.release;
    final installed = state.installedVersion ?? '-';
    final latest = release?.version ?? '-';
    final body = (release?.body ?? '')
        .replaceAll(RegExp(r'\[force\]', caseSensitive: false), '')
        .trim();
    final isDownloading = state.status == UpdateStatus.downloading;
    final isFailed =
        state.status == UpdateStatus.downloadFailed ||
        state.status == UpdateStatus.installFailed;
    final isReady =
        state.status == UpdateStatus.readyToInstall ||
        state.status == UpdateStatus.installFailed;
    final canClose = !widget.force && !isDownloading;

    return PopScope(
      canPop: canClose || _closing,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (widget.force) return;
        if (isDownloading) {
          // Back saat mengunduh (non-force): batalkan lalu tutup.
          _cancelAndClose();
          return;
        }
        _close();
      },
      child: Dialog(
        backgroundColor: AppColors.surface,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppDecorations.radius),
          side: const BorderSide(
            color: AppColors.border,
            width: AppDecorations.borderWidth,
          ),
        ),
        child: HardShadow(
          borderRadius: BorderRadius.circular(AppDecorations.radius),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(AppDecorations.radius),
              border: Border.all(
                color: AppColors.border,
                width: AppDecorations.borderWidth,
              ),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Pembaruan tersedia',
                      style: TextStyle(
                        fontFamily: AppFonts.title,
                        fontSize: 12,
                        height: 1.6,
                        color: AppColors.border,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.goldLight,
                        borderRadius: BorderRadius.circular(
                          AppDecorations.radius,
                        ),
                        border: Border.all(
                          color: AppColors.border,
                          width: AppDecorations.borderWidth,
                        ),
                      ),
                      child: Text(
                        '$installed → $latest',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: AppColors.border,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Yang baru',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: AppColors.border,
                      ),
                    ),
                    const SizedBox(height: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 200),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(
                            AppDecorations.radius,
                          ),
                          border: Border.all(
                            color: AppColors.border,
                            width: AppDecorations.borderWidth,
                          ),
                        ),
                        child: SingleChildScrollView(
                          child: Text(
                            body.isEmpty ? 'Perbaikan dan peningkatan.' : body,
                            style: const TextStyle(
                              color: AppColors.border,
                              fontSize: 13,
                              height: 1.5,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (isDownloading) ...[
                      _DownloadProgress(progress: state.progress),
                      const SizedBox(height: 12),
                    ],
                    if (state.message != null && state.message!.isNotEmpty) ...[
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppColors.goldLight,
                          borderRadius: BorderRadius.circular(
                            AppDecorations.radius,
                          ),
                          border: Border.all(
                            color: AppColors.border,
                            width: AppDecorations.borderWidth,
                          ),
                        ),
                        child: Text(
                          state.message!,
                          style: const TextStyle(
                            color: AppColors.border,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (isDownloading) ...[
                      if (!widget.force)
                        TextButton(
                          onPressed: _cancelAndClose,
                          child: const Text('Nanti Saja'),
                        ),
                    ] else ...[
                      AppButton(
                        label: _primaryLabel(state.status),
                        onPressed: () async {
                          final controller = ref.read(
                            updateControllerProvider.notifier,
                          );
                          if (state.status == UpdateStatus.readyToInstall ||
                              state.status == UpdateStatus.installFailed) {
                            await controller.installDownloadedApk();
                          } else {
                            await controller.downloadAndInstall();
                          }
                        },
                      ),
                      const SizedBox(height: 8),
                      if (isFailed || isReady)
                        TextButton(
                          onPressed: () => ref
                              .read(updateControllerProvider.notifier)
                              .openDownloadInBrowser(),
                          child: const Text('Unduh lewat browser'),
                        ),
                      if (!widget.force && !isReady)
                        TextButton(
                          onPressed: _close,
                          child: const Text('Nanti Saja'),
                        ),
                      if (!widget.force && isReady)
                        TextButton(
                          onPressed: _close,
                          child: const Text('Tutup'),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _primaryLabel(UpdateStatus status) {
    switch (status) {
      case UpdateStatus.readyToInstall:
      case UpdateStatus.installFailed:
        return 'Pasang';
      case UpdateStatus.downloadFailed:
        return 'Coba Lagi';
      case UpdateStatus.idle:
      case UpdateStatus.checking:
      case UpdateStatus.available:
      case UpdateStatus.downloading:
        return 'Update Sekarang';
    }
  }
}

class _DownloadProgress extends StatelessWidget {
  const _DownloadProgress({required this.progress});

  final double progress;

  @override
  Widget build(BuildContext context) {
    final pct = (progress * 100).clamp(0, 100).round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Mengunduh...',
                style: TextStyle(
                  color: AppColors.border,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Text(
              '$pct%',
              style: const TextStyle(
                color: AppColors.border,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Container(
          height: 18,
          decoration: BoxDecoration(
            color: AppColors.goldLight,
            borderRadius: BorderRadius.circular(AppDecorations.radius),
            border: Border.all(
              color: AppColors.border,
              width: AppDecorations.borderWidth,
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(
              AppDecorations.radius - AppDecorations.borderWidth,
            ),
            child: LinearProgressIndicator(
              value: progress.clamp(0.0, 1.0),
              backgroundColor: Colors.transparent,
              valueColor: const AlwaysStoppedAnimation<Color>(
                AppColors.primary,
              ),
              minHeight: 18,
            ),
          ),
        ),
      ],
    );
  }
}
