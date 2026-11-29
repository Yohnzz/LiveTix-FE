import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'app_update_service.dart';

void configureAppUpdateAndroidInstaller() {
  openInstallUri = _openInstallUriAndroid;
}

Future<bool> _openInstallUriAndroid(Uri uri) async {
  if (!Platform.isAndroid) return false;
  try {
    const channel = MethodChannel('com.livetix.app/updater');
    final result = await channel.invokeMethod<bool>('installApk', {'uri': uri.toString()});
    return result ?? false;
  } on PlatformException catch (e) {
    debugPrint('Gagal membuka installer APK: ${e.message}');
    return false;
  }
}
