import 'package:flutter/material.dart';

enum ConcertStatus { semua, draft, menunggu, disetujui, ditolak }

extension ConcertStatusExt on ConcertStatus {
  String get label {
    switch (this) {
      case ConcertStatus.semua:
        return 'Semua';
      case ConcertStatus.draft:
        return 'Draft';
      case ConcertStatus.menunggu:
        return 'Menunggu';
      case ConcertStatus.disetujui:
        return 'Disetujui';
      case ConcertStatus.ditolak:
        return 'Ditolak';
    }
  }

  String get badgeText {
    switch (this) {
      case ConcertStatus.draft:
        return 'DRAFT';
      case ConcertStatus.menunggu:
        return 'MENUNGGU';
      case ConcertStatus.disetujui:
        return 'DISETUJUI';
      case ConcertStatus.ditolak:
        return 'DITOLAK';
      case ConcertStatus.semua:
        return 'SEMUA';
    }
  }

  Color get badgeBgColor {
    switch (this) {
      case ConcertStatus.disetujui:
        return const Color(0xFFE8FDF0); // Mint green
      case ConcertStatus.menunggu:
        return const Color(0xFFFEF3F2); // Soft amber/peach or warm light yellow
      case ConcertStatus.draft:
        return const Color(0xFFF2F4F7); // Soft light grey
      case ConcertStatus.ditolak:
        return const Color(0xFFFEE4E2); // Light red
      case ConcertStatus.semua:
        return const Color(0xFFF2F4F7);
    }
  }

  Color get badgeTextColor {
    switch (this) {
      case ConcertStatus.disetujui:
        return const Color(0xFF039855); // Emerald green
      case ConcertStatus.menunggu:
        return const Color(0xFFD97706); // Amber orange
      case ConcertStatus.draft:
        return const Color(0xFF344054); // Slate grey
      case ConcertStatus.ditolak:
        return const Color(0xFFD92D20); // Red
      case ConcertStatus.semua:
        return const Color(0xFF344054);
    }
  }
}

class PromoterTicketTier {
  final String id;
  final String name;
  final int price;
  final int quota;
  final int soldCount;
  final int reservedCount;
  final String quotaType; // 'Kursi' | 'Orang' | 'Tiket'
  final Color accentColor;

  const PromoterTicketTier({
    required this.id,
    required this.name,
    required this.price,
    required this.quota,
    this.soldCount = 0,
    this.reservedCount = 0,
    this.quotaType = 'Kursi',
    this.accentColor = const Color(0xFFC2185B),
  });

  int get availableStock =>
      (quota - (soldCount + reservedCount)).clamp(0, quota);

  String get formattedPrice {
    final buffer = StringBuffer('Rp ');
    final str = price.toString();
    for (int i = 0; i < str.length; i++) {
      if (i > 0 && (str.length - i) % 3 == 0) {
        buffer.write('.');
      }
      buffer.write(str[i]);
    }
    return buffer.toString();
  }

  String get formattedQuota => 'Kuota: ${formatNumber(quota)} $quotaType';

  static String formatNumber(int number) {
    final buffer = StringBuffer();
    final str = number.toString();
    for (int i = 0; i < str.length; i++) {
      if (i > 0 && (str.length - i) % 3 == 0) {
        buffer.write('.');
      }
      buffer.write(str[i]);
    }
    return buffer.toString();
  }

  PromoterTicketTier copyWith({
    String? id,
    String? name,
    int? price,
    int? quota,
    int? soldCount,
    int? reservedCount,
    String? quotaType,
    Color? accentColor,
  }) {
    return PromoterTicketTier(
      id: id ?? this.id,
      name: name ?? this.name,
      price: price ?? this.price,
      quota: quota ?? this.quota,
      soldCount: soldCount ?? this.soldCount,
      reservedCount: reservedCount ?? this.reservedCount,
      quotaType: quotaType ?? this.quotaType,
      accentColor: accentColor ?? this.accentColor,
    );
  }

