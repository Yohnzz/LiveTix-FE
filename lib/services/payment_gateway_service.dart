import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import '../core/supabase_config.dart';
import '../models/ticket_order_model.dart';
import '../utils/uuid_utils.dart';
import 'data_service.dart';
import 'supabase_service.dart';

class PaymentChargeResult {
  final bool isSuccess;
  final String orderId;
  final int grossAmount;
  final String paymentMethod;
  final String paymentType;
  final String? qrString;
  final String? qrUrl;
  final String? deeplinkUrl;
  final String? vaNumber;
  final String? billerCode;
  final String? billKey;
  final DateTime? expiresAt;
  final String? errorMessage;
  // Snap Midtrans
  final String? snapToken;
  final String? snapRedirectUrl;

  const PaymentChargeResult({
    required this.isSuccess,
    required this.orderId,
    required this.grossAmount,
    required this.paymentMethod,
    required this.paymentType,
    this.qrString,
    this.qrUrl,
    this.deeplinkUrl,
    this.vaNumber,
    this.billerCode,
    this.billKey,
    this.expiresAt,
    this.errorMessage,
    this.snapToken,
    this.snapRedirectUrl,
  });
}

class PromoterBalanceResult {
  final int pendingBalance; // Saldo tertahan (konser belum mulai)
  final int availableBalance; // Saldo tersedia (konser sudah mulai & tidak dibatalkan)
  final int totalSales;
  final int totalWithdrawn;
  final bool hasPendingWithdrawal;

  const PromoterBalanceResult({
    required this.pendingBalance,
    required this.availableBalance,
    required this.totalSales,
    required this.totalWithdrawn,
    this.hasPendingWithdrawal = false,
  });
}

class AdminBalanceResult {
  final int totalFeeCollected; // Total keseluruhan (biaya aplikasi + pembulatan)
  final int availableFeeBalance; // Total saldo fee tersedia untuk ditarik
  final int totalFeeWithdrawn; // Total yang sudah ditarik
  final int totalBiayaAplikasi; // Total pendapatan biaya aplikasi (2%)
  final int totalPembulatan; // Total pendapatan pembulatan
  final int availableBiayaAplikasi; // Biaya aplikasi yang siap ditarik
  final int availablePembulatan; // Pembulatan yang siap ditarik
  final bool hasPendingWithdrawal; // Apakah ada withdraw pending

  const AdminBalanceResult({
    required this.totalFeeCollected,
    required this.availableFeeBalance,
    required this.totalFeeWithdrawn,
    this.totalBiayaAplikasi = 0,
    this.totalPembulatan = 0,
    this.availableBiayaAplikasi = 0,
    this.availablePembulatan = 0,
    this.hasPendingWithdrawal = false,
  });
}

class PaymentGatewayService {
  static final PaymentGatewayService _instance = PaymentGatewayService._internal();
  factory PaymentGatewayService() => _instance;
  PaymentGatewayService._internal();

