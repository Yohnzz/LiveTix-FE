import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/app_notification_model.dart';
import 'supabase_service.dart';

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
  } on FirebaseException catch (error) {
    debugPrint('FCM background init gagal: $error');
  }
}

enum NotificationLoadState { idle, loading, ready, error }

/// Kategori suara notifikasi custom LiveTix sesuai permintaan:
/// 1. failed: Pengajuan konser ditolak, Pembayaran gagal, Akses gate dicabut, dan semua yang gagal (gagal2.mp3)
/// 2. success: Pembayaran berhasil, notifikasi berhasil (pembayaranberhasil.mp3)
/// 3. pending: Pembayaran pending/tertunda, Approval konser produser/crewgate by admin (gagal.mp3)
/// 4. reminder: Pengingat tiket hangus (pengingat_konser.mp3)
/// 5. newConcert: Ada konser baru yang tertambah di aplikasi (livetix.ogg / livetix.mp3)
/// 6. general: Notifikasi umum / default
enum LiveTixSoundCategory {
  failed,
  success,
  pending,
  reminder,
  newConcert,
  general,
}

class NotificationService {
  NotificationService._();

  static final NotificationService _instance = NotificationService._();
  factory NotificationService() => _instance;

  static const String channelIdDefault = 'livetix_notifications';
  static const String channelNameDefault = 'Notifikasi LiveTix (Umum)';

  static const String channelIdFailed = 'livetix_channel_failed';
  static const String channelNameFailed = 'Notifikasi LiveTix (Gagal / Ditolak)';

  static const String channelIdSuccess = 'livetix_channel_success';
  static const String channelNameSuccess = 'Notifikasi LiveTix (Berhasil)';

  static const String channelIdPending = 'livetix_channel_pending';
  static const String channelNamePending = 'Notifikasi LiveTix (Menunggu & Approval)';

  static const String channelIdReminder = 'livetix_channel_reminder';
  static const String channelNameReminder = 'Notifikasi LiveTix (Pengingat Tiket)';

  static const String channelIdNewConcert = 'livetix_channel_new_concert';
  static const String channelNameNewConcert = 'Notifikasi LiveTix (Konser Baru)';

  // Simpan riwayat notifikasi lokal yang baru ditampilkan untuk mencegah duplikasi suara
  final Map<String, DateTime> _recentlyShownNotifications = {};

  final ValueNotifier<List<AppNotificationModel>> notificationsNotifier =
      ValueNotifier<List<AppNotificationModel>>(const []);
  final ValueNotifier<NotificationLoadState> loadState =
      ValueNotifier<NotificationLoadState>(NotificationLoadState.idle);
  final ValueNotifier<String?> loadError = ValueNotifier<String?>(null);

  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();
  StreamSubscription<AuthState>? _authSubscription;
  StreamSubscription<String>? _tokenSubscription;
  StreamSubscription<RemoteMessage>? _foregroundSubscription;
  StreamSubscription<RemoteMessage>? _openedSubscription;
  RealtimeChannel? _realtimeChannel;
  String? _registeredUserId;
  String? _registeredToken;
  bool _initialized = false;
  bool _firebaseReady = false;

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;

