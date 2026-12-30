import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../data/app_version_info.dart';
import '../data/github_release_api.dart';
import '../data/update_installer.dart';
import '../models/app_release.dart';

final githubUpdateDioProvider = Provider<Dio>((ref) {
  return GithubReleaseApi.createDefaultDio();
});

final githubReleaseApiProvider = Provider<GithubReleaseApi>((ref) {
  return GithubReleaseApi(ref.watch(githubUpdateDioProvider));
});

final appVersionInfoReaderProvider = Provider<AppVersionInfoReader>((ref) {
  return const PackageInfoAppVersionInfoReader();
});

final installedAppVersionProvider = FutureProvider<AppVersionInfo>((ref) {
  return ref.watch(appVersionInfoReaderProvider).read();
});

final updateInstallerProvider = Provider<UpdateInstaller>((ref) {
  return MethodChannelUpdateInstaller();
});

final updateTempDirectoryProvider = Provider<Future<Directory> Function()>((
  ref,
) {
  return getTemporaryDirectory;
});

final updateControllerProvider =
    NotifierProvider<UpdateController, UpdateState>(UpdateController.new);

enum UpdateStatus {
  idle,
  checking,
  available,
  downloading,
  readyToInstall,
  downloadFailed,
  installFailed,
}

enum ManualCheckOutcome {
  updateAvailable,
  upToDate,
  notFound,
  rateLimited,
  failed,
}

class UpdateState {
  const UpdateState({
    this.status = UpdateStatus.idle,
    this.release,
    this.installedVersion,
    this.progress = 0,
    this.message,
    this.downloadedPath,
    this.hasCheckedThisSession = false,
  });

  final UpdateStatus status;
  final AppRelease? release;
  final String? installedVersion;
  final double progress;
  final String? message;
  final String? downloadedPath;
  final bool hasCheckedThisSession;

  bool get isBusy =>
      status == UpdateStatus.checking || status == UpdateStatus.downloading;

  UpdateState copyWith({
    UpdateStatus? status,
    Object? release = _sentinel,
    Object? installedVersion = _sentinel,
    double? progress,
    Object? message = _sentinel,
    Object? downloadedPath = _sentinel,
    bool? hasCheckedThisSession,
  }) {
    return UpdateState(
      status: status ?? this.status,
      release: identical(release, _sentinel)
          ? this.release
          : release as AppRelease?,
      installedVersion: identical(installedVersion, _sentinel)
          ? this.installedVersion
          : installedVersion as String?,
      progress: progress ?? this.progress,
      message: identical(message, _sentinel)
          ? this.message
          : message as String?,
      downloadedPath: identical(downloadedPath, _sentinel)
          ? this.downloadedPath
          : downloadedPath as String?,
      hasCheckedThisSession:
          hasCheckedThisSession ?? this.hasCheckedThisSession,
    );
  }
}

const Object _sentinel = Object();

class UpdateController extends Notifier<UpdateState> {
  CancelToken? _downloadCancelToken;

  @override
  UpdateState build() => const UpdateState();

  GithubReleaseApi get _api => ref.read(githubReleaseApiProvider);
  AppVersionInfoReader get _versionReader =>
      ref.read(appVersionInfoReaderProvider);
  UpdateInstaller get _installer => ref.read(updateInstallerProvider);
  Future<Directory> Function() get _tempDir =>
      ref.read(updateTempDirectoryProvider);

  /// Cek otomatis: sekali per cold start, diam untuk semua error/tidak ada update.
  /// Mengembalikan `true` hanya jika pemanggilan ini menemukan pembaruan.
  Future<bool> checkForUpdateIfNeeded() async {
    if (state.hasCheckedThisSession || state.isBusy) return false;
    state = state.copyWith(
      hasCheckedThisSession: true,
      status: UpdateStatus.checking,
    );
    try {
      final info = await _versionReader.read();
      final result = await _api.fetchLatestRelease(
        installedVersion: info.version,
      );
      if (!ref.mounted) return false;
      if (result.hasUpdate) {
        state = state.copyWith(
          status: UpdateStatus.available,
          release: result.release,
          installedVersion: info.version,
          progress: 0,
          message: null,
          downloadedPath: null,
        );
        return true;
      } else {
        state = state.copyWith(
          status: UpdateStatus.idle,
          installedVersion: info.version,
          message: null,
        );
        return false;
      }
    } catch (_) {
      if (!ref.mounted) return false;
      // Auto-check: semua error diam.
      state = state.copyWith(status: UpdateStatus.idle, message: null);
      return false;
    }
  }