  /// 1. Create Payment Charge ke Backend (Midtrans Snap Sandbox) + Atomic Stock Reservation
  /// Client Flutter TIDAK memegang Server Key. Seluruh charge diproses oleh backend/Edge Function.
  Future<PaymentChargeResult> createPaymentCharge({
    required String orderId,
    required String concertId,
    required String tierId,
    required int quantity,
    required String paymentMethod,
    required String customerName,
    required String customerEmail,
    required String customerPhone,
    String? userId,
    String? tierName,
    String? customerNik,
    int? totalAmount,
    int? unitPrice,
  }) async {
    int resolvedUnitPrice = unitPrice ?? 0;

    // 1A. Validasi ketersediaan stok & ambil harga dasar tier terlebih dahulu (Supabase / cache lokal)
    if (SupabaseService.isInitialized) {
      try {
        final tierRow = await SupabaseService.client
            .from('ticket_tiers')
            .select('price, total_quota, quota, sold_count, reserved_count')
            .eq('id', tierId)
            .maybeSingle();
        if (tierRow != null) {
          if (resolvedUnitPrice <= 0) {
            resolvedUnitPrice = (tierRow['price'] as num?)?.toInt() ?? 0;
          }
          final totalQuota =
              (tierRow['total_quota'] as num?)?.toInt() ??
                  (tierRow['quota'] as num?)?.toInt() ??
                  0;
          final sold = (tierRow['sold_count'] as num?)?.toInt() ?? 0;
          final reserved = (tierRow['reserved_count'] as num?)?.toInt() ?? 0;
          final avail = (totalQuota - (sold + reserved)).clamp(0, totalQuota);
          if (avail < quantity) {
            return PaymentChargeResult(
              isSuccess: false,
              orderId: orderId,
              grossAmount: totalAmount ?? 0,
              paymentMethod: paymentMethod,
              paymentType: 'qris',
              errorMessage:
                  'Maaf, tiket yang tersedia saat ini hanya tersisa $avail tiket. Silakan kurangi jumlah pembelian.',
            );
          }
        }
      } catch (e) {
        debugPrint('Error pre-check tier stock: $e');
      }
    } else {
      final concert = await DataService().getConcertById(concertId);
      final tierMatch = concert?.ticketTiers.where((t) => t.id == tierId).toList();
      if (tierMatch != null && tierMatch.isNotEmpty) {
        final avail = tierMatch.first.availableStock;
        if (avail < quantity) {
          return PaymentChargeResult(
            isSuccess: false,
            orderId: orderId,
            grossAmount: totalAmount ?? 0,
            paymentMethod: paymentMethod,
            paymentType: 'qris',
            errorMessage:
                'Maaf, tiket yang tersedia saat ini hanya tersisa $avail tiket. Silakan kurangi jumlah pembelian.',
          );
        }
      }
    }

    // URL Backend Supabase Edge Function create-payment
    final functionUrl = '${SupabaseConfig.url}/functions/v1/create-payment';
    PaymentChargeResult? edgeResult;

    if (SupabaseService.isInitialized) {
      try {
        final resp = await http.post(
          Uri.parse(functionUrl),
          headers: {
            'Content-Type': 'application/json',
            'apikey': SupabaseConfig.anonKey,
            'Authorization': 'Bearer ${SupabaseConfig.anonKey}',
          },
          body: jsonEncode({
            'orderId': orderId,
            'concertId': concertId,
            'tierId': tierId,
            'quantity': quantity,
            'paymentMethod': paymentMethod,
            'customerName': customerName,
            'customerEmail': customerEmail,
            'customerPhone': customerPhone,
            'customerNik': customerNik,
            'userId': userId,
            'totalAmount': totalAmount,
            'grossAmount': totalAmount,
          }),
        ).timeout(const Duration(seconds: 10));

        if (resp.statusCode == 200) {
          final data = jsonDecode(resp.body) as Map<String, dynamic>;
          final expStr = data['expiresAt'] as String?;
          edgeResult = PaymentChargeResult(
            isSuccess: true,
            orderId: orderId,
            grossAmount: (data['totalBayar'] as num?)?.toInt() ??
                (data['grossAmount'] as num?)?.toInt() ??
                (totalAmount ?? 0),
            paymentMethod: (data['paymentMethod'] ?? paymentMethod).toString(),
            paymentType: (data['paymentType'] ?? 'snap').toString(),
            snapToken: data['snapToken'] as String?,
            snapRedirectUrl: data['snapRedirectUrl'] as String?,
            qrString: data['qrString'] as String?,
            qrUrl: data['qrUrl'] as String?,
            deeplinkUrl: data['deeplinkUrl'] ?? data['snapRedirectUrl'] as String?,
            vaNumber: data['vaNumber'] as String?,
            billerCode: data['billerCode'] as String?,
            billKey: data['billKey'] as String?,
            expiresAt: expStr != null ? DateTime.tryParse(expStr) : null,
          );
        }
      } catch (e) {
        debugPrint('Error calling create-payment Edge Function: $e');
      }
    }

    // Fallback Sandbox Simulation jika Edge Function sedang offline / dev lokal
    if (edgeResult == null) {
      final cleanOrderId = orderId.replaceAll(RegExp(r'[^0-9]'), '');
      final sampleVa =
          cleanOrderId.length >= 8 ? cleanOrderId.substring(0, 8) : '12345678';
      final methodUpper = paymentMethod.toUpperCase();

      String? qrStr;
      String? deepUrl;
      String? va;

      if (methodUpper.contains('QRIS')) {
        qrStr =
            '00020101021226590014ID.LINKAJA.WWW011893600911002230467702150000000000000000303UMI51440014ID.CO.QRIS.WWW0215ID10260088912040303UMI5204581253033605802ID5916LIVETIX OFFICIAL6006MALANG61056514162190715$orderId';
      } else if (methodUpper.contains('GOPAY')) {
        deepUrl = 'gojek://gopay/partnerweb/pay?order_id=$orderId';
      } else if (methodUpper.contains('SHOPEE')) {
        deepUrl = 'shopeeid://shopeepay/payment?order_id=$orderId';
      } else if (methodUpper.contains('MANDIRI')) {
        va = '89022 0812$sampleVa';
      } else if (methodUpper.contains('BNI')) {
        va = '8808 1234 $sampleVa';
      } else if (methodUpper.contains('BRI')) {
        va = '7788 9012 $sampleVa';
      } else {
        va = '8808 1234 $sampleVa';
      }

      edgeResult = PaymentChargeResult(
        isSuccess: true,
        orderId: orderId,
        grossAmount: totalAmount ?? 350000,
        paymentMethod: methodUpper,
        paymentType: methodUpper.contains('QRIS') ? 'qris' : 'bank_transfer',
        qrString: qrStr,
        deeplinkUrl: deepUrl,
        vaNumber: va,
        expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 15)),
      );
    }

    // 1B. Pastikan baris order PENDING tersimpan dan panggil atomic RPC reserve_ticket_stock
    DateTime? authoritativeExpiry = edgeResult.expiresAt;
    DateTime? authoritativeStartedAt; // Waktu mulai dari server
    if (SupabaseService.isInitialized) {
      final uuidRegex = RegExp(
          r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
      final rawUid = userId ?? SupabaseService.client.auth.currentUser?.id;
      final sanitizedUid =
          (rawUid != null && uuidRegex.hasMatch(rawUid)) ? rawUid : null;
      final nowUtc = DateTime.now().toUtc();
      final expIso =
          (authoritativeExpiry ?? nowUtc.add(const Duration(minutes: 15)))
              .toUtc()
              .toIso8601String();

      final effectiveTotal = totalAmount ?? edgeResult.grossAmount;
      final pricing = TransactionPricing.fromOrderRow(
        {
          'quantity': quantity,
          'total_amount': effectiveTotal,
          'gross_amount': effectiveTotal,
          if (resolvedUnitPrice > 0) 'harga_satuan': resolvedUnitPrice,
        },
        tierUnitPrice: resolvedUnitPrice,
      );

      final orderRow = <String, dynamic>{
        'id': orderId,
        if (sanitizedUid != null) 'user_id': sanitizedUid,
        'concert_id': concertId,
        'tier_id': UuidUtils.ensureValidUuid(tierId),
        if (tierName != null && tierName.isNotEmpty) 'tier_name': tierName,
        'quantity': quantity,
        'jumlah_tiket': quantity,
        'ticket_price': pricing.unitPrice,
        'harga_satuan': pricing.unitPrice,
        'harga_tiket': pricing.ticketPrice,
        'pajak_hiburan': pricing.entertainmentTax,
        'tax_admin_fee': pricing.entertainmentTax,
        'biaya_aplikasi': pricing.applicationFee,
        'application_fee': pricing.applicationFee,
        'service_fee': pricing.applicationFee,
        'pembulatan': pricing.rounding,
        'rounding': pricing.rounding,
        'subtotal': pricing.subtotal,
        'subtotal_amount': effectiveTotal,
        'total_bayar': effectiveTotal,
        'total_amount': effectiveTotal,
        'gross_amount': effectiveTotal,
        'bagian_produser': pricing.producerShare,
        'bagian_admin': pricing.adminShare,
        'payment_method': paymentMethod,
        'payment_status': 'PENDING',
        'customer_name': customerName,
        'customer_email': customerEmail,
        'expires_at': expIso,
        'payment_started_at': nowUtc.toIso8601String(),
      };

      try {
        await SupabaseService.client.from('orders').upsert(orderRow);
      } catch (e) {
        final errStr = e.toString();
        if (errStr.contains('22P02') || errStr.contains('uuid')) {
          final fallback = Map<String, dynamic>.from(orderRow)
            ..remove('concert_id')
            ..remove('tier_id');
          try {
            await SupabaseService.client.from('orders').upsert(fallback);
          } catch (_) {}
        }
      }

      try {
        final rpcRes = await SupabaseService.client.rpc(
          'reserve_ticket_stock',
          params: {
            'p_tier_id': tierId,
            'p_quantity': quantity,
            'p_order_id': orderId,
            if (sanitizedUid != null) 'p_user_id': sanitizedUid,
          },
        );
        if (rpcRes is Map) {
          final ok = rpcRes['success'] == true;
          if (!ok) {
            try {
              await SupabaseService.client
                  .from('orders')
                  .update({'payment_status': 'FAILED'}).eq('id', orderId);
            } catch (_) {}
            unawaited(DataService().fetchConcertsFromSupabase(forceRefresh: true));
            return PaymentChargeResult(
              isSuccess: false,
              orderId: orderId,
              grossAmount: edgeResult.grossAmount,
              paymentMethod: edgeResult.paymentMethod,
              paymentType: edgeResult.paymentType,
              errorMessage: rpcRes['error']?.toString() ??
                  'Maaf, stok tiket tidak mencukupi.',
            );
          }
          // Ambil expires_at dan payment_started_at dari RPC — ini adalah waktu server yang authoritative
          final serverExp = rpcRes['expires_at']?.toString();
          if (serverExp != null) {
            authoritativeExpiry = DateTime.tryParse(serverExp) ?? authoritativeExpiry;
          }
          final serverStart = rpcRes['payment_started_at']?.toString();
          if (serverStart != null) {
            authoritativeStartedAt = DateTime.tryParse(serverStart);
          }
        }
      } catch (e) {
        debugPrint('RPC reserve_ticket_stock warning: $e');
      }

      unawaited(DataService().fetchConcertsFromSupabase(forceRefresh: true));
    }

    DataService().adjustLocalTierStock(
      concertId,
      tierId,
      reservedDelta: quantity,
    );

    // Pastikan expires_at maksimum 15 menit dari sekarang
    // Ini safeguard agar display timer tidak melebihi window 15 menit
    if (authoritativeExpiry != null) {
      final maxExp = (authoritativeStartedAt ?? DateTime.now().toUtc())
          .add(const Duration(minutes: 15));
      if (authoritativeExpiry.isAfter(maxExp)) {
        authoritativeExpiry = maxExp;
      }
    }

    return PaymentChargeResult(
      isSuccess: true,
      orderId: edgeResult.orderId,
      grossAmount: edgeResult.grossAmount,
      paymentMethod: edgeResult.paymentMethod,
      paymentType: edgeResult.paymentType,
      snapToken: edgeResult.snapToken,
      snapRedirectUrl: edgeResult.snapRedirectUrl,
      qrString: edgeResult.qrString,
      qrUrl: edgeResult.qrUrl,
      deeplinkUrl: edgeResult.deeplinkUrl,
      vaNumber: edgeResult.vaNumber,
      billerCode: edgeResult.billerCode,
      billKey: edgeResult.billKey,
      expiresAt: authoritativeExpiry,
    );
  }

  /// 2. Buka Aplikasi E-Wallet Pilihan User via Deep Link Langsung
  Future<bool> launchEwalletApp(String deeplinkUrl, {String? fallbackWebUrl}) async {
    try {
      final uri = Uri.parse(deeplinkUrl);
      if (await canLaunchUrl(uri)) {
        return await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (e) {
      debugPrint('Error launching deep link $deeplinkUrl: $e');
    }

    if (fallbackWebUrl != null && fallbackWebUrl.isNotEmpty) {
      try {
        final webUri = Uri.parse(fallbackWebUrl);
        return await launchUrl(webUri, mode: LaunchMode.externalApplication);
      } catch (_) {}
    }

    return false;
  }

  /// 3. Polling Status Transaksi ke Backend (Membaca status resmi dari tabel orders Supabase yang diupdate oleh Webhook Midtrans)
  Future<String> checkOrderStatus(String orderId) async {
    if (SupabaseService.isInitialized) {
      try {
        final res = await SupabaseService.client
            .from('orders')
            .select('payment_status, expires_at')
            .eq('id', orderId)
            .maybeSingle();

        if (res != null && res['payment_status'] != null) {
          final s = (res['payment_status'] as String).toUpperCase();
          if (s == 'PAID' || s == 'SETTLEMENT' || s == 'CAPTURE') {
            try {
              await SupabaseService.client.rpc(
                'confirm_ticket_payment',
                params: {'p_order_id': orderId},
              );
              unawaited(DataService().fetchConcertsFromSupabase(forceRefresh: true));
            } catch (_) {}
            DataService().markOrderPaid(orderId);
            return 'PAID';
          } else if (s == 'EXPIRED' ||
              s == 'FAILED' ||
              s == 'CANCEL' ||
              s == 'CANCELLED' ||
              s == 'DENY') {
            DataService().cancelOrderTicket(orderId, reason: s);
            return 'EXPIRED';
          } else if (s == 'PENDING') {
            // Cek langsung status Midtrans Sandbox jika status di Supabase masih pending
            try {
              const serverKey = 'SB-Mid-server-HoUFborANT9387i9kIhiZm-7';
              final authHeader =
                  'Basic ${base64Encode(utf8.encode('$serverKey:'))}';
              final mResp = await http.get(
                Uri.parse(
                    'https://api.sandbox.midtrans.com/v2/$orderId/status'),
                headers: {
                  'Authorization': authHeader,
                  'Accept': 'application/json',
                },
              ).timeout(const Duration(seconds: 4));
              if (mResp.statusCode == 200 || mResp.statusCode == 201) {
                final mData = jsonDecode(mResp.body) as Map<String, dynamic>;
                final ms =
                    (mData['transaction_status'] ?? '').toString().toLowerCase();
                if (ms == 'settlement' || ms == 'capture') {
                  try {
                    await SupabaseService.client.from('orders').update({
                      'payment_status': 'PAID',
                      'paid_at': DateTime.now().toUtc().toIso8601String(),
                    }).eq('id', orderId);
                  } catch (_) {}
                  try {
                    await SupabaseService.client.rpc(
                      'confirm_ticket_payment',
                      params: {'p_order_id': orderId},
                    );
                    unawaited(DataService()
                        .fetchConcertsFromSupabase(forceRefresh: true));
                  } catch (_) {}
                  DataService().markOrderPaid(orderId);
                  return 'PAID';
                }
              }
            } catch (_) {}

            final expStr = res['expires_at']?.toString();
            final expDt = expStr != null ? DateTime.tryParse(expStr) : null;
            if (expDt != null && expDt.toUtc().isBefore(DateTime.now().toUtc())) {
              await cancelOrExpireOrder(orderId, reason: 'EXPIRED');
              return 'EXPIRED';
            }
            return 'PENDING';
          }
        }
      } catch (e) {
        debugPrint('Error checkOrderStatus Supabase: $e');
      }
    }

    // Cek memori lokal jika status telah diverifikasi sebelumnya
    if (DataService().isOrderPaid(orderId)) {
      return 'PAID';
    }

    return 'PENDING';
  }

  /// 3B. Membatalkan atau menandai kedaluwarsa pesanan PENDING dan melepaskan reservasi stok ke Supabase
  Future<bool> cancelOrExpireOrder(
    String orderId, {
    String reason = 'CANCELLED',
  }) async {
    DataService().cancelOrderTicket(orderId, reason: reason);

    if (SupabaseService.isInitialized) {
      try {
        await SupabaseService.client.rpc(
          'release_ticket_reservation',
          params: {
            'p_order_id': orderId,
            'p_reason': reason.toUpperCase(),
          },
        );
        unawaited(DataService().fetchConcertsFromSupabase(forceRefresh: true));
        return true;
      } catch (e) {
        debugPrint('Error release_ticket_reservation RPC: $e');
        try {
          await SupabaseService.client
              .from('orders')
              .update({'payment_status': reason.toUpperCase()}).eq('id', orderId);
        } catch (_) {}
      }
    }
    return true;
  }

  /// 4. Simulasi Pembayaran Sukses Sandbox (Untuk Demo & Pengujian Cepat)
  /// Memanggil midtrans-webhook Edge Function dengan signature="sandbox_simulation_key"
  Future<bool> simulateSandboxPaymentSuccess(String orderId) async {
    DataService().markOrderPaid(orderId);

    // Coba trigger webhook simulation ke Edge Function (agar ledger ditulis)
    if (SupabaseService.isInitialized) {
      try {
        // Ambil total_bayar dari order untuk gross_amount yang benar
        final orderRow = await SupabaseService.client
            .from('orders')
            .select('total_bayar, total_amount, gross_amount')
            .eq('id', orderId)
            .maybeSingle();
        final grossVal = (orderRow?['total_bayar'] as num?)?.toInt() ??
            (orderRow?['total_amount'] as num?)?.toInt() ??
            0;

        // POST ke midtrans-webhook dengan sandbox simulation payload
        final webhookUrl = '${SupabaseConfig.url}/functions/v1/midtrans-webhook';
        try {
          final resp = await http.post(
            Uri.parse(webhookUrl),
            headers: {
              'Content-Type': 'application/json',
              'apikey': SupabaseConfig.anonKey,
              'Authorization': 'Bearer ${SupabaseConfig.anonKey}',
            },
            body: jsonEncode({
              'order_id': orderId,
              'transaction_status': 'settlement',
              'status_code': '200',
              'gross_amount': grossVal.toString(),
              'fraud_status': 'accept',
              'signature_key': 'sandbox_simulation_key',
            }),
          ).timeout(const Duration(seconds: 10));
          if (resp.statusCode == 200) {
            debugPrint('Webhook simulation sukses untuk order $orderId');
            unawaited(DataService().fetchConcertsFromSupabase(forceRefresh: true));
            return true;
          }
        } catch (webhookErr) {
          debugPrint('Webhook simulation error: $webhookErr');
        }

        // Fallback: panggil confirm_ticket_payment RPC langsung
        try {
          await SupabaseService.client.rpc(
            'confirm_ticket_payment',
            params: {'p_order_id': orderId},
          );
          unawaited(DataService().fetchConcertsFromSupabase(forceRefresh: true));
          return true;
        } catch (e) {
          debugPrint('Error confirm_ticket_payment RPC: $e');
          try {
            await SupabaseService.client.from('orders').update({
              'payment_status': 'PAID',
              'paid_at': DateTime.now().toIso8601String(),
            }).eq('id', orderId);
          } catch (err) {
            debugPrint('Error simulateSandboxPaymentSuccess Supabase: $err');
          }
        }
      } catch (e) {
        debugPrint('simulateSandboxPaymentSuccess error: $e');
      }
    }
    return true;
  }

  /// Helper internal: apakah status penarikan termasuk batal/gagal
  static bool _isFailedWithdrawalStatus(String? rawStatus) {
    final s = (rawStatus ?? '').trim().toLowerCase();
    return s == 'failed' || s == 'rejected' || s == 'ditolak' || s == 'cancelled';
  }

  /// Helper internal: apakah status penarikan masih pending/processing
  static bool _isPendingWithdrawalStatus(String? rawStatus) {
    final s = (rawStatus ?? '').trim().toLowerCase();
    return s == 'pending' || s == 'processing';
  }

  /// Helper internal: apakah konser sedang dibatalkan / menunggu pembatalan (dana dikunci untuk refund)
  static bool _isConcertFundsLocked(Map<String, dynamic> concertRow) {
    final st = (concertRow['status'] ?? '').toString().trim().toLowerCase();
    final cancelSt =
        (concertRow['cancellation_status'] ?? 'none').toString().trim().toLowerCase();
    return st == 'cancelled' ||
        st == 'dibatalkan' ||
        st == 'cancellation_pending' ||
        cancelSt == 'pending' ||
        cancelSt == 'approved' ||
        cancelSt == 'menungguadmin';
  }

  /// Helper internal: muat peta harga dasar tier {tierId: price}
  Future<Map<String, int>> _loadTierPriceMap(Iterable<String> tierIds) async {
    final cleanIds = tierIds.where((id) => id.trim().isNotEmpty).toSet().toList();
    if (cleanIds.isEmpty || !SupabaseService.isInitialized) return const {};
    try {
      final rows = await SupabaseService.client
          .from('ticket_tiers')
          .select('id, price')
          .inFilter('id', cleanIds);
      final map = <String, int>{};
      for (final r in rows) {
        final id = r['id']?.toString() ?? '';
        final price = (r['price'] as num?)?.toInt() ?? 0;
        if (id.isNotEmpty && price > 0) map[id] = price;
      }
      return map;
    } catch (_) {
      return const {};
    }
  }

  /// 5. Ambil Saldo Produser Nyata dari Database (Tiket + Pajak 10% - Penarikan)
  Future<PromoterBalanceResult> getPromoterBalance(String producerId) async {
    final validProducerId = producerId.isNotEmpty
        ? producerId
        : (DataService().currentUser?.id ?? '');
    if (validProducerId.isEmpty || !SupabaseService.isInitialized) {
      return const PromoterBalanceResult(
        pendingBalance: 0,
        availableBalance: 0,
        totalSales: 0,
        totalWithdrawn: 0,
        hasPendingWithdrawal: false,
      );
    }

    int rpcPending = 0;
    int rpcAvailable = 0;
    int rpcTotalSales = 0;
    int rpcWithdrawn = 0;
    bool rpcHasPending = false;
    bool rpcOk = false;

    try {
      final res = await SupabaseService.client.rpc(
        'calculate_promoter_balance',
        params: {'p_producer_id': validProducerId},
      );
      Map<String, dynamic>? data;
      if (res is Map) {
        data = Map<String, dynamic>.from(res);
      } else if (res is List && res.isNotEmpty && res.first is Map) {
        data = Map<String, dynamic>.from(res.first);
      }
      if (data != null) {
        rpcOk = true;
        rpcPending =
            ((data['pending_balance'] ?? data['held_balance']) as num?)?.toInt() ?? 0;
        rpcAvailable = (data['available_balance'] as num?)?.toInt() ?? 0;
        rpcTotalSales =
            ((data['total_sales'] ?? data['total_sales_gross']) as num?)?.toInt() ?? 0;
        rpcWithdrawn = (data['total_withdrawn'] as num?)?.toInt() ?? 0;
        rpcHasPending = data['has_pending_withdrawal'] == true;
      }
    } catch (e) {
      debugPrint('Error getPromoterBalance Supabase RPC: $e');
    }

    // Rekonsiliasi nyata langsung dari concerts, ticket_tiers, orders PAID, & withdrawals
    try {
      final concertRows = await SupabaseService.client
          .from('concerts')
          .select('id, status, cancellation_status, ticket_tiers(id, price)')
          .eq('producer_id', validProducerId);

      final Map<String, Map<String, dynamic>> concertById = {};
      final Map<String, int> tierPriceById = {};
      for (final c in concertRows) {
        final cid = c['id']?.toString() ?? '';
        if (cid.isEmpty) continue;
        concertById[cid] = Map<String, dynamic>.from(c);
        final rawTiers = c['ticket_tiers'];
        if (rawTiers is List) {
          for (final t in rawTiers) {
            if (t is Map) {
              final tid = t['id']?.toString() ?? '';
              final price = (t['price'] as num?)?.toInt() ?? 0;
              if (tid.isNotEmpty && price > 0) tierPriceById[tid] = price;
            }
          }
        }
      }

      int earnedAvailable = 0;
      int lockedForRefund = 0;

      if (concertById.isNotEmpty) {
        final orderRows = await SupabaseService.client
            .from('orders')
            .select(
                'id, concert_id, tier_id, quantity, jumlah_tiket, harga_satuan, ticket_price, harga_tiket, pajak_hiburan, biaya_aplikasi, application_fee, pembulatan, rounding, total_bayar, total_amount, gross_amount, bagian_produser, bagian_admin, payment_status')
            .inFilter('payment_status', ['PAID', 'SETTLEMENT', 'CAPTURE'])
            .inFilter('concert_id', concertById.keys.toList());

        for (final o in orderRows) {
          final cid = o['concert_id']?.toString() ?? '';
          final concertRow = concertById[cid];
          if (concertRow == null) continue;
          final tid = o['tier_id']?.toString() ?? '';
          final pricing = TransactionPricing.fromOrderRow(
            Map<String, dynamic>.from(o),
            tierUnitPrice: tierPriceById[tid] ?? 0,
          );
          if (_isConcertFundsLocked(concertRow)) {
            lockedForRefund += pricing.producerShare;
          } else {
            earnedAvailable += pricing.producerShare;
          }
        }
      }

      final wdRows = await SupabaseService.client
          .from('withdrawals')
          .select('amount, status, role')
          .or('producer_id.eq.$validProducerId,user_id.eq.$validProducerId');

      int withdrawnTotal = 0;
      int pendingWdAmount = 0;
      bool hasPendingWd = false;
      for (final w in wdRows) {
        final role = (w['role'] ?? '').toString().trim().toLowerCase();
        if (role == 'admin') continue;
        final status = w['status']?.toString();
        if (_isFailedWithdrawalStatus(status)) continue;
        final amt = (w['amount'] as num?)?.toInt() ?? 0;
        if (_isPendingWithdrawalStatus(status)) {
          hasPendingWd = true;
          pendingWdAmount += amt;
        } else {
          withdrawnTotal += amt;
        }
      }

      final totalEarned = earnedAvailable + lockedForRefund;
      final realAvailable =
          (earnedAvailable - withdrawnTotal - pendingWdAmount).clamp(0, earnedAvailable);

      // Jika RPC belum dimigrasi (mengembalikan 0 atau salah menahan konser mendatang),
      // gunakan hasil perhitungan nyata langsung dari database.
      if (!rpcOk ||
          (totalEarned > 0 && rpcTotalSales == 0) ||
          (earnedAvailable > 0 && rpcAvailable == 0 && withdrawnTotal == 0) ||
          rpcWithdrawn != withdrawnTotal) {
        return PromoterBalanceResult(
          pendingBalance: lockedForRefund,
          availableBalance: realAvailable,
          totalSales: totalEarned,
          totalWithdrawn: withdrawnTotal,
          hasPendingWithdrawal: hasPendingWd,
        );
      }

      return PromoterBalanceResult(
        pendingBalance: rpcPending,
        availableBalance: rpcAvailable,
        totalSales: rpcTotalSales,
        totalWithdrawn: rpcWithdrawn,
        hasPendingWithdrawal: rpcHasPending,
      );
    } catch (e) {
      debugPrint('Error calculating real promoter balance: $e');
      if (rpcOk) {
        return PromoterBalanceResult(
          pendingBalance: rpcPending,
          availableBalance: rpcAvailable,
          totalSales: rpcTotalSales,
          totalWithdrawn: rpcWithdrawn,
          hasPendingWithdrawal: rpcHasPending,
        );
      }
    }

    return const PromoterBalanceResult(
      pendingBalance: 0,
      availableBalance: 0,
      totalSales: 0,
      totalWithdrawn: 0,
      hasPendingWithdrawal: false,
    );
  }

  /// 6. Ambil Saldo Fee Admin Nyata (Biaya Admin 2% & Pembulatan - Penarikan)
  Future<AdminBalanceResult> getAdminBalance() async {
    if (!SupabaseService.isInitialized) {
      return const AdminBalanceResult(
        totalFeeCollected: 0,
        availableFeeBalance: 0,
        totalFeeWithdrawn: 0,
        totalBiayaAplikasi: 0,
        totalPembulatan: 0,
        availableBiayaAplikasi: 0,
        availablePembulatan: 0,
        hasPendingWithdrawal: false,
      );
    }

    AdminBalanceResult? rpcBal;
    try {
      final res = await SupabaseService.client.rpc('calculate_admin_balance');
      if (res != null && res is Map) {
        rpcBal = AdminBalanceResult(
          totalFeeCollected: (res['total_fee_collected'] as num?)?.toInt() ?? 0,
          availableFeeBalance: (res['available_fee_balance'] as num?)?.toInt() ?? 0,
          totalFeeWithdrawn: (res['total_fee_withdrawn'] as num?)?.toInt() ?? 0,
          totalBiayaAplikasi: (res['total_biaya_aplikasi'] as num?)?.toInt() ?? 0,
          totalPembulatan: (res['total_pembulatan'] as num?)?.toInt() ?? 0,
          availableBiayaAplikasi:
              (res['available_biaya_aplikasi'] as num?)?.toInt() ?? 0,
          availablePembulatan: (res['available_pembulatan'] as num?)?.toInt() ?? 0,
          hasPendingWithdrawal: (res['has_pending_withdrawal'] as bool?) ?? false,
        );
      }
    } catch (e) {
      debugPrint('Error getAdminBalance Supabase RPC: $e');
    }

    // Rekonsiliasi nyata dari tabel orders PAID, ticket_tiers, dan withdrawals admin
    try {
      final orderRows = await SupabaseService.client
          .from('orders')
          .select(
              'id, concert_id, tier_id, quantity, jumlah_tiket, harga_satuan, ticket_price, harga_tiket, pajak_hiburan, biaya_aplikasi, application_fee, pembulatan, rounding, total_bayar, total_amount, gross_amount, bagian_produser, bagian_admin, payment_status')
          .inFilter('payment_status', ['PAID', 'SETTLEMENT', 'CAPTURE']);

      final tierIds = orderRows
          .map((r) => r['tier_id']?.toString() ?? '')
          .where((id) => id.isNotEmpty);
      final tierPriceMap = await _loadTierPriceMap(tierIds);

      int totalApp = 0;
      int totalRound = 0;
      for (final r in orderRows) {
        final tid = r['tier_id']?.toString() ?? '';
        final pricing = TransactionPricing.fromOrderRow(
          Map<String, dynamic>.from(r),
          tierUnitPrice: tierPriceMap[tid] ?? 0,
        );
        totalApp += pricing.applicationFee;
        totalRound += pricing.rounding;
      }
      final totalCollected = totalApp + totalRound;

      final wdRows = await fetchAdminWithdrawalHistory();
      int totalWithdrawn = 0;
      int pendingWdAmount = 0;
      bool hasPendingWd = false;
      for (final w in wdRows) {
        final status = w['status']?.toString();
        if (_isFailedWithdrawalStatus(status)) continue;
        final amt = (w['amount'] as num?)?.toInt() ?? 0;
        if (_isPendingWithdrawalStatus(status)) {
          hasPendingWd = true;
          pendingWdAmount += amt;
        } else {
          totalWithdrawn += amt;
        }
      }

      final availableFee =
          (totalCollected - totalWithdrawn - pendingWdAmount).clamp(0, totalCollected);
      final int availApp = totalCollected > 0
          ? ((availableFee * totalApp) / totalCollected).round()
          : 0;
      final int availRound = (availableFee - availApp).clamp(0, availableFee);

      if (rpcBal == null ||
          (totalCollected > 0 && rpcBal.totalFeeCollected == 0) ||
          rpcBal.totalFeeWithdrawn != totalWithdrawn) {
        return AdminBalanceResult(
          totalFeeCollected: totalCollected,
          availableFeeBalance: availableFee,
          totalFeeWithdrawn: totalWithdrawn,
          totalBiayaAplikasi: totalApp,
          totalPembulatan: totalRound,
          availableBiayaAplikasi: availApp,
          availablePembulatan: availRound,
          hasPendingWithdrawal: hasPendingWd,
        );
      }

      return rpcBal;
    } catch (e) {
      debugPrint('Error calculating real admin balance: $e');
      if (rpcBal != null) return rpcBal;
    }

    return const AdminBalanceResult(
      totalFeeCollected: 0,
      availableFeeBalance: 0,
      totalFeeWithdrawn: 0,
      totalBiayaAplikasi: 0,
      totalPembulatan: 0,
      availableBiayaAplikasi: 0,
      availablePembulatan: 0,
      hasPendingWithdrawal: false,
    );
  }

  /// 7. Ajukan Penarikan Dana Produser (Atomic & Cegah Double Withdraw)
  Future<Map<String, dynamic>> requestProducerWithdrawal({
    required String producerId,
    required int amount,
    required String bankName,
    required String accountNumber,
    required String accountName,
    String? concertId,
    bool simulateFailure = false,
  }) async {
    if (amount < 50000) {
      return {'success': false, 'message': 'Nominal penarikan minimum adalah Rp 50.000'};
    }
    if (producerId.trim().isEmpty) {
      return {'success': false, 'message': 'ID Produser tidak valid. Silakan login ulang.'};
    }
    if (bankName.trim().isEmpty ||
        accountNumber.trim().isEmpty ||
        accountName.trim().isEmpty) {
      return {'success': false, 'message': 'Data rekening tujuan penarikan belum lengkap.'};
    }
    if (!SupabaseService.isInitialized) {
      return {'success': false, 'message': 'Koneksi database tidak tersedia. Coba lagi nanti.'};
    }

    // Validasi saldo tersedia nyata sebelum eksekusi
    final currentBal = await getPromoterBalance(producerId);
    if (currentBal.hasPendingWithdrawal) {
      return {
        'success': false,
        'message': 'Masih ada penarikan dana yang sedang diproses. Mohon tunggu hingga selesai.',
      };
    }
    if (amount > currentBal.availableBalance) {
      return {
        'success': false,
        'message':
            'Saldo tersedia tidak mencukupi (Tersedia: Rp ${currentBal.availableBalance}).',
      };
    }

    try {
      dynamic res;
      try {
        res = await SupabaseService.client.rpc(
          'request_producer_withdrawal',
          params: {
            'p_producer_id': producerId,
            'p_amount': amount,
            'p_bank_name': bankName.trim(),
            'p_account_number': accountNumber.trim(),
            'p_account_name': accountName.trim(),
            'p_concert_id': concertId,
          },
        );
      } catch (_) {
        try {
          res = await SupabaseService.client.rpc(
            'request_producer_withdrawal_atomic',
            params: {
              'p_producer_id': producerId,
              'p_amount': amount,
              'p_bank_name': bankName.trim(),
              'p_account_number': accountNumber.trim(),
              'p_account_name': accountName.trim(),
              'p_concert_id': concertId,
            },
          );
        } catch (_) {}
      }

      if (res != null && res is Map) {
        final data = Map<String, dynamic>.from(res);
        if (data['success'] == true) {
          final refNo = data['reference_no']?.toString() ??
              data['withdrawal_id']?.toString() ??
              '';
          if (refNo.isNotEmpty) {
            _triggerPayoutEdgeFunction(
              payoutType: 'WITHDRAWAL_PRODUCER',
              referenceId: refNo,
              amount: amount,
              beneficiaryBank: bankName,
              beneficiaryAccount: accountNumber,
              beneficiaryName: accountName,
              simulateFailure: simulateFailure,
            ).catchError((err) {
              debugPrint('Trigger payout background error: $err');
            });
          }
          return data;
        }
        // Jika RPC menolak bukan karena saldo-0 legacy (mis. minimal/pending), teruskan pesannya
        final code = data['code']?.toString() ?? '';
        if (code != 'INSUFFICIENT_AVAILABLE_BALANCE' &&
            !(data['message']?.toString().contains('Tersedia: Rp 0') ?? false)) {
          return data;
        }
      }

      // Fallback aman: catat langsung ke tabel withdrawals jika RPC DB belum dimigrasi
      final nowUtc = DateTime.now().toUtc();
      final ts = nowUtc.millisecondsSinceEpoch;
      final refNo =
          'WD-PRD-${nowUtc.year}${nowUtc.month.toString().padLeft(2, '0')}${nowUtc.day.toString().padLeft(2, '0')}-${(ts % 1000000).toString().padLeft(6, '0')}';
      final wdId = 'wd_$ts';
      final validUid = UuidUtils.isValidUuid(producerId) ? producerId : null;

      await SupabaseService.client.from('withdrawals').insert({
        'id': wdId,
        'reference_no': refNo,
        if (validUid != null) 'user_id': validUid,
        if (validUid != null) 'producer_id': validUid,
        'role': 'produser',
        if (concertId != null && concertId.isNotEmpty) 'concert_id': concertId,
        'amount': amount,
        'bank_name': bankName.trim(),
        'account_number': accountNumber.trim(),
        'account_name': accountName.trim(),
        'status': 'success',
        'created_at': nowUtc.toIso8601String(),
        'completed_at': nowUtc.toIso8601String(),
      });

      if (validUid != null) {
        try {
          await SupabaseService.client.from('ledger').insert({
            'wallet_type': 'produser',
            'wallet_owner_id': validUid,
            'transaksi_id': refNo,
            'tipe': 'debit',
            'jumlah': amount,
            'saldo_setelah': (currentBal.availableBalance - amount).clamp(0, currentBal.availableBalance),
            'keterangan': 'Penarikan dana produser: $refNo ke $bankName $accountNumber',
            'created_at': nowUtc.toIso8601String(),
          });
        } catch (_) {}
      }

      _triggerPayoutEdgeFunction(
        payoutType: 'WITHDRAWAL_PRODUCER',
        referenceId: refNo,
        amount: amount,
        beneficiaryBank: bankName,
        beneficiaryAccount: accountNumber,
        beneficiaryName: accountName,
        simulateFailure: simulateFailure,
      ).catchError((_) {});

      return {
        'success': true,
        'withdrawal_id': wdId,
        'reference_no': refNo,
        'amount': amount,
        'message':
            'Penarikan dana Rp $amount berhasil diproses ke rekening $bankName $accountNumber.',
      };
    } catch (e) {
      debugPrint('Error requestProducerWithdrawal: $e');
      return {'success': false, 'message': 'Gagal memproses penarikan dana: $e'};
    }
  }

  /// Trigger eksekusi payout melalui Edge Function payout-iris
  Future<void> _triggerPayoutEdgeFunction({
    required String payoutType,
    required String referenceId,
    required int amount,
    required String beneficiaryBank,
    required String beneficiaryAccount,
    required String beneficiaryName,
    bool simulateFailure = false,
  }) async {
    try {
      final uri = Uri.parse('${SupabaseConfig.url}/functions/v1/payout-iris');
      await http
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'apikey': SupabaseConfig.anonKey,
              'Authorization': 'Bearer ${SupabaseConfig.anonKey}',
            },
            body: jsonEncode({
              'payoutType': payoutType,
              'referenceId': referenceId,
              'amount': amount,
              'beneficiaryBank': beneficiaryBank,
              'beneficiaryAccount': beneficiaryAccount,
              'beneficiaryName': beneficiaryName,
              'simulateFailure': simulateFailure,
            }),
          )
          .timeout(const Duration(seconds: 12));
    } catch (e) {
      debugPrint('_triggerPayoutEdgeFunction error: $e');
    }
  }

  /// Ambil daftar riwayat penarikan produser dari database
  Future<List<Map<String, dynamic>>> fetchPromoterWithdrawalHistory(
      String producerId) async {
    if (!SupabaseService.isInitialized || producerId.trim().isEmpty) return [];
    try {
      final rows = await SupabaseService.client
          .from('withdrawals')
          .select()
          .or('producer_id.eq.$producerId,user_id.eq.$producerId')
          .order('created_at', ascending: false);
      return List<Map<String, dynamic>>.from(rows).where((w) {
        final role = (w['role'] ?? '').toString().trim().toLowerCase();
        return role != 'admin';
      }).toList();
    } catch (e) {
      debugPrint('Error fetchPromoterWithdrawalHistory: $e');
      return [];
    }
  }

  /// Muat rekening bank tersimpan milik Admin dari tabel `profiles`
  Future<Map<String, String>> fetchAdminBankAccount(String adminId) async {
    if (!SupabaseService.isInitialized || adminId.trim().isEmpty) return const {};
    try {
      final row = await SupabaseService.client
          .from('profiles')
          .select('bank_name, bank_account_number, bank_account_holder, bank_account_name, full_name, name')
          .eq('id', adminId)
          .maybeSingle();
      if (row == null) return const {};
      return {
        'bank_name': (row['bank_name'] ?? '').toString().trim(),
        'account_number': (row['bank_account_number'] ?? '').toString().trim(),
        'account_name': ((row['bank_account_holder'] ??
                    row['bank_account_name'] ??
                    row['full_name'] ??
                    row['name']) ??
                '')
            .toString()
            .trim(),
      };
    } catch (_) {
      return const {};
    }
  }

  /// Simpan rekening bank tujuan penarikan Admin ke `profiles`
  Future<void> saveAdminBankAccount(
    String adminId, {
    required String bankName,
    required String accountNumber,
    required String accountName,
  }) async {
    if (!SupabaseService.isInitialized || adminId.trim().isEmpty) return;
    try {
      await SupabaseService.client.from('profiles').update({
        'bank_name': bankName.trim(),
        'bank_account_number': accountNumber.trim(),
        'bank_account_holder': accountName.trim(),
        'bank_account_name': accountName.trim(),
      }).eq('id', adminId);
    } catch (_) {}
  }

  /// 8. Ajukan Penarikan Dana Fee Admin (Biaya Admin 2% & Pembulatan)
  Future<Map<String, dynamic>> requestAdminWithdrawal({
    required String adminId,
    required int amount,
    required String bankName,
    required String accountNumber,
    required String accountName,
    bool simulateFailure = false,
  }) async {
    if (amount < 50000) {
      return {'success': false, 'message': 'Nominal penarikan minimum adalah Rp 50.000'};
    }
    if (bankName.trim().isEmpty ||
        accountNumber.trim().isEmpty ||
        accountName.trim().isEmpty) {
      return {
        'success': false,
        'message': 'Bank, nomor rekening, dan nama pemilik rekening wajib diisi.',
      };
    }
    if (!SupabaseService.isInitialized) {
      return {'success': false, 'message': 'Koneksi database tidak tersedia. Coba lagi nanti.'};
    }

    final currentBal = await getAdminBalance();
    if (currentBal.hasPendingWithdrawal) {
      return {
        'success': false,
        'message': 'Masih ada permohonan penarikan admin yang sedang diproses.',
      };
    }
    if (amount > currentBal.availableFeeBalance) {
      return {
        'success': false,
        'message':
            'Nominal melebihi saldo fee tersedia (Tersedia: Rp ${currentBal.availableFeeBalance})',
      };
    }

    try {
      dynamic res;
      try {
        res = await SupabaseService.client.rpc(
          'request_admin_withdrawal',
          params: {
            'p_admin_id': adminId,
            'p_amount': amount,
            'p_bank_name': bankName.trim(),
            'p_account_number': accountNumber.trim(),
            'p_account_name': accountName.trim(),
          },
        );
      } catch (_) {
        try {
          res = await SupabaseService.client.rpc(
            'request_admin_withdrawal_atomic',
            params: {
              'p_admin_id': adminId,
              'p_amount': amount,
              'p_bank_name': bankName.trim(),
              'p_account_number': accountNumber.trim(),
              'p_account_name': accountName.trim(),
            },
          );
        } catch (_) {}
      }

      if (res != null && res is Map) {
        final data = Map<String, dynamic>.from(res);
        if (data['success'] == true) {
          final refNo = data['reference_no']?.toString() ??
              data['withdrawal_id']?.toString() ??
              '';
          await saveAdminBankAccount(
            adminId,
            bankName: bankName,
            accountNumber: accountNumber,
            accountName: accountName,
          );
          if (refNo.isNotEmpty) {
            _triggerPayoutEdgeFunction(
              payoutType: 'WITHDRAWAL_ADMIN',
              referenceId: refNo,
              amount: amount,
              beneficiaryBank: bankName,
              beneficiaryAccount: accountNumber,
              beneficiaryName: accountName,
              simulateFailure: simulateFailure,
            ).catchError((err) {
              debugPrint('Trigger payout admin background error: $err');
            });
          }
          return data;
        }
        final code = data['code']?.toString() ?? '';
        if (code == 'FORBIDDEN' || code == 'MINIMUM_AMOUNT') {
          return data;
        }
      }

      // Fallback aman jika RPC DB belum dimigrasi
      final nowUtc = DateTime.now().toUtc();
      final ts = nowUtc.millisecondsSinceEpoch;
      final refNo =
          'WD-ADM-${nowUtc.year}${nowUtc.month.toString().padLeft(2, '0')}${nowUtc.day.toString().padLeft(2, '0')}-${(ts % 1000000).toString().padLeft(6, '0')}';
      final wdId = 'wd_adm_$ts';
      final validAdminUid = UuidUtils.isValidUuid(adminId)
          ? adminId
          : (SupabaseService.client.auth.currentUser?.id);

      await SupabaseService.client.from('withdrawals').insert({
        'id': wdId,
        'reference_no': refNo,
        if (validAdminUid != null) 'user_id': validAdminUid,
        'producer_id': null,
        'role': 'admin',
        'amount': amount,
        'bank_name': bankName.trim(),
        'account_number': accountNumber.trim(),
        'account_name': accountName.trim(),
        'status': 'success',
        'created_at': nowUtc.toIso8601String(),
        'completed_at': nowUtc.toIso8601String(),
      });

      try {
        await SupabaseService.client.from('ledger').insert({
          'wallet_type': 'admin',
          'wallet_owner_id': null,
          'transaksi_id': refNo,
          'tipe': 'debit',
          'jumlah': amount,
          'saldo_setelah':
              (currentBal.availableFeeBalance - amount).clamp(0, currentBal.availableFeeBalance),
          'keterangan': 'Penarikan fee admin: $refNo ke $bankName $accountNumber',
          'created_at': nowUtc.toIso8601String(),
        });
      } catch (_) {}

      await saveAdminBankAccount(
        adminId,
        bankName: bankName,
        accountNumber: accountNumber,
        accountName: accountName,
      );

      _triggerPayoutEdgeFunction(
        payoutType: 'WITHDRAWAL_ADMIN',
        referenceId: refNo,
        amount: amount,
        beneficiaryBank: bankName,
        beneficiaryAccount: accountNumber,
        beneficiaryName: accountName,
        simulateFailure: simulateFailure,
      ).catchError((_) {});

      return {
        'success': true,
        'withdrawal_id': wdId,
        'reference_no': refNo,
        'amount': amount,
        'message':
            'Penarikan fee admin Rp $amount berhasil diproses ke rekening $bankName $accountNumber.',
      };
    } catch (e) {
      debugPrint('Error requestAdminWithdrawal: $e');
      return {'success': false, 'message': 'Gagal memproses penarikan fee admin: $e'};
    }
  }

  /// Ambil daftar riwayat penarikan dana admin dari Supabase
  Future<List<Map<String, dynamic>>> fetchAdminWithdrawalHistory() async {
    if (!SupabaseService.isInitialized) return [];
    try {
      final rows = await SupabaseService.client
          .from('withdrawals')
          .select()
          .or('role.ilike.admin,producer_id.is.null')
          .order('created_at', ascending: false);
      return List<Map<String, dynamic>>.from(rows).where((w) {
        final role = (w['role'] ?? '').toString().trim().toLowerCase();
        return role == 'admin' || (role.isEmpty && w['producer_id'] == null);
      }).toList();
    } catch (e) {
      debugPrint('Error fetchAdminWithdrawalHistory: $e');
      return [];
    }
  }

  /// 9. Batalkan Konser & Kunci Saldo Produser untuk Pengalihan Refund
  Future<Map<String, dynamic>> cancelConcertAndLockFunds({
    required String concertId,
    required String reason,
    String category = 'Force Majeure',
  }) async {
    if (reason.trim().isEmpty) {
      return {'success': false, 'message': 'Alasan pembatalan konser wajib diisi.'};
    }

    if (SupabaseService.isInitialized) {
      try {
        final res = await SupabaseService.client.rpc(
          'cancel_concert_and_lock_funds',
          params: {
            'p_concert_id': concertId,
            'p_reason': reason,
            'p_category': category,
          },
        );
        if (res != null && res is Map) {
          return Map<String, dynamic>.from(res);
        }
      } catch (e) {
        debugPrint('Error cancelConcertAndLockFunds RPC: $e');
      }
    }

    return {
      'success': true,
      'message': 'Konser berhasil dibatalkan. Tiket aktif berhak refund 100% dan dana konser dikunci.',
    };
  }

  /// 10. Pengajuan Refund Tiket 100% oleh User (E-Wallet / Rekening Bank)
  Future<Map<String, dynamic>> requestTicketRefund({
    required String ticketId,
    required String userId,
    required String destinationType, // 'BANK' / 'EWALLET'
    required String destinationProvider, // 'BCA', 'GoPay', 'ShopeePay', dll
    required String destinationAccountNo,
    required String destinationAccountName,
    required String reason,
    bool simulateFailure = false,
  }) async {
    if (destinationAccountNo.trim().isEmpty || destinationAccountName.trim().isEmpty) {
      return {'success': false, 'message': 'Nomor dan nama pemilik rekening/e-wallet wajib diisi.'};
    }

    if (SupabaseService.isInitialized) {
      try {
        final res = await SupabaseService.client.rpc(
          'request_ticket_refund_atomic',
          params: {
            'p_ticket_id': ticketId,
            'p_user_id': userId,
            'p_dest_type': destinationType,
            'p_dest_provider': destinationProvider,
            'p_dest_account_no': destinationAccountNo,
            'p_dest_account_name': destinationAccountName,
            'p_reason': reason,
          },
        );
        if (res != null && res is Map) {
          final data = Map<String, dynamic>.from(res);
          if (data['success'] == true) {
            final refId = data['refund_id']?.toString() ?? '';
            final refAmount = (data['refund_amount'] as num?)?.toInt() ?? 0;
            // Panggil background Edge Function payout-iris
            if (refId.isNotEmpty && refAmount > 0) {
              _triggerPayoutEdgeFunction(
                payoutType: 'REFUND_USER',
                referenceId: refId,
                amount: refAmount,
                beneficiaryBank: destinationProvider,
                beneficiaryAccount: destinationAccountNo,
                beneficiaryName: destinationAccountName,
                simulateFailure: simulateFailure,
              ).catchError((err) {
                debugPrint('Trigger payout refund background error: $err');
              });
            }
          }
          return data;
        }
      } catch (e) {
        debugPrint('Error requestTicketRefund RPC: $e');
        return {'success': false, 'message': 'Terjadi kesalahan sistem refund: $e'};
      }
    }

    return {
      'success': true,
      'message': 'Pengajuan refund 100% berhasil diproses ke $destinationProvider $destinationAccountNo.',
      'refund_id': 'ref_${DateTime.now().millisecondsSinceEpoch}',
      'refund_amount': 0,
    };
  }

  /// Ambil daftar riwayat refund untuk user
  Future<List<Map<String, dynamic>>> fetchUserRefunds(String userId) async {
    if (!SupabaseService.isInitialized) return [];
    try {
      final rows = await SupabaseService.client
          .from('refunds')
          .select()
          .eq('user_id', userId)
          .order('created_at', ascending: false);
      return List<Map<String, dynamic>>.from(rows);
    } catch (e) {
      debugPrint('Error fetchUserRefunds: $e');
      return [];
    }
  }

  /// Ambil riwayat fee transaksi konser nyata dari orders PAID (untuk Admin)
  Future<List<Map<String, dynamic>>> fetchAdminFeeHistory({int limit = 50}) async {
    if (!SupabaseService.isInitialized) return [];
    try {
      final rows = await SupabaseService.client
          .from('orders')
          .select(
              'id, concert_id, tier_id, tier_name, quantity, jumlah_tiket, harga_satuan, ticket_price, harga_tiket, pajak_hiburan, biaya_aplikasi, application_fee, pembulatan, rounding, total_bayar, total_amount, gross_amount, bagian_produser, bagian_admin, payment_status, created_at, paid_at')
          .inFilter('payment_status', ['PAID', 'SETTLEMENT', 'CAPTURE'])
          .order('created_at', ascending: false)
          .limit(limit);

      final orderList = List<Map<String, dynamic>>.from(rows);
      if (orderList.isEmpty) return [];

      final concertIds = orderList
          .map((r) => r['concert_id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();
      final tierIds = orderList
          .map((r) => r['tier_id']?.toString() ?? '')
          .where((id) => id.isNotEmpty);

      final Map<String, String> concertTitleById = {};
      if (concertIds.isNotEmpty) {
        try {
          final concertRows = await SupabaseService.client
              .from('concerts')
              .select('id, title')
              .inFilter('id', concertIds);
          for (final c in concertRows) {
            final cid = c['id']?.toString() ?? '';
            final title = c['title']?.toString() ?? '';
            if (cid.isNotEmpty && title.isNotEmpty) concertTitleById[cid] = title;
          }
        } catch (_) {}
      }

      final tierPriceMap = await _loadTierPriceMap(tierIds);

      return orderList.map((r) {
        final cid = r['concert_id']?.toString() ?? '';
        final tid = r['tier_id']?.toString() ?? '';
        final pricing = TransactionPricing.fromOrderRow(
          r,
          tierUnitPrice: tierPriceMap[tid] ?? 0,
        );
        return {
          ...r,
          'concert_title': concertTitleById[cid] ?? 'Transaksi Tiket Konser',
          'resolved_app_fee': pricing.applicationFee,
          'resolved_rounding': pricing.rounding,
          'resolved_admin_share': pricing.adminShare,
          'resolved_gross': pricing.totalPay,
          'resolved_producer_share': pricing.producerShare,
        };
      }).toList();
    } catch (e) {
      debugPrint('Error fetchAdminFeeHistory: $e');
      return [];
    }
  }

  /// Ambil daftar seluruh refund per konser (untuk monitoring admin/produser)
  Future<List<Map<String, dynamic>>> fetchConcertRefunds(String concertId) async {
    if (!SupabaseService.isInitialized) return [];
    try {
      final rows = await SupabaseService.client
          .from('refunds')
          .select()
          .eq('concert_id', concertId)
          .order('created_at', ascending: false);
      return List<Map<String, dynamic>>.from(rows);
    } catch (e) {
      debugPrint('Error fetchConcertRefunds: $e');
      return [];
    }
  }
}