    if (SupabaseService.isInitialized) {
      _authSubscription =
          SupabaseService.client.auth.onAuthStateChange.listen((state) {
        unawaited(_onAuthChanged(state.session?.user.id));
      });
      await _onAuthChanged(SupabaseService.client.auth.currentUser?.id);
    }

    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      debugPrint('FCM dinonaktifkan: platform ini belum dikonfigurasi.');
      return;
    }

    try {
      await Firebase.initializeApp();
      _firebaseReady = true;
      FirebaseMessaging.onBackgroundMessage(
        firebaseMessagingBackgroundHandler,
      );
      await _initializeLocalNotifications();
      await FirebaseMessaging.instance
          .setForegroundNotificationPresentationOptions(
        alert: false,
        badge: false,
        sound: false,
      );
      _foregroundSubscription =
          FirebaseMessaging.onMessage.listen(_showForegroundNotification);
      _openedSubscription =
          FirebaseMessaging.onMessageOpenedApp.listen((_) => load());
      final userId = _registeredUserId;
      if (userId != null) await _registerCurrentDevice(userId);
    } on FirebaseException catch (error) {
      debugPrint(
        'FCM belum siap. Tambahkan konfigurasi Firebase platform: $error',
      );
    } catch (error) {
      debugPrint('NotificationService.initialize gagal: $error');
    }
  }

  Future<void> _initializeLocalNotifications() async {
    const initializationSettings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      iOS: DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      ),
    );
    await _localNotifications.initialize(initializationSettings);

    final channels = [
      const AndroidNotificationChannel(
        channelIdDefault,
        channelNameDefault,
        description: 'Pemberitahuan transaksi dan aktivitas LiveTix.',
        importance: Importance.high,
      ),
      const AndroidNotificationChannel(
        channelIdFailed,
        channelNameFailed,
        description:
            'Notifikasi pengajuan ditolak, pembayaran gagal, atau akses gate dicabut.',
        importance: Importance.high,
        sound: RawResourceAndroidNotificationSound('gagal2'),
      ),
      const AndroidNotificationChannel(
        channelIdSuccess,
        channelNameSuccess,
        description: 'Notifikasi pembayaran berhasil dan transaksi sukses.',
        importance: Importance.high,
        sound: RawResourceAndroidNotificationSound('pembayaranberhasil'),
      ),
      const AndroidNotificationChannel(
        channelIdPending,
        channelNamePending,
        description:
            'Notifikasi pembayaran pending dan approval konser/crew gate.',
        importance: Importance.high,
        sound: RawResourceAndroidNotificationSound('gagal'),
      ),
      const AndroidNotificationChannel(
        channelIdReminder,
        channelNameReminder,
        description: 'Notifikasi pengingat tiket hangus dan konser.',
        importance: Importance.high,
        sound: RawResourceAndroidNotificationSound('pengingat_konser'),
      ),
      const AndroidNotificationChannel(
        channelIdNewConcert,
        channelNameNewConcert,
        description: 'Notifikasi konser baru yang ditambahkan di LiveTix.',
        importance: Importance.high,
        sound: RawResourceAndroidNotificationSound('livetix'),
      ),
    ];

    final androidPlugin = _localNotifications
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
    if (androidPlugin != null) {
      for (final ch in channels) {
        await androidPlugin.createNotificationChannel(ch);
      }
    }
  }

  Future<void> _onAuthChanged(String? userId) async {
    if (userId == _registeredUserId) {
      if (userId != null) await load();
      return;
    }

    await _removeRealtimeChannel();
    await _removeRegisteredToken();
    _registeredUserId = userId;
    notificationsNotifier.value = const [];

    if (userId == null) {
      loadState.value = NotificationLoadState.ready;
      return;
    }

    await load();
    if (_firebaseReady) await _registerCurrentDevice(userId);
    _startRealtimeSubscription(userId);
  }

  Future<void> _registerCurrentDevice(String userId) async {
    try {
      final messaging = FirebaseMessaging.instance;
      final permission = await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      if (permission.authorizationStatus != AuthorizationStatus.authorized &&
          permission.authorizationStatus != AuthorizationStatus.provisional) {
        debugPrint('Izin notifikasi FCM tidak diberikan oleh pengguna.');
        return;
      }

      if (defaultTargetPlatform == TargetPlatform.android) {
        await _localNotifications
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>()
            ?.requestNotificationsPermission();
      }

      try {
        _tokenSubscription ??= messaging.onRegistered.listen((token) {
          final currentUserId = _registeredUserId;
          if (currentUserId != null) {
            unawaited(_saveToken(currentUserId, token));
          }
        });
        await messaging.register();
      } catch (registerError) {
        debugPrint('[FCM] register() memerlukan full rebuild APK atau fallback getToken: $registerError');
        // Fallback untuk perangkat atau SDK yang memakai token FCM tradisional
        try {
          // ignore: deprecated_member_use
          final fallbackToken = await messaging.getToken();
          if (fallbackToken != null && fallbackToken.isNotEmpty) {
            unawaited(_saveToken(userId, fallbackToken));
          }
          // ignore: deprecated_member_use
          _tokenSubscription ??= messaging.onTokenRefresh.listen((token) {
            final currentUserId = _registeredUserId;
            if (currentUserId != null) {
              unawaited(_saveToken(currentUserId, token));
            }
          });
        } catch (tokenError) {
          debugPrint('[FCM] Fallback getToken gagal: $tokenError');
        }
      }
    } catch (error) {
      debugPrint('Gagal meminta izin atau mengambil token FCM: $error');
    }
  }

  Future<void> dispose() async {
    await _authSubscription?.cancel();
    await _tokenSubscription?.cancel();
    await _foregroundSubscription?.cancel();
    await _openedSubscription?.cancel();
    await _removeRealtimeChannel();
    _initialized = false;
  }

  Future<void> _saveToken(String userId, String token) async {
    if (!SupabaseService.isInitialized) return;
    try {
      await SupabaseService.client.from('user_fcm_tokens').upsert(
        {
          'user_id': userId,
          'fcm_token': token,
          'platform':
              defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android',
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        onConflict: 'fcm_token',
      );
      _registeredToken = token;
      debugPrint('====================================================');
      debugPrint('[FCM] FCM Token perangkat Anda berhasil didapatkan:');
      debugPrint(token);
      debugPrint('====================================================');
    } catch (error) {
      debugPrint('Gagal menyimpan token FCM ke Supabase: $error');
    }
  }

  Future<void> _removeRegisteredToken() async {
    final userId = _registeredUserId;
    final token = _registeredToken;
    if (userId == null || token == null || !SupabaseService.isInitialized) {
      return;
    }
    try {
      await SupabaseService.client
          .from('user_fcm_tokens')
          .delete()
          .eq('user_id', userId)
          .eq('fcm_token', token);
    } catch (error) {
      debugPrint('Gagal melepas token FCM saat logout: $error');
    } finally {
      _registeredToken = null;
    }
  }

  Future<void> unregisterCurrentDevice() async {
    await _removeRegisteredToken();
    await _removeRealtimeChannel();
    if (_firebaseReady) {
      try {
        await FirebaseMessaging.instance.unregister();
      } catch (error) {
        try {
          // ignore: deprecated_member_use
          await FirebaseMessaging.instance.deleteToken();
        } catch (_) {}
      }
    }
    _registeredUserId = null;
    notificationsNotifier.value = const [];
    loadState.value = NotificationLoadState.ready;
  }

  Future<void> load() async {
    if (!SupabaseService.isInitialized) {
      notificationsNotifier.value = const [];
      loadState.value = NotificationLoadState.ready;
      return;
    }

    final userId = SupabaseService.client.auth.currentUser?.id;
    if (userId == null) {
      notificationsNotifier.value = const [];
      loadState.value = NotificationLoadState.ready;
      return;
    }

    loadState.value = NotificationLoadState.loading;
    loadError.value = null;
    try {
      final rows = await SupabaseService.client
          .from('notifications')
          .select()
          .eq('user_id', userId)
          .order('created_at', ascending: false)
          .limit(100);
      if (SupabaseService.client.auth.currentUser?.id != userId) return;
      notificationsNotifier.value = rows
          .whereType<Map<String, dynamic>>()
          .where((row) {
            final dedupe = (row['dedupe_key'] ?? '').toString();
            final title = (row['title'] ?? '').toString().toLowerCase();
            final isProducerSaleNotif = dedupe.contains(':paid:producer') ||
                title.contains('tiket konser terjual');
            return !isProducerSaleNotif;
          })
          .map(AppNotificationModel.fromJson)
          .toList(growable: false);
      loadState.value = NotificationLoadState.ready;
    } catch (error) {
      loadError.value = error.toString();
      loadState.value = NotificationLoadState.error;
      debugPrint('Gagal memuat notifikasi Supabase: $error');
    }
  }

  Future<void> markAsRead(String id) async {
    final index =
        notificationsNotifier.value.indexWhere((item) => item.id == id);
    if (index < 0 || !notificationsNotifier.value[index].isUnread) return;

    final previous = notificationsNotifier.value;
    final updated = List<AppNotificationModel>.from(previous);
    updated[index] = updated[index].copyWith(isRead: true);
    notificationsNotifier.value = updated;

    if (!SupabaseService.isInitialized) return;
    try {
      await SupabaseService.client
          .from('notifications')
          .update({'is_read': true})
          .eq('id', id)
          .eq('user_id', SupabaseService.client.auth.currentUser?.id ?? '');
    } catch (error) {
      notificationsNotifier.value = previous;
      debugPrint('Gagal memperbarui status notifikasi: $error');
      rethrow;
    }
  }

  void _startRealtimeSubscription(String userId) {
    if (!SupabaseService.isInitialized) return;
    _realtimeChannel = SupabaseService.client
        .channel('notifications:$userId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'notifications',
          callback: (payload) {
            unawaited(load());
            if (payload.eventType == PostgresChangeEvent.insert) {
              final record = payload.newRecord;
              _showLocalNotificationFromRecord(record);
            }
          },
        )
        .subscribe();
  }

  void _showLocalNotificationFromRecord(Map<String, dynamic> record) {
    final title = (record['title'] ?? '').toString();
    final body = (record['body'] ?? '').toString();
    final categoryStr = (record['category'] ?? '').toString();
    final dedupeKey = (record['dedupe_key'] ?? record['id'] ?? '').toString();
    if (title.isEmpty && body.isEmpty) return;

    // Abaikan duplikasi notifikasi penjualan tiket produser jika tidak relevan untuk user popup
    if (dedupeKey.contains(':paid:producer') ||
        title.toLowerCase().contains('tiket konser terjual')) {
      return;
    }

    final cat = resolveSoundCategory(
      title: title,
      body: body,
      categoryStr: categoryStr,
      dedupeKey: dedupeKey,
    );

    unawaited(showLocalNotification(
      title: title,
      body: body,
      category: cat,
      dedupeKey: dedupeKey,
      data: record['data'] is Map
          ? Map<String, dynamic>.from(record['data'] as Map)
          : null,
    ));
  }

  Future<void> _removeRealtimeChannel() async {
    final channel = _realtimeChannel;
    if (channel == null || !SupabaseService.isInitialized) return;
    _realtimeChannel = null;
    await SupabaseService.client.removeChannel(channel);
  }

  Future<void> _showForegroundNotification(RemoteMessage message) async {
    final title =
        message.notification?.title ?? message.data['title']?.toString();
    final body = message.notification?.body ?? message.data['body']?.toString();
    if (title == null || body == null || title.isEmpty || body.isEmpty) return;

    final categoryStr =
        (message.data['category'] ?? message.data['type'])?.toString();
    final dedupeKey =
        message.data['dedupe_key']?.toString() ?? message.messageId;

    await showLocalNotification(
      title: title,
      body: body,
      category: resolveSoundCategory(
        title: title,
        body: body,
        categoryStr: categoryStr,
        dedupeKey: dedupeKey,
      ),
      dedupeKey: dedupeKey,
      data: message.data,
    );
  }

  /// Menganalisis judul, pesan, dan kategori untuk menentukan kanal dan suara custom
  static LiveTixSoundCategory resolveSoundCategory({
    String? title,
    String? body,
    String? categoryStr,
    String? dedupeKey,
  }) {
    final t = (title ?? '').toLowerCase();
    final b = (body ?? '').toLowerCase();
    final c = (categoryStr ?? '').toUpperCase();
    final d = (dedupeKey ?? '').toLowerCase();

    // 5. Konser baru yang tertambah di aplikasi -> livetix (livetix.ogg / livetix.mp3)
    if (c == 'NEW_CONCERT' ||
        c == 'CONCERT_CREATED' ||
        d.contains('new_concert') ||
        t.contains('konser baru') ||
        b.contains('konser baru') ||
        b.contains('tersedia konser baru')) {
      return LiveTixSoundCategory.newConcert;
    }

    // 4. Pengingat tiket hangus -> pengingat konser (pengingat_konser.mp3)
    if (c == 'TICKET_EXPIRED' ||
        c == 'REMINDER' ||
        c == 'EXPIRED' ||
        d.contains(':expired') ||
        t.contains('hangus') ||
        t.contains('pengingat') ||
        b.contains('hangus') ||
        b.contains('segera dimulai')) {
      return LiveTixSoundCategory.reminder;
    }

    // 1. Pengajuan konser produser ditolak, Pembayaran gagal, Akses gate dicabut, dan semua yang gagal -> gagal2.mp3
    if (c == 'FAILED' ||
        c == 'PAYMENT_FAILED' ||
        c == 'REJECTED' ||
        c == 'GATE_REVOKED' ||
        d.contains('gate-assignment-revoked') ||
        d.contains(':rejected') ||
        d.contains(':failed') ||
        t.contains('ditolak') ||
        t.contains('gagal') ||
        t.contains('belum berhasil') ||
        t.contains('tidak berhasil') ||
        t.contains('dicabut') ||
        t.contains('dibatalkan') ||
        b.contains('ditolak') ||
        b.contains('tidak berhasil') ||
        b.contains('gagal') ||
        b.contains('telah dicabut') ||
        b.contains('dibatalkan')) {
      return LiveTixSoundCategory.failed;
    }

    // 2. Pembayaran berhasil, notifikasi berhasil -> pembayaranberhasil.mp3
    if (c == 'PAYMENT_SUCCESS' ||
        c == 'PAID' ||
        c == 'SUCCESS' ||
        d.contains(':paid:user') ||
        t.contains('pembayaran berhasil') ||
        t.contains('transaksi berhasil') ||
        t.contains('berhasil dibayar') ||
        (b.contains('pembayaran tiket') && b.contains('berhasil'))) {
      return LiveTixSoundCategory.success;
    }

    // 3. Pembayaran pending / tertunda, Approval konser produser crewgate by admin -> gagal.mp3
    if (c == 'PAYMENT_PENDING' ||
        c == 'PENDING' ||
        c == 'APPROVAL' ||
        c == 'APPROVED' ||
        d.contains(':pending') ||
        d.contains('gate-assignment:') ||
        d.contains('producer-status:') ||
        t.contains('menunggu') ||
        t.contains('pending') ||
        t.contains('tertunda') ||
        t.contains('selesaikan pembayaran') ||
        t.contains('disetujui') ||
        t.contains('penugasan gate') ||
        b.contains('menunggu pembayaran') ||
        b.contains('disetujui')) {
      return LiveTixSoundCategory.pending;
    }

    return LiveTixSoundCategory.general;
  }

  NotificationDetails _buildNotificationDetails(LiveTixSoundCategory category) {
    switch (category) {
      case LiveTixSoundCategory.failed:
        return const NotificationDetails(
          android: AndroidNotificationDetails(
            channelIdFailed,
            channelNameFailed,
            channelDescription:
                'Notifikasi pengajuan ditolak, pembayaran gagal, atau akses gate dicabut.',
            importance: Importance.high,
            priority: Priority.high,
            sound: RawResourceAndroidNotificationSound('gagal2'),
          ),
          iOS: DarwinNotificationDetails(sound: 'gagal2.mp3'),
        );
      case LiveTixSoundCategory.success:
        return const NotificationDetails(
          android: AndroidNotificationDetails(
            channelIdSuccess,
            channelNameSuccess,
            channelDescription:
                'Notifikasi pembayaran berhasil dan transaksi sukses.',
            importance: Importance.high,
            priority: Priority.high,
            sound: RawResourceAndroidNotificationSound('pembayaranberhasil'),
          ),
          iOS: DarwinNotificationDetails(sound: 'pembayaranberhasil.mp3'),
        );
      case LiveTixSoundCategory.pending:
        return const NotificationDetails(
          android: AndroidNotificationDetails(
            channelIdPending,
            channelNamePending,
            channelDescription:
                'Notifikasi pembayaran pending dan approval konser/crew gate.',
            importance: Importance.high,
            priority: Priority.high,
            sound: RawResourceAndroidNotificationSound('gagal'),
          ),
          iOS: DarwinNotificationDetails(sound: 'gagal.mp3'),
        );
      case LiveTixSoundCategory.reminder:
        return const NotificationDetails(
          android: AndroidNotificationDetails(
            channelIdReminder,
            channelNameReminder,
            channelDescription: 'Notifikasi pengingat tiket hangus dan konser.',
            importance: Importance.high,
            priority: Priority.high,
            sound: RawResourceAndroidNotificationSound('pengingat_konser'),
          ),
          iOS: DarwinNotificationDetails(sound: 'pengingat_konser.mp3'),
        );
      case LiveTixSoundCategory.newConcert:
        return const NotificationDetails(
          android: AndroidNotificationDetails(
            channelIdNewConcert,
            channelNameNewConcert,
            channelDescription:
                'Notifikasi konser baru yang ditambahkan di LiveTix.',
            importance: Importance.high,
            priority: Priority.high,
            sound: RawResourceAndroidNotificationSound('livetix'),
          ),
          iOS: DarwinNotificationDetails(sound: 'livetix.mp3'),
        );
      case LiveTixSoundCategory.general:
        return const NotificationDetails(
          android: AndroidNotificationDetails(
            channelIdDefault,
            channelNameDefault,
            channelDescription: 'Pemberitahuan transaksi dan aktivitas LiveTix.',
            importance: Importance.high,
            priority: Priority.high,
          ),
          iOS: DarwinNotificationDetails(),
        );
    }
  }

  /// Menampilkan notifikasi lokal dengan suara sesuai kategorinya dan mencegah pemutaran ganda
  Future<void> showLocalNotification({
    required String title,
    required String body,
    LiveTixSoundCategory? category,
    String? dedupeKey,
    Map<String, dynamic>? data,
  }) async {
    final cat = category ??
        resolveSoundCategory(
          title: title,
          body: body,
          categoryStr:
              data?['category']?.toString() ?? data?['type']?.toString(),
          dedupeKey: dedupeKey,
        );

    final now = DateTime.now();
    final key = dedupeKey ?? '$title:$body';
    if (_recentlyShownNotifications[key] != null &&
        now.difference(_recentlyShownNotifications[key]!).inSeconds < 4) {
      return;
    }
    _recentlyShownNotifications[key] = now;
    if (_recentlyShownNotifications.length > 50) {
      _recentlyShownNotifications.removeWhere(
        (_, time) => now.difference(time).inSeconds > 10,
      );
    }

    try {
      final notifId = now.millisecondsSinceEpoch.remainder(2147483647);
      await _localNotifications.show(
        notifId,
        title,
        body,
        _buildNotificationDetails(cat),
      );
    } catch (e) {
      debugPrint('[NotificationService] Gagal menampilkan notifikasi: $e');
    }
  }

  /// 1. Notifikasi Gagal: Pembayaran Gagal (Suara: gagal2.mp3)
  Future<void> sendPaymentFailedNotification({
    required String orderId,
    required String reason,
    String? concertTitle,
    String? targetUserId,
  }) async {
    const title = 'Pembayaran Tidak Berhasil';
    final concert = concertTitle != null ? 'tiket $concertTitle' : 'tiket Anda';
    final body = 'Pembayaran $concert gagal diproses: $reason';

    await showLocalNotification(
      title: title,
      body: body,
      category: LiveTixSoundCategory.failed,
      dedupeKey: 'order:$orderId:failed:user',
      data: {
        'order_id': orderId,
        'reason': reason,
        'concert_title': concertTitle,
      },
    );

    final userId = targetUserId ?? SupabaseService.client.auth.currentUser?.id;
    if (userId != null && SupabaseService.isInitialized) {
      try {
        await SupabaseService.client.from('notifications').insert({
          'user_id': userId,
          'title': title,
          'body': body,
          'category': 'payment',
          'target_kind': 'order',
          'target_id': orderId,
          'dedupe_key': 'order:$orderId:failed:user',
          'data': {
            'order_id': orderId,
            'reason': reason,
            'concert_title': concertTitle,
          },
          'is_read': false,
        });
        unawaited(load());
      } catch (e) {
        debugPrint('[NotificationService] Gagal mencatat notifikasi gagal: $e');
      }
    }
  }

  /// 1. Notifikasi Gagal: Pengajuan Konser Ditolak (Suara: gagal2.mp3)
  Future<void> sendConcertRejectedNotification({
    required String concertTitle,
    required String reason,
    String? concertId,
    String? targetUserId,
  }) async {
    const title = 'Pengajuan Konser Ditolak';
    final body =
        'Pengajuan konser $concertTitle tidak disetujui. Alasan: $reason';

    await showLocalNotification(
      title: title,
      body: body,
      category: LiveTixSoundCategory.failed,
      dedupeKey: 'concert:${concertId ?? concertTitle}:rejected',
      data: {
        'concert_id': concertId,
        'concert_title': concertTitle,
        'reason': reason,
      },
    );

    final userId = targetUserId ?? SupabaseService.client.auth.currentUser?.id;
    if (userId != null && SupabaseService.isInitialized) {
      try {
        await SupabaseService.client.from('notifications').insert({
          'user_id': userId,
          'title': title,
          'body': body,
          'category': 'concert',
          'target_kind': 'concert',
          'target_id': concertId,
          'dedupe_key': 'concert:${concertId ?? concertTitle}:rejected',
          'data': {
            'concert_id': concertId,
            'concert_title': concertTitle,
            'reason': reason,
          },
          'is_read': false,
        });
        unawaited(load());
      } catch (e) {
        debugPrint(
            '[NotificationService] Gagal mencatat notifikasi penolakan: $e');
      }
    }
  }

  /// 1. Notifikasi Gagal: Akses Gate Dicabut (Suara: gagal2.mp3)
  Future<void> sendGateRevokedNotification({
    required String concertTitle,
    String? gateName,
    String? targetUserId,
  }) async {
    const title = 'Akses Gate Crew Dicabut';
    final gateText = gateName != null ? 'gate $gateName untuk ' : '';
    final body = 'Penugasan Anda pada $gateText$concertTitle telah dicabut.';

    await showLocalNotification(
      title: title,
      body: body,
      category: LiveTixSoundCategory.failed,
      dedupeKey:
          'gate-assignment-revoked:$concertTitle:${DateTime.now().minute}',
      data: {
        'concert_title': concertTitle,
        'gate_name': gateName,
      },
    );

    final userId = targetUserId ?? SupabaseService.client.auth.currentUser?.id;
    if (userId != null && SupabaseService.isInitialized) {
      try {
        await SupabaseService.client.from('notifications').insert({
          'user_id': userId,
          'title': title,
          'body': body,
          'category': 'gate_crew',
          'dedupe_key':
              'gate-assignment-revoked:$concertTitle:${DateTime.now().minute}',
          'data': {
            'concert_title': concertTitle,
            'gate_name': gateName,
          },
          'is_read': false,
        });
        unawaited(load());
      } catch (e) {
        debugPrint(
            '[NotificationService] Gagal mencatat notifikasi akses dicabut: $e');
      }
    }
  }

  /// 2. Notifikasi Berhasil: Pembayaran Berhasil / Tiket Terbit (Suara: pembayaranberhasil.mp3)
  Future<void> sendPaymentSuccessNotification({
    required String orderId,
    required String concertTitle,
    required int amount,
    String? targetUserId,
  }) async {
    const title = 'Pembayaran Berhasil';
    final body =
        'Pembayaran tiket $concertTitle berhasil diproses. E-tiket Anda telah terbit!';

    await showLocalNotification(
      title: title,
      body: body,
      category: LiveTixSoundCategory.success,
      dedupeKey: 'order:$orderId:paid:user',
      data: {
        'order_id': orderId,
        'concert_title': concertTitle,
        'amount': amount,
      },
    );

    final userId = targetUserId ?? SupabaseService.client.auth.currentUser?.id;
    if (userId != null && SupabaseService.isInitialized) {
      try {
        await SupabaseService.client.from('notifications').insert({
          'user_id': userId,
          'title': title,
          'body': body,
          'category': 'ticket',
          'target_kind': 'order',
          'target_id': orderId,
          'dedupe_key': 'order:$orderId:paid:user',
          'data': {
            'order_id': orderId,
            'concert_title': concertTitle,
            'amount': amount,
          },
          'is_read': false,
        });
        unawaited(load());
      } catch (e) {
        debugPrint(
            '[NotificationService] Gagal mencatat notifikasi berhasil: $e');
      }
    }
  }

  /// 3. Notifikasi Pending: Pembayaran Menunggu / Pending (Suara: gagal.mp3)
  Future<void> sendPaymentPendingNotification({
    required String orderId,
    required String concertTitle,
    required int amount,
    required DateTime expiresAt,
    String? targetUserId,
  }) async {
    final remainingMinutes = expiresAt.difference(DateTime.now()).inMinutes;
    final minsText =
        remainingMinutes > 0 ? '$remainingMinutes menit' : 'beberapa saat';
    const title = 'Selesaikan Pembayaran Tiket!';
    final body =
        'Pesanan tiket $concertTitle masih menunggu pembayaran. Selesaikan sebelum batas waktu berakhir ($minsText).';

    await showLocalNotification(
      title: title,
      body: body,
      category: LiveTixSoundCategory.pending,
      dedupeKey: 'order:$orderId:pending:user',
      data: {
        'order_id': orderId,
        'concert_title': concertTitle,
        'amount': amount,
        'expires_at': expiresAt.toIso8601String(),
      },
    );

    final userId = targetUserId ?? SupabaseService.client.auth.currentUser?.id;
    if (userId != null && SupabaseService.isInitialized) {
      try {
        await SupabaseService.client.from('notifications').insert({
          'user_id': userId,
          'title': title,
          'body': body,
          'category': 'payment',
          'target_kind': 'order',
          'target_id': orderId,
          'dedupe_key': 'order:$orderId:pending:user',
          'data': {
            'order_id': orderId,
            'concert_title': concertTitle,
            'amount': amount,
            'expires_at': expiresAt.toIso8601String(),
          },
          'is_read': false,
        });
        unawaited(load());
      } catch (e) {
        debugPrint('Gagal mencatat notifikasi pending payment ke database: $e');
      }
    }
  }

  /// 3. Notifikasi Approval: Konser disetujui, Akun produser/crewgate disetujui (Suara: gagal.mp3)
  Future<void> sendApprovalNotification({
    required String title,
    required String message,
    String? targetUserId,
  }) async {
    await showLocalNotification(
      title: title,
      body: message,
      category: LiveTixSoundCategory.pending,
      dedupeKey: 'approval:${title.hashCode}:${DateTime.now().minute}',
    );

    final userId = targetUserId ?? SupabaseService.client.auth.currentUser?.id;
    if (userId != null && SupabaseService.isInitialized) {
      try {
        await SupabaseService.client.from('notifications').insert({
          'user_id': userId,
          'title': title,
          'body': message,
          'category': 'approval',
          'dedupe_key': 'approval:${title.hashCode}:${DateTime.now().minute}',
          'data': {'message': message},
          'is_read': false,
        });
        unawaited(load());
      } catch (e) {
        debugPrint('[NotificationService] Gagal mencatat approval: $e');
      }
    }
  }

  /// 4. Notifikasi Pengingat: Pengingat tiket hangus / konser (Suara: pengingat_konser.mp3)
  Future<void> sendTicketExpiredNotification({
    required String concertTitle,
    String? ticketCode,
    String? targetUserId,
  }) async {
    const title = 'Tiket Telah Hangus';
    final body =
        'Tiket ${ticketCode ?? ''} untuk $concertTitle telah melewati batas waktu penggunaan.';

    await showLocalNotification(
      title: title,
      body: body,
      category: LiveTixSoundCategory.reminder,
      dedupeKey: 'ticket-expired:${ticketCode ?? concertTitle}',
      data: {
        'concert_title': concertTitle,
        'ticket_code': ticketCode,
      },
    );

    final userId = targetUserId ?? SupabaseService.client.auth.currentUser?.id;
    if (userId != null && SupabaseService.isInitialized) {
      try {
        await SupabaseService.client.from('notifications').insert({
          'user_id': userId,
          'title': title,
          'body': body,
          'category': 'ticket',
          'dedupe_key': 'ticket-expired:${ticketCode ?? concertTitle}',
          'data': {
            'concert_title': concertTitle,
            'ticket_code': ticketCode,
          },
          'is_read': false,
        });
        unawaited(load());
      } catch (e) {
        debugPrint(
            '[NotificationService] Gagal mencatat notifikasi tiket hangus: $e');
      }
    }
  }

  /// 5. Notifikasi Konser Baru: Konser baru tertambah di aplikasi (Suara: livetix.ogg / livetix.mp3)
  Future<void> sendNewConcertNotification({
    required String concertTitle,
    String? concertId,
    String? targetUserId,
  }) async {
    const title = 'Konser Baru Tersedia';
    final body = 'Tersedia konser baru: $concertTitle';

    await showLocalNotification(
      title: title,
      body: body,
      category: LiveTixSoundCategory.newConcert,
      dedupeKey: 'new_concert:${concertId ?? concertTitle}',
      data: {
        'concert_title': concertTitle,
        'concert_id': concertId,
      },
    );

    final userId = targetUserId ?? SupabaseService.client.auth.currentUser?.id;
    if (userId != null && SupabaseService.isInitialized) {
      try {
        await SupabaseService.client.from('notifications').insert({
          'user_id': userId,
          'title': title,
          'body': body,
          'category': 'concert',
          'target_kind': 'concert',
          'target_id': concertId,
          'dedupe_key': 'new_concert:${concertId ?? concertTitle}',
          'data': {
            'concert_title': concertTitle,
            'concert_id': concertId,
          },
          'is_read': false,
        });
        unawaited(load());
      } catch (e) {
        debugPrint('Gagal mencatat notifikasi konser baru ke database: $e');
      }
    }
  }

  /// Notifikasi Customer Service
  Future<void> sendCustomerServiceNotification({
    required String message,
    String? targetUserId,
  }) async {
    const title = 'Notifikasi Customer Service';
    final body = message;

    await showLocalNotification(
      title: title,
      body: body,
      category: LiveTixSoundCategory.general,
      data: {'message': message},
    );

    final userId = targetUserId ?? SupabaseService.client.auth.currentUser?.id;
    if (userId != null && SupabaseService.isInitialized) {
      try {
        await SupabaseService.client.from('notifications').insert({
          'user_id': userId,
          'title': title,
          'body': body,
          'category': 'support',
          'data': {
            'message': message,
          },
          'is_read': false,
        });
        unawaited(load());
      } catch (e) {
        debugPrint(
            'Gagal mencatat notifikasi customer service ke database: $e');
      }
    }
  }
}
