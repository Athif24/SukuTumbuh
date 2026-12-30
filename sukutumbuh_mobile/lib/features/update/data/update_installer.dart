import 'dart:io';

import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

abstract class UpdateInstaller {
  Future<bool> canInstall();
  Future<void> openInstallSettings();
  Future<void> installApk(String path);
  Future<void> openDownloadInBrowser(String url);
}

class MethodChannelUpdateInstaller implements UpdateInstaller {
  MethodChannelUpdateInstaller({
    MethodChannel? channel,
    Future<bool> Function(Uri url, LaunchMode mode)? launchUrlFn,
  }) : _channel = channel ?? const MethodChannel('sukutumbuh/update_installer'),
       _launchUrlFn =
           launchUrlFn ??
           ((Uri url, LaunchMode mode) => launchUrl(url, mode: mode));

  final MethodChannel _channel;
  final Future<bool> Function(Uri url, LaunchMode mode) _launchUrlFn;

  @override
  Future<bool> canInstall() async {
    if (!Platform.isAndroid) return true;
    final result = await _channel.invokeMethod<bool>('canInstall');
    return result ?? false;
  }

  @override
  Future<void> openInstallSettings() async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod<void>('openInstallSettings');
  }

  @override
  Future<void> installApk(String path) async {
    if (!Platform.isAndroid) {
      throw const UpdateInstallException(
        'Pemasangan otomatis hanya tersedia di Android.',
      );
    }
    try {
      await _channel.invokeMethod<void>('installApk', {'path': path});
    } on PlatformException catch (e) {
      final detail = (e.message == null || e.message!.trim().isEmpty)
          ? 'Gagal membuka pemasang aplikasi.'
          : e.message!.trim();
      throw UpdateInstallException(detail);
    }
  }

  @override
  Future<void> openDownloadInBrowser(String url) async {
    final uri = Uri.parse(url);
    final ok = await _launchUrlFn(uri, LaunchMode.externalApplication);
    if (!ok) {
      throw const UpdateInstallException('Gagal membuka browser.');
    }
  }
}

class UpdateInstallException implements Exception {
  const UpdateInstallException(this.message);
  final String message;

  @override
  String toString() => message;
}