  /// Cek manual dari Profil: kembalikan outcome untuk pesan UI.
  Future<ManualCheckOutcome> checkManual() async {
    if (state.isBusy) return ManualCheckOutcome.failed;
    state = state.copyWith(status: UpdateStatus.checking, message: null);
    try {
      final info = await _versionReader.read();
      final result = await _api.fetchLatestRelease(
        installedVersion: info.version,
      );
      if (!ref.mounted) return ManualCheckOutcome.failed;
      if (result.hasUpdate) {
        state = state.copyWith(
          status: UpdateStatus.available,
          release: result.release,
          installedVersion: info.version,
          progress: 0,
          message: null,
          downloadedPath: null,
        );
        return ManualCheckOutcome.updateAvailable;
      }
      state = state.copyWith(
        status: UpdateStatus.idle,
        installedVersion: info.version,
        message: null,
      );
      switch (result.errorType) {
        case ReleaseCheckError.notFound:
          return ManualCheckOutcome.notFound;
        case ReleaseCheckError.rateLimited:
          return ManualCheckOutcome.rateLimited;
        case ReleaseCheckError.other:
          return ManualCheckOutcome.failed;
        case null:
          return ManualCheckOutcome.upToDate;
      }
    } catch (_) {
      if (!ref.mounted) return ManualCheckOutcome.failed;
      state = state.copyWith(status: UpdateStatus.idle);
      return ManualCheckOutcome.failed;
    }
  }

  Future<void> downloadAndInstall() async {
    final release = state.release;
    if (release == null || state.status == UpdateStatus.downloading) return;

    final cancelToken = CancelToken();
    _downloadCancelToken = cancelToken;
    state = state.copyWith(
      status: UpdateStatus.downloading,
      progress: 0,
      message: null,
    );

    try {
      final tempDir = await _tempDir();
      final updatesDir = Directory(
        '${tempDir.path}${Platform.pathSeparator}updates',
      );
      if (await updatesDir.exists()) {
        // Hapus file lama di folder updates saja.
        await for (final entity in updatesDir.list()) {
          if (entity is File) {
            await entity.delete();
          }
        }
      } else {
        await updatesDir.create(recursive: true);
      }

      final safeTag = release.tagName.replaceAll(
        RegExp(r'[^a-zA-Z0-9._-]'),
        '_',
      );
      final apkPath =
          '${updatesDir.path}${Platform.pathSeparator}sukutumbuh-$safeTag.apk';
      final partPath = '$apkPath.part';
      final partFile = File(partPath);
      if (await partFile.exists()) {
        await partFile.delete();
      }

      if (cancelToken.isCancelled || !ref.mounted) return;

      await _api.downloadApk(
        url: release.apkUrl,
        savePath: partPath,
        cancelToken: cancelToken,
        onReceiveProgress: (received, total) {
          if (!ref.mounted || cancelToken.isCancelled) return;
          final denom = total > 0 ? total : release.apkSize;
          final progress = denom > 0 ? (received / denom).clamp(0.0, 1.0) : 0.0;
          state = state.copyWith(
            status: UpdateStatus.downloading,
            progress: progress,
          );
        },
      );

      if (cancelToken.isCancelled || !ref.mounted) return;

      final downloaded = File(partPath);
      final actualSize = await downloaded.length();
      if (actualSize != release.apkSize) {
        if (await downloaded.exists()) await downloaded.delete();
        if (!ref.mounted) return;
        state = state.copyWith(
          status: UpdateStatus.downloadFailed,
          progress: 0,
          message:
              'Ukuran file tidak sesuai (diharapkan ${release.apkSize} byte, diterima $actualSize byte).',
          downloadedPath: null,
        );
        return;
      }

      final apkFile = File(apkPath);
      if (await apkFile.exists()) {
        await apkFile.delete();
      }
      await downloaded.rename(apkPath);

      if (cancelToken.isCancelled || !ref.mounted) return;
      state = state.copyWith(
        status: UpdateStatus.readyToInstall,
        progress: 1,
        message: null,
        downloadedPath: apkPath,
      );

      await installDownloadedApk();
    } on DioException catch (e) {
      if (CancelToken.isCancel(e) || cancelToken.isCancelled) {
        _handleCancelled(cancelToken);
        return;
      }
      if (!ref.mounted) return;
      state = state.copyWith(
        status: UpdateStatus.downloadFailed,
        progress: 0,
        message: _downloadErrorMessage(e),
        downloadedPath: null,
      );
    } catch (_) {
      if (cancelToken.isCancelled) {
        _handleCancelled(cancelToken);
        return;
      }
      if (!ref.mounted) return;
      state = state.copyWith(
        status: UpdateStatus.downloadFailed,
        progress: 0,
        message: 'Gagal mengunduh pembaruan. Periksa internet.',
        downloadedPath: null,
      );
    } finally {
      if (identical(_downloadCancelToken, cancelToken)) {
        _downloadCancelToken = null;
      }
    }
  }

