import 'package:flutter/material.dart';

import '../models/app_notification_model.dart';
import '../models/approval_models.dart';
import '../models/concert_model.dart';
import '../models/ticket_order_model.dart';
import '../screens/admin/admin_concert_detail_screen.dart';
import '../screens/admin/admin_producer_detail_screen.dart';
import '../screens/admin/admin_shell.dart';
import '../screens/checkout/payment_screen.dart';
import '../screens/concert/concert_detail_screen.dart';
import '../screens/gate_crew/gate_crew_main_screen.dart';
import '../screens/home/home_screen.dart';
import '../screens/promoter/producer_customer_service_screen.dart';
import '../screens/promoter/promoter_main_screen.dart';
import '../screens/refund/cancelled_ticket_detail_screen.dart';
import 'data_service.dart';

/// Mengarahkan pengguna dari notifikasi (Notification Center, popup lokal, atau FCM)
/// langsung ke halaman asal notifikasi tersebut.
class NotificationNavigation {
  NotificationNavigation._();

  static Future<void> handle(
    BuildContext context,
    AppNotificationModel notification,
  ) async {
    final user = DataService().currentUser;
    final role = (user?.role ?? '').trim().toLowerCase();
    final isGuest = user == null;

    final targetKind = (notification.targetKind ?? '').trim().toLowerCase();
    final targetId = (notification.targetId ?? '').trim();
    final category = notification.category.trim().toLowerCase();
    final action = (notification.action ?? '').trim().toLowerCase();
    final titleLower = notification.title.toLowerCase();
    final data = notification.data;

    // 1. Notifikasi Customer Service
    if (category == 'support' ||
        category == 'customer_service' ||
        titleLower.contains('customer service')) {
      if (!context.mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ProducerCustomerServiceScreen(
            isAdminInbox: role == 'admin',
            senderRole: user?.role ?? 'User',
          ),
        ),
      );
      return;
    }

