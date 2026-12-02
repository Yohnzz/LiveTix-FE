import 'package:flutter/material.dart';
import '../../models/approval_models.dart';
import '../../services/admin_service.dart';
import 'admin_result_screen.dart';
import 'admin_review_concert_screen.dart';
import 'widgets/admin_theme.dart';
import 'widgets/admin_widgets.dart';

class AdminConcertDetailScreen extends StatelessWidget {
  final String concertId;

  const AdminConcertDetailScreen({super.key, required this.concertId});

  Future<void> _approve(
      BuildContext context, ConcertSubmissionModel item) async {
    final blockedReason =
        AdminService().concertApprovalBlockedReason(item.id);
    if (blockedReason != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(blockedReason)),
      );
      return;
    }

    final isEdit = item.isEditRequest;
    final confirmed = await showApproveConfirm(
      context,
      title: isEdit ? 'Setujui perubahan konser?' : 'Setujui konser?',
      message: isEdit
          ? 'Seluruh pembaruan data konser "${item.title}" akan langsung diterapkan di database.'
          : '${item.title} akan tayang di publik dan tiketnya bisa dibeli.',
      confirmLabel: 'Setujui',
    );
    if (!confirmed || !context.mounted) return;

    final updated = AdminService().approveConcert(item.id);
    if (updated == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Pengajuan ini sudah diputuskan sebelumnya.')),
      );
      return;
    }
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => AdminResultScreen(
          kind: ApprovalKind.concert,
          approved: true,
          title: 'Konser Disetujui',
          message: '${updated.title} sekarang tayang di publik.',
          itemId: updated.id,
          rows: [
            ('Konser', updated.title),
            ('Produser', updated.promoterName),
            ('Tanggal', ApprovalFormat.dayMonthYear(updated.dateTime)),
            ('Status', updated.approvalStatus.label),
          ],
        ),
      ),
    );
  }

  void _reject(BuildContext context, ConcertSubmissionModel item) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AdminReviewConcertScreen(concertId: item.id),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final service = AdminService();
    return AdminScope(
      child: ListenableBuilder(
        listenable: service.concertsNotifier,
        builder: (context, _) {
          final item = service.concertById(concertId);
          final canDecide = item?.approvalStatus == AccountStatus.pending;
          final blockedReason =
              service.concertApprovalBlockedReason(concertId);
          return Scaffold(
            backgroundColor: AdminColors.bgOf(context),
            body: Column(
              children: [
                AdminHeader(
                  eyebrow: 'TINJAUAN PENGAJUAN KONSER',
                  title: 'Detail Konser',
                  subtitle: item?.approvalStatus == AccountStatus.rejected
                      ? 'Informasi pengajuan dan catatan penolakan Admin'
                      : 'Periksa detail konser yang diajukan oleh Produser',
                  onBack: () => Navigator.of(context).pop(),
                ),
                Expanded(
                  child: item == null
                      ? const AdminMessageState(
                          icon: Icons.search_off_rounded,
                          title: 'Pengajuan tidak ditemukan',
                          message: 'Data konser ini sudah tidak tersedia.',
                        )
                      : _Body(item: item),
                ),
              ],
            ),
            bottomNavigationBar: item != null && canDecide
                ? (blockedReason != null
                    ? _ApprovalExpiredBar(message: blockedReason)
                    : AdminDecisionBar(
                        rejectLabel: 'Tolak Konser',
                        approveLabel: 'Setujui Konser',
                        onReject: () => _reject(context, item),
                        onApprove: () => _approve(context, item),
                      ))
                : null,
          );
        },
      ),
    );
  }
}

class _Body extends StatelessWidget {
  final ConcertSubmissionModel item;

  const _Body({required this.item});