  factory PromoterTicketTier.fromJson(Map<String, dynamic> json) {
    final parsedPrice = json['price'] is int
        ? json['price'] as int
        : int.tryParse(json['price']?.toString() ?? '0') ?? 0;
    final parsedQuota = json['total_quota'] is int
        ? json['total_quota'] as int
        : (json['quota'] is int
            ? json['quota'] as int
            : int.tryParse(json['quota']?.toString() ?? '0') ?? 0);
    final parsedSold = (json['sold_count'] as num?)?.toInt() ?? 0;
    final parsedReserved = (json['reserved_count'] as num?)?.toInt() ?? 0;

    return PromoterTicketTier(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      price: parsedPrice,
      quota: parsedQuota,
      soldCount: parsedSold,
      reservedCount: parsedReserved,
      quotaType: json['quota_type']?.toString() ?? 'Kursi',
      accentColor: json['accent_color'] != null
          ? Color(int.tryParse(json['accent_color'].toString()) ?? 0xFFC2185B)
          : const Color(0xFFC2185B),
    );
  }

  Map<String, dynamic> toJson({String? concertId}) {
    return {
      'id': id,
      if (concertId != null) 'concert_id': concertId,
      'name': name,
      'price': price,
      'total_quota': quota,
      'remaining_quota': availableStock,
      'sold_count': soldCount,
      'reserved_count': reservedCount,
      'quota_type': quotaType,
      'accent_color': accentColor.toARGB32(),
    };
  }
}

enum ConcertCancellationStatus {
  none,
  menungguAdmin, // Menunggu Persetujuan Admin (Image 3 & 4)
  disetujui,     // Pembatalan Disetujui (Image 5)
  ditolak,
}

class PromoterConcertItem {
  final String id;
  final String title;
  final String dateAndVenue;
  final String date;
  final String time;
  final String venueName;
  final String venueAddress;
  final double? venueLatitude;
  final double? venueLongitude;
  final String? venuePlaceId;
  final String description;
  final String posterFileName;
  final String squareLogoFileName;
  final String? posterDataUrl;
  final String? squareLogoDataUrl;
  final List<String> highlights;
  final List<String> highlightNames;
  final List<String> shortMessages;
  final ConcertStatus status;
  final String likesCount;
  final List<PromoterTicketTier> tiers;
  final List<String> gates;
  final Map<String, List<String>> gateCategories;
  final String genre;

  // Cancellation and Refund fields
  final ConcertCancellationStatus cancellationStatus;
  final String cancellationCategory;
  final String cancellationReason;
  final String? cancellationAttachment;
  final String cancellationSubmissionDate;
  final String? cancellationApprovalDate;
  final int ticketsSold;
  final int affectedBuyersCount;
  final int totalRefundAmount;
  final int refundDoneCount;
  final int refundProcessingCount;
  final int refundPendingAccountCount;
  final bool isCompleted;
  final int grossRevenue;
  final String? rejectionReason;
  final DateTime? rejectedAt;

  const PromoterConcertItem({
    required this.id,
    required this.title,
    required this.dateAndVenue,
    required this.date,
    this.time = '19:00 WIB',
    required this.venueName,
    required this.venueAddress,
    this.venueLatitude,
    this.venueLongitude,
    this.venuePlaceId,
    this.description = '',
    this.posterFileName = 'poster_harmoni_final.png',
    this.squareLogoFileName = 'logo_soundwave_square.png',
    this.posterDataUrl,
    this.squareLogoDataUrl,
    this.highlights = const [],
    this.highlightNames = const [],
    this.shortMessages = const [],
    this.status = ConcertStatus.disetujui,
    this.likesCount = '0',
    this.tiers = const [],
    this.gates = const [],
    this.gateCategories = const {},
    this.genre = 'Pop',
    this.cancellationStatus = ConcertCancellationStatus.none,
    this.cancellationCategory = 'Perizinan',
    this.cancellationReason = '',
    this.cancellationAttachment,
    this.cancellationSubmissionDate = '19 Okt 2026, 14:02',
    this.cancellationApprovalDate = '20 Okt 2026, 09:15',
    this.ticketsSold = 0,
    this.affectedBuyersCount = 0,
    this.totalRefundAmount = 0,
    this.refundDoneCount = 0,
    this.refundProcessingCount = 0,
    this.refundPendingAccountCount = 0,
    this.isCompleted = false,
    this.grossRevenue = 0,
    this.rejectionReason,
    this.rejectedAt,
  });

  String get displayPosterSource =>
      (posterDataUrl != null && posterDataUrl!.isNotEmpty)
          ? posterDataUrl!
          : posterFileName;

