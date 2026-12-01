import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'github_update_service.dart';

enum AppUpdateStatus { idle, checking, available, downloading, installing, upToDate, failed }

class AppUpdateState {
  final AppUpdateStatus status;
  final GithubReleaseInfo? release;
  final String currentVersion;
  final String? message;
  final int received;
  final int total;

  const AppUpdateState({
    this.status = AppUpdateStatus.idle,
    this.release,
    this.currentVersion = '',
    this.message,
    this.received = 0,
    this.total = 0,
  });

  AppUpdateState copyWith({
    AppUpdateStatus? status,
    GithubReleaseInfo? release,
    String? currentVersion,
    String? message,
    int? received,
    int? total,
  }) {
    return AppUpdateState(
      status: status ?? this.status,
      release: release ?? this.release,
      currentVersion: currentVersion ?? this.currentVersion,
      message: message ?? this.message,
      received: received ?? this.received,
      total: total ?? this.total,
    );
  }
}

class AppUpdateService {
  static final AppUpdateService _instance = AppUpdateService._internal();
  factory AppUpdateService() => _instance;
  AppUpdateService._internal();

  final ValueNotifier<AppUpdateState> state = ValueNotifier<AppUpdateState>(
    const AppUpdateState(),
  );

  bool _checkedOnStart = false;
  String? _downloadedPath;
  String? _cachedVersion;

  bool get isAndroid => !kIsWeb && Platform.isAndroid;

  Future<String> currentVersion() async {
    if (_cachedVersion != null && _cachedVersion!.isNotEmpty) {
      return _cachedVersion!;
    }
    try {
      final info = await PackageInfo.fromPlatform();
      _cachedVersion = info.version;
      if (state.value.currentVersion.isEmpty) {
        state.value = state.value.copyWith(currentVersion: info.version);
      }
      return info.version;
    } catch (_) {
      return '1.0.0';
    }
  }

  Future<GithubReleaseInfo?> check({bool silent = false}) async {
    if (!isAndroid) return null;
    if (!silent) {
      state.value = state.value.copyWith(
        status: AppUpdateStatus.checking,
        message: null,
      );
    }

    final release = await GithubUpdateService().checkLatestRelease();
    final version = await currentVersion();

    if (release == null) {
      if (!silent) {
        state.value = state.value.copyWith(
          status: AppUpdateStatus.failed,
          currentVersion: version,
          message: 'Tidak dapat menghubungi server update. Periksa koneksi internet.',
        );
      }
      return null;
    }

    final newer = GithubUpdateService.isNewer(release.version, version);
    state.value = state.value.copyWith(
      status: newer ? AppUpdateStatus.available : AppUpdateStatus.upToDate,
      release: release,
      currentVersion: version,
      message: newer ? null : 'Aplikasi sudah menggunakan versi terbaru.',
    );
    return newer ? release : null;
  }

  Future<void> checkOnStart() async {
    if (_checkedOnStart || !isAndroid) return;
    _checkedOnStart = true;
    await check(silent: true);
  }

  Future<bool> downloadAndInstall(GithubReleaseInfo release) async {
    if (!isAndroid) return false;
    if (release.apkUrl == null) {
      state.value = state.value.copyWith(
        status: AppUpdateStatus.failed,
        message: 'Release GitHub tidak menyertakan file APK.',
      );
      return false;
    }

    state.value = state.value.copyWith(
      status: AppUpdateStatus.downloading,
      received: 0,
      total: release.apkSize,
      message: null,
    );

    try {
      _downloadedPath = await GithubUpdateService().downloadApk(
        release,
        onProgress: (received, total) {
          state.value = state.value.copyWith(
            received: received,
            total: total,
          );
        },
      );

      state.value = state.value.copyWith(status: AppUpdateStatus.installing);
      final installed = await _requestInstall(_downloadedPath!);
      if (!installed) {
        state.value = state.value.copyWith(
          status: AppUpdateStatus.failed,
          message: 'Pemasangan tidak dapat dimulai. Coba lagi dari menu Pengaturan.',
        );
      }
      return installed;
    } catch (e) {
      state.value = state.value.copyWith(
        status: AppUpdateStatus.failed,
        message: 'Gagal mengunduh pembaruan: $e',
      );
      return false;
    }
  }

  Future<bool> _requestInstall(String path) async {
    final file = File(path);
    if (!await file.exists()) return false;
    final uri = Uri.parse(
      'content://com.example.livetix.fileprovider/update_apk/${file.uri.pathSegments.last}',
    );
    return openInstallUri(uri);
  }
}

// Diimplementasikan di file terpisah untuk memisahkan kanal native.
Future<bool> Function(Uri uri) openInstallUri = (uri) async {
  if (kIsWeb) return false;
  if (Platform.isAndroid) {
    return _openInstallUriAndroid(uri);
  }
  return false;
};

Future<bool> _openInstallUriAndroid(Uri uri) async {
  throw UnimplementedError(
      'Gunakan implementasi Android dari app_update_service_android.dart',
  );
}