  String _downloadErrorMessage(DioException e) {
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.sendTimeout) {
      return 'Koneksi terlalu lambat. Coba lagi.';
    }
    return 'Gagal mengunduh pembaruan. Periksa internet.';
  }

  void cancelDownload() {
    final token = _downloadCancelToken;
    if (token == null || token.isCancelled) return;
    _downloadCancelToken = null;
    token.cancel('dibatalkan');
    // Jadwalkan microtask agar aman dipanggil dari dispose() widget (Riverpod
    // melarang mengubah state provider saat finalizeTree berlangsung).
    Future<void>.microtask(() => _handleCancelled(token));
  }

  void _handleCancelled(CancelToken token) {
    if (!ref.mounted) return;
    if (state.status != UpdateStatus.downloading) return;
    final active = _downloadCancelToken;
    if (active != null && !identical(active, token)) return;
    // Pembatalan bukan error: kembali ke status available (dialog tetap bisa pakai state release).
    final release = state.release;
    if (release != null) {
      state = state.copyWith(
        status: UpdateStatus.available,
        progress: 0,
        message: null,
        downloadedPath: null,
      );
    } else {
      state = state.copyWith(
        status: UpdateStatus.idle,
        progress: 0,
        message: null,
        downloadedPath: null,
      );
    }
  }

  Future<void> installDownloadedApk() async {
    final path = state.downloadedPath;
    final release = state.release;
    if (path == null || release == null) return;
    try {
      final canInstall = await _installer.canInstall();
      if (!canInstall) {
        state = state.copyWith(
          status: UpdateStatus.readyToInstall,
          message:
              'Izinkan pemasangan dari aplikasi ini, lalu kembali dan tekan Pasang.',
        );
        await _installer.openInstallSettings();
        return;
      }
      state = state.copyWith(
        status: UpdateStatus.readyToInstall,
        message: null,
      );
      await _installer.installApk(path);
    } on UpdateInstallException catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(
        status: UpdateStatus.installFailed,
        message: e.message,
        downloadedPath: path,
      );
    } catch (_) {
      if (!ref.mounted) return;
      state = state.copyWith(
        status: UpdateStatus.installFailed,
        message: 'Gagal membuka pemasang aplikasi.',
        downloadedPath: path,
      );
    }
  }

  Future<void> openDownloadInBrowser() async {
    final url = state.release?.apkUrl;
    if (url == null) return;
    try {
      await _installer.openDownloadInBrowser(url);
    } catch (_) {
      if (!ref.mounted) return;
      state = state.copyWith(
        status: state.downloadedPath != null
            ? UpdateStatus.installFailed
            : UpdateStatus.downloadFailed,
        message: 'Gagal membuka browser.',
      );
    }
  }

  /// Dipanggil saat dialog ditutup/dibuang agar unduhan tidak lanjut diam-diam.
  void handleDialogDismissed() {
    if (state.status == UpdateStatus.downloading) {
      cancelDownload();
    }
  }
}