  String get displayLogoSource =>
      (squareLogoDataUrl != null && squareLogoDataUrl!.isNotEmpty)
          ? squareLogoDataUrl!
          : squareLogoFileName;

  /// Tanggal dan waktu yang bersih tanpa pengulangan pola jam
  String get formattedDateTime {
    var cleanDate = date.trim();
    final timePattern = RegExp(
      r'(\s*[-–—·•|]\s*\d{1,2}[:.]\d{2}(\s*WIB)?)+',
      caseSensitive: false,
    );
    cleanDate = cleanDate.replaceAll(timePattern, '').trim();

    final cleanTime = time.trim().isNotEmpty ? time.trim() : '19:00 WIB';

    if (cleanDate.isNotEmpty) {
      return '$cleanDate · $cleanTime';
    }
    return cleanTime;
  }

  int get numericLikes {
    final cleaned = likesCount.trim().toLowerCase();
    if (cleaned.endsWith('k')) {
      final numPart =
          double.tryParse(cleaned.substring(0, cleaned.length - 1)) ?? 0;
      return (numPart * 1000).round();
    }
    return int.tryParse(cleaned.replaceAll('.', '').replaceAll(',', '')) ?? 0;
  }

  static Map<String, List<String>> _parseGateCategories(dynamic raw) {
    if (raw is Map) {
      return raw.map(
        (key, value) => MapEntry(
          key.toString(),
          (value as List? ?? const [])
              .map((e) => e.toString())
              .where((e) => e.trim().isNotEmpty)
              .toList(),
        ),
      );
    }
    return const {};
  }

  static String formatLikes(int count) {
    if (count < 0) return '0';
    return count.toString();
  }

  int get resolvedGrossRevenue {
    if (grossRevenue > 0) return grossRevenue;
    if (ticketsSold > 0 && tiers.isNotEmpty) {
      return ticketsSold * tiers.first.price;
    }
    return 0;
  }

  int get totalReservedTickets =>
      tiers.fold(0, (sum, item) => sum + item.reservedCount);

  int get totalSoldTickets {
    final tierSold = tiers.fold(0, (sum, item) => sum + item.soldCount);
    return tierSold > ticketsSold ? tierSold : ticketsSold;
  }

  int get remainingTickets {
    if (tiers.isNotEmpty) {
      return tiers.fold(0, (sum, item) => sum + item.availableStock);
    }
    return (totalCapacity - ticketsSold).clamp(0, totalCapacity);
  }

  String get formattedRemainingTickets {
    return '${PromoterTicketTier.formatNumber(remainingTickets)} Tiket';
  }

  String get formattedGrossRevenue {
    return 'Rp${PromoterTicketTier.formatNumber(resolvedGrossRevenue)}';
  }

  bool get isCancellationPending =>
      cancellationStatus == ConcertCancellationStatus.menungguAdmin;

  bool get isCancellationApproved =>
      cancellationStatus == ConcertCancellationStatus.disetujui;

  String get formattedTicketsSold {
    return '${PromoterTicketTier.formatNumber(ticketsSold)} tiket';
  }

  int get resolvedRefundAmount =>
      totalRefundAmount > 0 ? totalRefundAmount : resolvedGrossRevenue;

  int get resolvedAffectedBuyers =>
      affectedBuyersCount > 0 ? affectedBuyersCount : ticketsSold;

  String get formattedTotalRefund {
    final refund = resolvedRefundAmount;
    final buffer = StringBuffer('Rp');
    final str = refund.toString();
    for (int i = 0; i < str.length; i++) {
      if (i > 0 && (str.length - i) % 3 == 0) {
        buffer.write('.');
      }
      buffer.write(str[i]);
    }
    return buffer.toString();
  }

