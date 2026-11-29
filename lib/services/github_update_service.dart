import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'dart:convert';
import 'dart:io';

class GithubReleaseInfo {
  final String version;
  final String tag;
  final String body;
  final String? apkUrl;
  final int apkSize;
  final String htmlUrl;
  final String publishedAt;

  const GithubReleaseInfo({
    required this.version,
    required this.tag,
    required this.body,
    this.apkUrl,
    this.apkSize = 0,
    required this.htmlUrl,
    required this.publishedAt,
  });

  factory GithubReleaseInfo.fromJson(Map<String, dynamic> json) {
    final assets = (json['assets'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .where((asset) =>
            (asset['name'] as String? ?? '').toLowerCase().endsWith('.apk'))
        .toList();

    // Pilih APK yang paling sesuai dengan perangkat Android.
    // Release LiveTix saat ini menyediakan armeabi-v7a dan x86_64.
    Map<String, dynamic>? selected;
    const preferred = ['arm64-v8a', 'armeabi-v7a', 'x86_64', 'x86'];
    for (final token in preferred) {
      for (final asset in assets) {
        final name = (asset['name'] as String? ?? '').toLowerCase();
        if (name.contains(token)) {
          selected = asset;
          break;
        }
      }
      if (selected != null) break;
    }
    selected ??= assets.isNotEmpty ? assets.first : null;

    final tag = (json['tag_name'] as String? ?? '').trim();
    final rawVersion = tag.isNotEmpty ? tag : (json['name'] as String? ?? '');

    return GithubReleaseInfo(
      version: rawVersion.replaceFirst(RegExp(r'^v', caseSensitive: false), ''),
      tag: tag,
      body: (json['body'] as String? ?? '').trim(),
      apkUrl: selected != null
          ? selected['browser_download_url'] as String?
          : null,
      apkSize: (selected?['size'] as num?)?.toInt() ?? 0,
      htmlUrl: (json['html_url'] as String? ?? ''),
      publishedAt: (json['published_at'] as String? ?? ''),
    );
  }

  List<String> get changeList {
    return body
        .split(RegExp(r'\r?\n'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .map((line) {
          final cleaned = line.replaceFirst(RegExp(r'^[-*•]\s*'), '').trim();
          return cleaned;
        })
        .where((line) => line.isNotEmpty)
        .toList();
  }
}

class GithubUpdateService {
  static final GithubUpdateService _instance = GithubUpdateService._internal();
  factory GithubUpdateService() => _instance;
  GithubUpdateService._internal();

  static const String owner = 'Yohnzz';
  static const String repo = 'LiveTix-FE';
  static const String _apiUrl =
      'https://api.github.com/repos/$owner/$repo/releases/latest';

  Future<GithubReleaseInfo?> checkLatestRelease() async {
    try {
      final response = await http.get(
        Uri.parse(_apiUrl),
        headers: {
          'Accept': 'application/vnd.github+json',
          'X-GitHub-Api-Version': '2022-11-28',
        },
      ).timeout(const Duration(seconds: 15));

      if (response.statusCode != 200) {
        debugPrint('GitHub release check failed: ${response.statusCode}');
        return null;
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) return null;
      if (decoded['draft'] == true || decoded['prerelease'] == true) {
        return null;
      }

      return GithubReleaseInfo.fromJson(decoded);
    } catch (e) {
      debugPrint('GitHub release check error: $e');
      return null;
    }
  }

  static int? _parseVersion(String raw) {
    final cleaned = raw.replaceFirst(RegExp(r'^v', caseSensitive: false), '');
    final match = RegExp(r'(\d+)(?:\.(\d+))?(?:\.(\d+))?').firstMatch(cleaned);
    if (match == null) return null;
    final major = int.tryParse(match.group(1)!) ?? 0;
    final minor = int.tryParse(match.group(2) ?? '0') ?? 0;
    final patch = int.tryParse(match.group(3) ?? '0') ?? 0;
    return (major * 1000000) + (minor * 1000) + patch;
  }

  static bool isNewer(String latest, String current) {
    final a = _parseVersion(latest);
    final b = _parseVersion(current);
    if (a == null || b == null) return false;
    return a > b;
  }

  Future<String> downloadApk(
    GithubReleaseInfo release, {
    void Function(int received, int total)? onProgress,
  }) async {
    if (release.apkUrl == null) {
      throw StateError('Release tidak menyertakan file APK.');
    }

    final response = await http.get(Uri.parse(release.apkUrl!)).timeout(
          const Duration(minutes: 10),
        );
    if (response.statusCode != 200) {
      throw StateError('Gagal mengunduh APK (${response.statusCode}).');
    }

    final dirs = await getExternalCacheDirectories();
    final targetDir = (dirs != null && dirs.isNotEmpty)
        ? dirs.first
        : await getTemporaryDirectory();
    final updateDir = Directory('${targetDir.path}/livetix_updates');
    if (!await updateDir.exists()) {
      await updateDir.create(recursive: true);
    }

    final fileName = 'livetix-${release.version}.apk';
    final file = File('${updateDir.path}/$fileName');
    await file.writeAsBytes(response.bodyBytes);
    onProgress?.call(response.bodyBytes.length, response.bodyBytes.length);
    return file.path;
  }
}
