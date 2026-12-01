import 'package:flutter_test/flutter_test.dart';
import 'package:livetix/services/notification_service.dart';

void main() {
  group('Notification Sound Mapping Tests', () {
    test('1. Kategori gagal (gagal2.mp3)', () {
      expect(
        NotificationService.resolveSoundCategory(
          title: 'Pengajuan Konser Ditolak',
          body: 'Pengajuan konser Anda tidak disetujui oleh admin.',
        ),
        equals(LiveTixSoundCategory.failed),
      );

      expect(
        NotificationService.resolveSoundCategory(
          title: 'Pembayaran Tidak Berhasil',
          body: 'Pembayaran tiket gagal diproses.',
        ),
        equals(LiveTixSoundCategory.failed),
      );

      expect(
        NotificationService.resolveSoundCategory(
          title: 'Akses Gate Crew Dicabut',
          body: 'Penugasan Anda pada konser telah dicabut.',
        ),
        equals(LiveTixSoundCategory.failed),
      );
    });

    test('2. Kategori berhasil (pembayaranberhasil.mp3)', () {
      expect(
        NotificationService.resolveSoundCategory(
          title: 'Pembayaran Berhasil',
          body: 'Pembayaran tiket Rock Fest berhasil diproses.',
        ),
        equals(LiveTixSoundCategory.success),
      );

      expect(
        NotificationService.resolveSoundCategory(
          title: 'Transaksi Berhasil',
          body: 'Tiket berhasil dibeli.',
          categoryStr: 'PAYMENT_SUCCESS',
        ),
        equals(LiveTixSoundCategory.success),
      );
    });

    test('3. Kategori pending dan approval (gagal.mp3)', () {
      expect(
        NotificationService.resolveSoundCategory(
          title: 'Selesaikan Pembayaran Tiket!',
          body: 'Pesanan masih menunggu pembayaran.',
        ),
        equals(LiveTixSoundCategory.pending),
      );

      expect(
        NotificationService.resolveSoundCategory(
          title: 'Konser Disetujui',
          body: 'Pengajuan konser Anda telah disetujui admin.',
        ),
        equals(LiveTixSoundCategory.pending),
      );

      expect(
        NotificationService.resolveSoundCategory(
          title: 'Penugasan Gate Crew',
          body: 'Anda telah ditugaskan di Gate A.',
        ),
        equals(LiveTixSoundCategory.pending),
      );
    });

    test('4. Kategori pengingat tiket hangus (pengingat_konser.mp3)', () {
      expect(
        NotificationService.resolveSoundCategory(
          title: 'Tiket Telah Hangus',
          body: 'Tiket Anda telah melewati batas waktu.',
        ),
        equals(LiveTixSoundCategory.reminder),
      );

      expect(
        NotificationService.resolveSoundCategory(
          title: 'Pengingat Konser',
          body: 'Konser akan segera dimulai.',
        ),
        equals(LiveTixSoundCategory.reminder),
      );
    });

    test('5. Kategori konser baru (livetix)', () {
      expect(
        NotificationService.resolveSoundCategory(
          title: 'Konser Baru Tersedia',
          body: 'Tersedia konser baru: Dewa 19 Tour',
        ),
        equals(LiveTixSoundCategory.newConcert),
      );

      expect(
        NotificationService.resolveSoundCategory(
          title: 'Info LiveTix',
          body: 'Ada konser baru ditambahkan.',
          categoryStr: 'NEW_CONCERT',
        ),
        equals(LiveTixSoundCategory.newConcert),
      );
    });
  });
}