  PromoterConcertItem copyWith({
    String? id,
    String? title,
    String? dateAndVenue,
    String? date,
    String? time,
    String? venueName,
    String? venueAddress,
    double? venueLatitude,
    double? venueLongitude,
    String? venuePlaceId,
    bool clearVenuePlaceId = false,
    String? description,
    String? posterFileName,
    String? squareLogoFileName,
    String? posterDataUrl,
    String? squareLogoDataUrl,
    List<String>? highlights,
    List<String>? highlightNames,
    List<String>? shortMessages,
    ConcertStatus? status,
    String? likesCount,
    List<PromoterTicketTier>? tiers,
    List<String>? gates,
    Map<String, List<String>>? gateCategories,
    String? genre,
    ConcertCancellationStatus? cancellationStatus,
    String? cancellationCategory,
    String? cancellationReason,
    String? cancellationAttachment,
    String? cancellationSubmissionDate,
    String? cancellationApprovalDate,
    int? ticketsSold,
    int? affectedBuyersCount,
    int? totalRefundAmount,
    int? refundDoneCount,
    int? refundProcessingCount,
    int? refundPendingAccountCount,
    bool? isCompleted,
    int? grossRevenue,
    String? rejectionReason,
    DateTime? rejectedAt,
  }) {
    return PromoterConcertItem(
      id: id ?? this.id,
      title: title ?? this.title,
      dateAndVenue: dateAndVenue ?? this.dateAndVenue,
      date: date ?? this.date,
      time: time ?? this.time,
      venueName: venueName ?? this.venueName,
      venueAddress: venueAddress ?? this.venueAddress,
      venueLatitude: venueLatitude ?? this.venueLatitude,
      venueLongitude: venueLongitude ?? this.venueLongitude,
      venuePlaceId:
          clearVenuePlaceId ? null : (venuePlaceId ?? this.venuePlaceId),
      description: description ?? this.description,
      posterFileName: posterFileName ?? this.posterFileName,
      squareLogoFileName: squareLogoFileName ?? this.squareLogoFileName,
      posterDataUrl: posterDataUrl ?? this.posterDataUrl,
      squareLogoDataUrl: squareLogoDataUrl ?? this.squareLogoDataUrl,
      highlights: highlights ?? this.highlights,
      highlightNames: highlightNames ?? this.highlightNames,
      shortMessages: shortMessages ?? this.shortMessages,
      status: status ?? this.status,
      likesCount: likesCount ?? this.likesCount,
      tiers: tiers ?? this.tiers,
      gates: gates ?? this.gates,
      gateCategories: gateCategories ?? this.gateCategories,
      genre: genre ?? this.genre,
      cancellationStatus: cancellationStatus ?? this.cancellationStatus,
      cancellationCategory: cancellationCategory ?? this.cancellationCategory,
      cancellationReason: cancellationReason ?? this.cancellationReason,
      cancellationAttachment:
          cancellationAttachment ?? this.cancellationAttachment,
      cancellationSubmissionDate:
          cancellationSubmissionDate ?? this.cancellationSubmissionDate,
      cancellationApprovalDate:
          cancellationApprovalDate ?? this.cancellationApprovalDate,
      ticketsSold: ticketsSold ?? this.ticketsSold,
      affectedBuyersCount: affectedBuyersCount ?? this.affectedBuyersCount,
      totalRefundAmount: totalRefundAmount ?? this.totalRefundAmount,
      refundDoneCount: refundDoneCount ?? this.refundDoneCount,
      refundProcessingCount:
          refundProcessingCount ?? this.refundProcessingCount,
      refundPendingAccountCount:
          refundPendingAccountCount ?? this.refundPendingAccountCount,
      isCompleted: isCompleted ?? this.isCompleted,
      grossRevenue: grossRevenue ?? this.grossRevenue,
      rejectionReason: rejectionReason ?? this.rejectionReason,
      rejectedAt: rejectedAt ?? this.rejectedAt,
    );
  }

  int get totalCapacity {
    return tiers.fold(0, (sum, item) => sum + item.quota);
  }

  int get estimatedRevenue {
    return tiers.fold(0, (sum, item) => sum + (item.price * item.quota));
  }

  String get formattedTotalCapacity {
    return '${PromoterTicketTier.formatNumber(totalCapacity)} Tiket';
  }

  String get formattedEstimatedRevenue {
    final buffer = StringBuffer('Rp ');
    final str = estimatedRevenue.toString();
    for (int i = 0; i < str.length; i++) {
      if (i > 0 && (str.length - i) % 3 == 0) {
        buffer.write('.');
      }
      buffer.write(str[i]);
    }
    return buffer.toString();
  }

