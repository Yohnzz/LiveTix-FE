import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livetix/models/promoter_models.dart';
import 'package:livetix/models/ticket_order_model.dart';
import 'package:livetix/screens/promoter/promoter_income_detail_screen.dart';
import 'package:livetix/screens/promoter/promoter_withdrawal_status_screen.dart';
import 'package:livetix/services/promoter_data_service.dart';

void main() {
  group('TransactionPricing Revenue Split Tests', () {
    test('Producer earns base ticket + 10% tax and Admin earns 2% + rounding',
        () {
      final pricing = TransactionPricing.calculate(500000, 1);

      expect(pricing.ticketPrice, 500000);
      expect(pricing.entertainmentTax, 50000); // 10%
      expect(pricing.applicationFee, 10000); // 2%
      expect(pricing.rounding, 0);
      expect(pricing.producerShare, 550000); // Tiket + Pajak 10%
      expect(pricing.adminShare, 10000); // Biaya Admin 2% + Pembulatan
      expect(pricing.producerShare + pricing.adminShare, pricing.totalPay);
    });

    test(
        'fromOrderRow recalculates real shares when legacy DB columns are 0 or null',
        () {
      // Simulasi row order PAID lama di DB di mana bagian_produser=0 & biaya_aplikasi=0
      final legacyRow = <String, dynamic>{
        'order_id': 'ORD-928141',
        'quantity': 1,
        'total_amount': 560000,
        'bagian_produser': 0,
        'bagian_admin': 0,
        'biaya_aplikasi': 0,
        'pembulatan': 0,
        'application_fee': null,
        'rounding': null,
      };

      final pricing = TransactionPricing.fromOrderRow(
        legacyRow,
        tierUnitPrice: 500000,
      );

      expect(pricing.ticketPrice, 500000);
      expect(pricing.entertainmentTax, 50000);
      expect(pricing.producerShare, 550000);
      expect(pricing.applicationFee, 10000);
      expect(pricing.rounding, 0);
      expect(pricing.adminShare, 10000);
    });

    test('fromOrderRow preserves rounding / fee difference in adminShare', () {
      // Misal tiket Rp 350.000 x 1 -> produser Rp 385.000, 2% admin = Rp 7.000,
      // jika total bayar Rp 395.000 maka admin mendapat Rp 7.000 + Rp 3.000 = Rp 10.000
      final row = <String, dynamic>{
        'order_id': 'ORD-973231',
        'quantity': 1,
        'total_amount': 395000,
        'bagian_produser': 0,
        'bagian_admin': 0,
        'biaya_aplikasi': 0,
      };

      final pricing = TransactionPricing.fromOrderRow(
        row,
        tierUnitPrice: 350000,
      );

      expect(pricing.producerShare, 385000);
      expect(pricing.applicationFee, 7000);
      expect(pricing.rounding, 3000);
      expect(pricing.adminShare, 10000);
      expect(pricing.producerShare + pricing.adminShare, 395000);
    });

    test('fromOrderRow uses stored breakdown when already populated in DB', () {
      final populatedRow = <String, dynamic>{
        'quantity': 2,
        'harga_satuan': 100000,
        'harga_tiket': 200000,
        'pajak_hiburan': 20000,
        'biaya_aplikasi': 4000,
        'pembulatan': 0,
        'total_bayar': 224000,
        'bagian_produser': 220000,
        'bagian_admin': 4000,
      };

      final pricing = TransactionPricing.fromOrderRow(populatedRow);

      expect(pricing.producerShare, 220000);
      expect(pricing.adminShare, 4000);
      expect(pricing.applicationFee, 4000);
      expect(pricing.totalPay, 224000);
    });
  });

  group('PromoterDataService Withdrawal Arithmetic Tests', () {
    test('withdrawBalance decreases balance strictly by withdrawn amount', () {
      final service = PromoterDataService();
      service.activeBalanceNotifier.value = 1500000;
      service.withdrawalRecordsNotifier.value = [];

      final ok = service.withdrawBalance(
        amount: 350000,
        targetBank: 'BCA',
        targetAccount: '****1234',
        referenceNo: 'WD-PRD-TEST1',
      );

      expect(ok, isTrue);
      expect(service.activeBalanceNotifier.value, 1150000);
      expect(service.withdrawalRecordsNotifier.value.length, 1);
      expect(service.withdrawalRecordsNotifier.value.first.amount, 350000);
      expect(
          service.withdrawalRecordsNotifier.value.first.refId, 'WD-PRD-TEST1');
      expect(service.withdrawalRecordsNotifier.value.first.status,
          WithdrawalStatus.berhasil);
    });

    test('withdrawBalance rejects zero or over-balance amounts', () {
      final service = PromoterDataService();
      service.activeBalanceNotifier.value = 200000;

      expect(
        service.withdrawBalance(
          amount: 0,
          targetBank: 'BCA',
          targetAccount: '****1234',
        ),
        isFalse,
      );
      expect(
        service.withdrawBalance(
          amount: 250000,
          targetBank: 'BCA',
          targetAccount: '****1234',
        ),
        isFalse,
      );
      expect(service.activeBalanceNotifier.value, 200000);
    });
  });

  group('Withdrawal & Finance UI Zero-Dummy Tests', () {
    testWidgets(
        'PromoterIncomeDetailScreen renders real tierBreakdowns without dummy VIP/Festival defaults',
        (tester) async {
      const summary = PromoterConcertFinanceSummary(
        id: 'c-1',
        concertTitle: 'Konser Uji Nyata',
        ticketsSold: 3,
        totalCapacity: 100,
        grossAmount: 672000,
        systemFeePercent: 2.0,
        systemFeeAmount: 12000,
        netAmount: 660000,
        tierBreakdowns: [
          PromoterTierRevenueBreakdown(
            tierName: 'Early Bird',
            ticketsSold: 3,
            baseRevenue: 600000,
            taxAmount: 60000,
            producerRevenue: 660000,
          ),
        ],
        payoutStatus: 'Tersedia untuk Ditarik',
        transferDestination: 'BCA ****8899',
        transferDate: '-',
        payoutTransactionId: '-',
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: PromoterIncomeDetailScreen(summary: summary),
          ),
        ),
      );

      expect(find.text('Konser Uji Nyata'), findsOneWidget);
      expect(find.text('Early Bird (3 terjual)'), findsOneWidget);
      expect(
          find.text('Harga Tiket Rp600.000 + Pajak 10% Rp60.000'), findsOneWidget);
      expect(find.text('Biaya Sistem Platform (2%)'), findsOneWidget);
      expect(find.textContaining('Tiket VIP'), findsNothing);
      expect(find.textContaining('Tiket Festival'), findsNothing);
      expect(find.textContaining('TX-PY9088312'), findsNothing);
    });

    testWidgets(
        'PromoterWithdrawalStatusScreen does not show hardcoded 20 Okt 2026 fallback',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: PromoterWithdrawalStatusScreen(record: null),
          ),
        ),
      );

      expect(find.textContaining('20 Okt 2026'), findsNothing);
    });
  });
}