    // 2. Notifikasi Pembayaran (Pending dengan QRIS, Gagal, atau Berhasil)
    final orderId = (data['order_id'] ??
            (targetKind == 'order' ? targetId : ''))
        .toString()
        .trim();
    if (category == 'payment' ||
        targetKind == 'order' ||
        action == 'payment_expired' ||
        orderId.isNotEmpty ||
        titleLower.contains('pembayaran')) {
      final tickets = await _loadUserTickets();
      if (!context.mounted) return;

      final matched = _findTicket(tickets, orderId: orderId, targetId: targetId);
      if (matched != null) {
        if (matched.isPendingPayment && matched.pendingOrder != null) {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => PaymentScreen(order: matched.pendingOrder!),
            ),
          );
          return;
        }
        if (matched.isCancelled) {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => CancelledTicketDetailScreen(ticket: matched),
            ),
          );
          return;
        }
      }

      // Pembayaran berhasil / kedaluwarsa -> arahkan ke tab Tiket User
      await Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(
          builder: (_) => HomeScreen(
            isGuest: isGuest,
            userName: user?.name ?? 'Guest',
            userInitials: user?.initials ?? 'G',
            initialNavIndex: 2,
          ),
        ),
        (route) => false,
      );
      return;
    }

    // 3. Notifikasi Tiket (Refund, Hangus, Aktif)
    final ticketId = (data['ticket_id'] ??
            (targetKind == 'ticket' ? targetId : ''))
        .toString()
        .trim();
    if (targetKind == 'ticket' ||
        category == 'ticket' ||
        ticketId.isNotEmpty ||
        action == 'request_refund') {
      final tickets = await _loadUserTickets();
      if (!context.mounted) return;

      final matched = _findTicket(tickets, targetId: ticketId);
      if (matched != null &&
          (action == 'request_refund' || matched.isCancelled)) {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => CancelledTicketDetailScreen(ticket: matched),
          ),
        );
        return;
      }

      await Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(
          builder: (_) => HomeScreen(
            isGuest: isGuest,
            userName: user?.name ?? 'Guest',
            userInitials: user?.initials ?? 'G',
            initialNavIndex: 2,
          ),
        ),
        (route) => false,
      );
      return;
    }

    // 4. Notifikasi Konser (Konser Baru, Detail Konser, Status Konser)
    final concertId = (data['concert_id'] ??
            (targetKind == 'concert' ? targetId : ''))
        .toString()
        .trim();
    final concertTitle = (data['concert_title'] ?? '').toString().trim();
    if (targetKind == 'concert' ||
        category == 'concert' ||
        concertId.isNotEmpty ||
        titleLower.contains('konser')) {
      if (role == 'admin') {
        if (!context.mounted) return;
        if (concertId.isNotEmpty) {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => AdminConcertDetailScreen(concertId: concertId),
            ),
          );
        } else {
          AdminNavigation.openApproval(ApprovalKind.concert);
          await Navigator.of(context).pushAndRemoveUntil(
            MaterialPageRoute<void>(
              settings: const RouteSettings(name: AdminShell.routeName),
              builder: (_) => const AdminShell(),
            ),
            (route) => false,
          );
        }
        return;
      }

      final concert = await _findConcert(
        concertId: concertId,
        concertTitle: concertTitle,
      );
      if (!context.mounted) return;

      if (concert != null) {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => ConcertDetailScreen(
              concert: concert,
              isGuest: isGuest,
            ),
          ),
        );
        return;
      }

      if (role == 'produser' || role == 'producer' || role == 'promoter') {
        await Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute<void>(
            builder: (_) => const PromoterMainScreen(initialTabIndex: 1),
          ),
          (route) => false,
        );
        return;
      }

      await Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(
          builder: (_) => HomeScreen(
            isGuest: isGuest,
            userName: user?.name ?? 'Guest',
            userInitials: user?.initials ?? 'G',
            initialNavIndex: 1,
          ),
        ),
        (route) => false,
      );
      return;
    }

    // 5. Notifikasi Produser
    if (targetKind == 'producer') {
      if (!context.mounted) return;
      if (role == 'admin' && targetId.isNotEmpty) {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => AdminProducerDetailScreen(producerId: targetId),
          ),
        );
        return;
      }
      if (role == 'produser' || role == 'producer' || role == 'promoter') {
        await Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute<void>(builder: (_) => const PromoterMainScreen()),
          (route) => false,
        );
        return;
      }
    }

    // 6. Notifikasi Gate Crew
    if (category == 'gate_crew' ||
        targetKind == 'gate_assignment' ||
        titleLower.contains('gate')) {
      if (!context.mounted) return;
      if (role == 'gatecrew' || role == 'crew') {
        await Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute<void>(
            settings: const RouteSettings(name: GateCrewMainScreen.routeName),
            builder: (_) => const GateCrewMainScreen(),
          ),
          (route) => false,
        );
        return;
      }
      if (role == 'produser' || role == 'producer' || role == 'promoter') {
        await Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute<void>(
            builder: (_) => const PromoterMainScreen(initialTabIndex: 3),
          ),
          (route) => false,
        );
        return;
      }
    }

    // 7. Notifikasi Approval Umum
    if (category == 'approval') {
      if (!context.mounted) return;
      if (role == 'admin') {
        AdminNavigation.openApproval(ApprovalKind.producer);
        await Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute<void>(
            settings: const RouteSettings(name: AdminShell.routeName),
            builder: (_) => const AdminShell(),
          ),
          (route) => false,
        );
        return;
      }
      if (role == 'produser' || role == 'producer' || role == 'promoter') {
        await Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute<void>(builder: (_) => const PromoterMainScreen()),
          (route) => false,
        );
        return;
      }
    }

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Halaman terkait notifikasi tidak tersedia.'),
        ),
      );
    }
  }

  static Future<List<UserTicketModel>> _loadUserTickets() async {
    final current = DataService().userTicketsNotifier.value;
    if (current.isNotEmpty) return current;
    await DataService().fetchUserTicketsFromSupabase();
    return DataService().userTicketsNotifier.value;
  }

  static UserTicketModel? _findTicket(
    List<UserTicketModel> tickets, {
    String orderId = '',
    String targetId = '',
  }) {
    for (final t in tickets) {
      if (orderId.isNotEmpty &&
          (t.id == orderId ||
              t.bookingCode == orderId ||
              t.pendingOrder?.orderId == orderId)) {
        return t;
      }
      if (targetId.isNotEmpty &&
          (t.id == targetId || t.bookingCode == targetId)) {
        return t;
      }
    }
    return null;
  }

  static Future<ConcertModel?> _findConcert({
    required String concertId,
    required String concertTitle,
  }) async {
    var events = await DataService().getEvents();
    var match = _matchConcert(events, concertId, concertTitle);
    if (match != null) return match;

    await DataService().fetchConcertsFromSupabase(forceRefresh: true);
    events = await DataService().getEvents();
    return _matchConcert(events, concertId, concertTitle);
  }

  static ConcertModel? _matchConcert(
    List<ConcertModel> events,
    String concertId,
    String concertTitle,
  ) {
    if (concertId.isNotEmpty) {
      for (final c in events) {
        if (c.id == concertId) return c;
      }
    }
    if (concertTitle.isNotEmpty) {
      final lower = concertTitle.toLowerCase();
      for (final c in events) {
        if (c.title.toLowerCase() == lower) return c;
      }
    }
    return null;
  }
}