  @override
  Widget build(BuildContext context) {
    final editPayload = item.pendingEditPayload;
    final isEditSubmission = item.requestType == 'edit' || editPayload != null;
    final textPri = AdminColors.textPrimaryOf(context);
    final textSec = AdminColors.textSecondaryOf(context);
    final border = AdminColors.borderOf(context);

    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.35,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
        children: [
          // 1. Kartu Poster & Judul Konser (tanpa tombol Edit/Hapus karena wewenang Produser)
          AdminCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                PosterThumb(
                  url: item.bannerUrl,
                  width: double.infinity,
                  height: 180,
                  radius: 14,
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      item.title,
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: textPri,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 3),
                      decoration: BoxDecoration(
                        color: AdminColors.purpleBgOf(context),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        item.genre,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AdminColors.purpleOf(context),
                        ),
                      ),
                    ),
                    if (isEditSubmission)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 3),
                        decoration: BoxDecoration(
                          color: AdminColors.infoBgOf(context),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          'Pengajuan Edit',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AdminColors.infoOf(context),
                          ),
                        ),
                      ),
                    StatusBadge(status: item.approvalStatus),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Produser: ${item.promoterName}',
                  style: TextStyle(
                    fontSize: 13,
                    color: textSec,
                  ),
                ),
              ],
            ),
          ),

          if (editPayload != null) ...[
            const SizedBox(height: 16),
            AdminCard(
              color: AdminColors.infoBgOf(context),
              borderColor: AdminColors.infoBorderOf(context),
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.edit_note_rounded,
                        color: AdminColors.infoOf(context),
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Detail Perubahan Edit Konser oleh Produser',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: AdminColors.infoOf(context),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (editPayload['title'] != null)
                    _buildMetaRow(
                        context, 'Judul Baru', editPayload['title'].toString()),
                  if (editPayload['date'] != null)
                    _buildMetaRow(context, 'Tanggal Baru',
                        _cleanDateString(editPayload['date'].toString())),
                  if (editPayload['time'] != null)
                    _buildMetaRow(
                        context, 'Waktu Baru', editPayload['time'].toString()),
                  if (editPayload['venue'] != null)
                    _buildMetaRow(
                        context, 'Venue Baru', editPayload['venue'].toString()),
                  if (editPayload['total_capacity'] != null)
                    _buildMetaRow(context, 'Kapasitas Baru',
                        '${editPayload['total_capacity']} Kursi'),
                ],
              ),
            ),
          ],

          const SizedBox(height: 16),

          // 2. Kartu Metadata (Tanggal & Waktu, Lokasi Venue, Total Kapasitas)
          AdminCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Column(
              children: [
                _buildMetaRow(
                  context,
                  'Tanggal & Waktu',
                  '${ApprovalFormat.dayMonthYear(item.dateTime)} · ${ApprovalFormat.time(item.dateTime)}',
                ),
                Divider(height: 1, color: border),
                _buildMetaRow(context, 'Lokasi Venue', item.venue),
                Divider(height: 1, color: border),
                _buildMetaRow(
                  context,
                  item.approvalStatus == AccountStatus.rejected
                      ? 'Kapasitas Total'
                      : 'Total Kapasitas',
                  item.approvalStatus == AccountStatus.rejected
                      ? '${ApprovalFormat.thousands(item.totalCapacity).replaceAll(',', '.')} Kursi'
                      : '${ApprovalFormat.thousands(item.totalCapacity)} Kursi',
                ),
              ],
            ),
          ),

          if (item.approvalStatus == AccountStatus.rejected &&
              (item.rejectionReason ?? '').isNotEmpty) ...[
            const SizedBox(height: 16),
            AdminCard(
              borderColor: AdminColors.dangerBorderOf(context),
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: AdminColors.dangerBgOf(context),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.error_outline_rounded,
                          color: AdminColors.dangerOf(context),
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Alasan Penolakan',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: AdminColors.dangerOf(context),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Ditinjau oleh Admin',
                            style: TextStyle(
                              fontSize: 12,
                              color: textSec,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Divider(height: 1, color: border),
                  ),
                  Text(
                    item.rejectionReason!,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.5,
                      color: textPri,
                    ),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 20),

          // 3. Bagian Kategori Tiket (Layout Responsif & Rapi untuk HP / Seluruh Layar)
          const AdminSectionTitle('Kategori Tiket'),
          if (item.tiers.isEmpty)
            AdminCard(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Icon(Icons.info_outline_rounded, size: 20, color: textSec),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Produser belum menambahkan kategori tiket.',
                      style: TextStyle(fontSize: 13, color: textSec),
                    ),
                  ),
                ],
              ),
            )
          else
            _buildTicketTiersList(context, item.tiers),
        ],
      ),
    );
  }

  /// Membersihkan pengulangan format waktu pada tanggal (misal: " - 19:00 WIB - 19:00 WIB")
  String _cleanDateString(String raw) {
    var result = raw;
    final regex = RegExp(
        r'(\s*-\s*\d{1,2}[:.]\d{2}\s*WIB)\1+',
        caseSensitive: false);
    result = result.replaceAllMapped(regex, (m) => m.group(1) ?? '');
    return result;
  }

  /// Render daftar kategori tiket yang rapi dan terstruktur di HP / Desktop
  Widget _buildTicketTiersList(
      BuildContext context, List<SubmissionTierModel> tiers) {
    final textPri = AdminColors.textPrimaryOf(context);
    final textSec = AdminColors.textSecondaryOf(context);

    // Palet warna aksen berbeda untuk setiap tingkatan tier agar visual menarik
    const tierColors = [
      Color(0xFF6366F1), // Indigo
      Color(0xFFEC4899), // Pink
      Color(0xFF8B5CF6), // Purple
      Color(0xFF0EA5E9), // Sky Blue
      Color(0xFF10B981), // Emerald
      Color(0xFFF59E0B), // Amber
    ];

    return Column(
      children: [
        for (var i = 0; i < tiers.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          AdminCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Aksen garis warna vertikal
                Container(
                  width: 4,
                  height: 48,
                  decoration: BoxDecoration(
                    color: tierColors[i % tierColors.length],
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(width: 14),
                // Informasi Kategori Tiket (Nama, Kapasitas, Deskripsi)
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            tiers[i].name,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: textPri,
                            ),
                          ),
                          if (i == 0)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: AdminColors.accentOf(context)
                                    .withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                'Tier Utama',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: AdminColors.accentOf(context),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.event_seat_rounded,
                            size: 13.5,
                            color: textSec,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              'Kapasitas: ${tiers[i].totalQuota} kursi',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: textSec,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (tiers[i].description.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          tiers[i].description,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: textSec,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                // Harga Tiket dalam Format Rupiah
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      ApprovalFormat.rupiah(tiers[i].price),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: tierColors[i % tierColors.length],
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'per tiket',
                      style: TextStyle(
                        fontSize: 11,
                        color: textSec,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildMetaRow(BuildContext context, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                color: AdminColors.textSecondaryOf(context),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AdminColors.textPrimaryOf(context),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Pengganti tombol keputusan saat pengajuan sudah melewati batas minimum.
class _ApprovalExpiredBar extends StatelessWidget {
  final String message;

  const _ApprovalExpiredBar({required this.message});

  @override
  Widget build(BuildContext context) {
    final danger = AdminColors.dangerOf(context);
    return Container(
      decoration: BoxDecoration(
        color: AdminColors.surfaceOf(context),
        border: Border(top: BorderSide(color: AdminColors.borderOf(context))),
      ),
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
      child: SafeArea(
        top: false,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.lock_clock_rounded, color: danger, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    message,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: danger,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Batas approval Admin adalah $concertApprovalLeadTimeDays hari sebelum konser.',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.35,
                      color: AdminColors.textSecondaryOf(context),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