  factory PromoterConcertItem.fromJson(Map<String, dynamic> json) {
    final rawCancelStatus = json['cancellation_status']?.toString().toLowerCase();
    final rawAppStatus = json['approval_status']?.toString().toLowerCase();
    final rawConcertStatus = json['status']?.toString().toLowerCase();

    ConcertCancellationStatus cancellationStatus = ConcertCancellationStatus.none;
    if (rawCancelStatus == 'approved' || rawConcertStatus == 'cancelled') {
      cancellationStatus = ConcertCancellationStatus.disetujui;
    } else if (rawCancelStatus == 'pending' ||
        rawAppStatus == 'pending_cancel' ||
        rawConcertStatus == 'cancellation_pending') {
      cancellationStatus = ConcertCancellationStatus.menungguAdmin;
    } else if (rawCancelStatus == 'rejected') {
      cancellationStatus = ConcertCancellationStatus.ditolak;
    }

    ConcertStatus resolvedStatus;
    if (cancellationStatus == ConcertCancellationStatus.disetujui ||
        rawConcertStatus == 'cancelled' ||
        rawConcertStatus == 'rejected' ||
        rawConcertStatus == 'ditolak' ||
        rawAppStatus == 'rejected' ||
        rawAppStatus == 'ditolak') {
      resolvedStatus = ConcertStatus.ditolak;
    } else if (cancellationStatus == ConcertCancellationStatus.menungguAdmin ||
        rawConcertStatus == 'cancellation_pending' ||
        rawAppStatus == 'pending_cancel' ||
        rawConcertStatus == 'pending' ||
        rawAppStatus == 'pending' ||
        rawAppStatus == 'pending_create') {
      resolvedStatus = ConcertStatus.menunggu;
    } else if (rawConcertStatus == 'published' ||
        rawConcertStatus == 'approved' ||
        rawConcertStatus == 'disetujui' ||
        rawAppStatus == 'approved') {
      resolvedStatus = ConcertStatus.disetujui;
    } else if (rawConcertStatus == 'draft') {
      resolvedStatus = ConcertStatus.draft;
    } else {
      resolvedStatus = ConcertStatus.draft;
    }

    final rawTiers = json['ticket_tiers'] as List<dynamic>?;
    final tiersList = rawTiers
            ?.map((e) => PromoterTicketTier.fromJson(e as Map<String, dynamic>))
            .toList() ??
        [];

    final rawDate = json['date']?.toString() ?? json['date_time']?.toString() ?? '';
    final timeStr = json['time']?.toString() ?? '19:00 WIB';
    final cleanDate = rawDate
        .replaceAll(
          RegExp(r'(\s*[-–—·•|]\s*\d{1,2}[:.]\d{2}(\s*WIB)?)+',
              caseSensitive: false),
          '',
        )
        .trim();
    final resolvedDate = cleanDate.isNotEmpty ? cleanDate : rawDate;

    return PromoterConcertItem(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      dateAndVenue: json['subtitle']?.toString() ??
          '$resolvedDate · ${json['venue'] ?? ''}',
      date: resolvedDate,
      time: timeStr,
      venueName: json['venue']?.toString() ?? '',
      venueAddress: json['venue_address']?.toString() ??
          (json['venue']?.toString() ?? ''),
      venueLatitude: (json['venue_latitude'] as num?)?.toDouble(),
      venueLongitude: (json['venue_longitude'] as num?)?.toDouble(),
      venuePlaceId: json['venue_place_id']?.toString(),
      description: json['description']?.toString() ?? '',
      posterFileName: json['banner_image_url']?.toString() ??
          json['banner_url']?.toString() ??
          'poster_soundwave.png',
      squareLogoFileName: json['logo_image_url']?.toString() ??
          json['logo_url']?.toString() ??
          'logo_soundwave_square.png',
      posterDataUrl: json['poster_data_url']?.toString() ??
          (json['banner_image_url']?.toString().startsWith('data:image/') == true
              ? json['banner_image_url']?.toString()
              : null),
      squareLogoDataUrl: json['square_logo_data_url']?.toString() ??
          (json['logo_image_url']?.toString().startsWith('data:image/') == true
              ? json['logo_image_url']?.toString()
              : null),
      highlights: (json['highlights'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      highlightNames: (json['highlight_names'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      shortMessages: (json['short_messages'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          (json['shortMessages'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      status: resolvedStatus,
      cancellationStatus: cancellationStatus,
      cancellationCategory: json['cancellation_category']?.toString() ?? 'Perizinan',
      cancellationReason: json['cancellation_reason']?.toString() ?? '',
      cancellationAttachment: json['cancellation_attachment']?.toString(),
      cancellationSubmissionDate: json['cancellation_date']?.toString() ??
          (json['cancelled_at'] != null ? json['cancelled_at'].toString().split('T').first : '19 Okt 2026, 14:02'),
      cancellationApprovalDate: json['cancellation_approval_date']?.toString() ?? '20 Okt 2026, 09:15',
      likesCount: json['likes_count']?.toString() ?? '0',
      tiers: tiersList,
      genre: json['category']?.toString() ??
          json['genre']?.toString() ??
          'Pop',
      gates: (json['gates'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .where((e) => e.trim().isNotEmpty)
              .toList() ??
          const [],
      gateCategories: _parseGateCategories(json['gate_categories']),
      ticketsSold: (json['tickets_sold'] as num?)?.toInt() ?? 0,
      isCompleted: (json['is_completed'] as bool?) ?? false,
      grossRevenue: (json['gross_revenue'] as num?)?.toInt() ?? 0,
      rejectionReason: json['rejection_reason']?.toString(),
      rejectedAt: json['rejected_at'] != null
          ? DateTime.tryParse(json['rejected_at'].toString())
          : null,
    );
  }

  Map<String, dynamic> toJson({String? promoterId}) {
    final map = toSupabaseMap(promoterId: promoterId);
    map['ticket_tiers'] = tiers.map((t) => t.toJson(concertId: id)).toList();
    return map;
  }

  /// Payload siap-simpan ke tabel `public.concerts` (tanpa relasi `ticket_tiers`).
  Map<String, dynamic> toSupabaseMap({
    String? promoterId,
    String? producerName,
    String? producerAvatarUrl,
  }) {
    String statusString;
    switch (status) {
      case ConcertStatus.disetujui:
        statusString = 'published';
        break;
      case ConcertStatus.menunggu:
        statusString = 'pending';
        break;
      case ConcertStatus.ditolak:
        statusString = 'rejected';
        break;
      case ConcertStatus.draft:
      case ConcertStatus.semua:
        statusString = 'draft';
        break;
    }

    final bool isValidUuid = promoterId != null &&
        RegExp(
          r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
        ).hasMatch(promoterId);

    final bannerValue = (posterDataUrl != null && posterDataUrl!.isNotEmpty)
        ? posterDataUrl!
        : posterFileName;
    final logoValue =
        (squareLogoDataUrl != null && squareLogoDataUrl!.isNotEmpty)
            ? squareLogoDataUrl!
            : squareLogoFileName;

    return {
      'id': id,
      if (isValidUuid) 'producer_id': promoterId,
      if (producerName != null && producerName.trim().isNotEmpty)
        'producer_name': producerName.trim(),
      if (producerAvatarUrl != null && producerAvatarUrl.trim().isNotEmpty)
        'producer_avatar_url': producerAvatarUrl.trim(),
      'title': title,
      'subtitle': dateAndVenue,
      'category': genre.trim().isEmpty ? 'Pop' : genre.trim(),
      'gate_categories': gateCategories,
      'date': date,
      'time': time,
      'venue': venueName,
      'venue_address': venueAddress,
      if (venueLatitude != null) 'venue_latitude': venueLatitude,
      if (venueLongitude != null) 'venue_longitude': venueLongitude,
      if (venuePlaceId != null && venuePlaceId!.isNotEmpty)
        'venue_place_id': venuePlaceId,
      'description': description,
      'banner_image_url': bannerValue,
      'logo_image_url': logoValue,
      if (logoValue.isNotEmpty && !logoValue.startsWith('data:image/'))
        'square_logo_url': logoValue,
      'highlights': highlights,
      'highlight_names': highlightNames,
      'short_messages': shortMessages,
      'status': statusString,
      'total_capacity': totalCapacity,
      'price': tiers.isNotEmpty
          ? tiers.map((t) => t.price).reduce((a, b) => a < b ? a : b)
          : 0,
      'likes_count': numericLikes,
      'tickets_sold': ticketsSold,
      'gates': gates,
      'is_completed': isCompleted,
      'gross_revenue': resolvedGrossRevenue,
      if (rejectionReason != null) 'rejection_reason': rejectionReason,
      if (rejectedAt != null) 'rejected_at': rejectedAt!.toIso8601String(),
    };
  }
}

class PromoterVenueLocation {
  final String name;
  final String address;
  final String city;
  final double latitude;
  final double longitude;
  final String? placeId;

  const PromoterVenueLocation({
    required this.name,
    required this.address,
    required this.city,
    required this.latitude,
    required this.longitude,
    this.placeId,
  });
}

class PromoterTransactionItem {
  final String id;
  final String title;
  final String date;
  final String amount;
  final bool isIncome;

  const PromoterTransactionItem({
    required this.id,
    required this.title,
    required this.date,
    required this.amount,
    required this.isIncome,
  });
}

enum WithdrawalStatus { berhasil, menunggu, ditolak }

extension WithdrawalStatusExt on WithdrawalStatus {
  String get label {
    switch (this) {
      case WithdrawalStatus.berhasil:
        return 'BERHASIL';
      case WithdrawalStatus.menunggu:
        return 'MENUNGGU';
      case WithdrawalStatus.ditolak:
        return 'DITOLAK';
    }
  }

  Color get bgColor {
    switch (this) {
      case WithdrawalStatus.berhasil:
        return const Color(0xFFE8FDF0); // Soft green
      case WithdrawalStatus.menunggu:
        return const Color(0xFFFFFBEB); // Soft yellow
      case WithdrawalStatus.ditolak:
        return const Color(0xFFFEE4E2); // Soft red
    }
  }

  Color get textColor {
    switch (this) {
      case WithdrawalStatus.berhasil:
        return const Color(0xFF039855); // Green
      case WithdrawalStatus.menunggu:
        return const Color(0xFFD97706); // Amber
      case WithdrawalStatus.ditolak:
        return const Color(0xFFD92D20); // Red
    }
  }
}

class PromoterWithdrawalRecord {
  final String id;
  final String dateTimeStr;
  final int amount;
  final String bankAccount;
  final WithdrawalStatus status;
  final String refId;
  final String? rejectionReason;

  const PromoterWithdrawalRecord({
    required this.id,
    required this.dateTimeStr,
    required this.amount,
    required this.bankAccount,
    required this.status,
    required this.refId,
    this.rejectionReason,
  });

  String get formattedAmount => 'Rp${PromoterTicketTier.formatNumber(amount)}';
}

class PromoterTierRevenueBreakdown {
  final String tierName;
  final int ticketsSold;
  final int baseRevenue;
  final int taxAmount;
  final int producerRevenue;

  const PromoterTierRevenueBreakdown({
    required this.tierName,
    required this.ticketsSold,
    required this.baseRevenue,
    required this.taxAmount,
    required this.producerRevenue,
  });

  String get formattedProducerRevenue =>
      'Rp${PromoterTicketTier.formatNumber(producerRevenue)}';
}

class PromoterConcertFinanceSummary {
  final String id;
  final String concertTitle;
  final int ticketsSold;
  final int totalCapacity;
  final int grossAmount;
  final double systemFeePercent;
  final int systemFeeAmount;
  final int netAmount;

  // Rincian nyata per kategori tiket dan status pencairan
  final List<PromoterTierRevenueBreakdown> tierBreakdowns;
  final String payoutStatus;
  final String transferDestination;
  final String transferDate;
  final String payoutTransactionId;

  const PromoterConcertFinanceSummary({
    required this.id,
    required this.concertTitle,
    required this.ticketsSold,
    required this.totalCapacity,
    required this.grossAmount,
    this.systemFeePercent = 2.0,
    required this.systemFeeAmount,
    required this.netAmount,
    this.tierBreakdowns = const [],
    this.payoutStatus = 'Tersedia untuk Ditarik',
    this.transferDestination = 'Belum diatur',
    this.transferDate = '-',
    this.payoutTransactionId = '-',
  });

  String get formattedTicketsRatio =>
      '${PromoterTicketTier.formatNumber(ticketsSold)} / ${PromoterTicketTier.formatNumber(totalCapacity)}';
  String get formattedGross =>
      'Rp${PromoterTicketTier.formatNumber(grossAmount)}';
  String get formattedSystemFee =>
      '-Rp${PromoterTicketTier.formatNumber(systemFeeAmount)}';
  String get formattedNet => 'Rp${PromoterTicketTier.formatNumber(netAmount)}';
}
