-- ==============================================================================
-- LIVE TIX: FIX REAL PRODUCER & ADMIN BALANCES, FEE BREAKDOWN (10% TAX + 2% ADMIN),
-- AND ACCURATE WITHDRAWAL DEDUCTIONS
-- File: 20261202_fix_real_producer_admin_balances_and_withdrawals.sql
-- ==============================================================================

-- 1. Pastikan kolom breakdown keuangan lengkap tersedia pada tabel orders
ALTER TABLE public.orders ADD COLUMN IF NOT EXISTS ticket_price BIGINT DEFAULT 0;
ALTER TABLE public.orders ADD COLUMN IF NOT EXISTS service_fee BIGINT DEFAULT 0;
ALTER TABLE public.orders ADD COLUMN IF NOT EXISTS tax_admin_fee BIGINT DEFAULT 0;
ALTER TABLE public.orders ADD COLUMN IF NOT EXISTS harga_satuan BIGINT DEFAULT 0;
ALTER TABLE public.orders ADD COLUMN IF NOT EXISTS jumlah_tiket INT DEFAULT 1;
ALTER TABLE public.orders ADD COLUMN IF NOT EXISTS harga_tiket BIGINT DEFAULT 0;
ALTER TABLE public.orders ADD COLUMN IF NOT EXISTS pajak_hiburan BIGINT DEFAULT 0;
ALTER TABLE public.orders ADD COLUMN IF NOT EXISTS biaya_aplikasi BIGINT DEFAULT 0;
ALTER TABLE public.orders ADD COLUMN IF NOT EXISTS application_fee BIGINT DEFAULT 0;
ALTER TABLE public.orders ADD COLUMN IF NOT EXISTS subtotal BIGINT DEFAULT 0;
ALTER TABLE public.orders ADD COLUMN IF NOT EXISTS total_bayar BIGINT DEFAULT 0;
ALTER TABLE public.orders ADD COLUMN IF NOT EXISTS pembulatan BIGINT DEFAULT 0;
ALTER TABLE public.orders ADD COLUMN IF NOT EXISTS rounding BIGINT DEFAULT 0;
ALTER TABLE public.orders ADD COLUMN IF NOT EXISTS bagian_produser BIGINT DEFAULT 0;
ALTER TABLE public.orders ADD COLUMN IF NOT EXISTS bagian_admin BIGINT DEFAULT 0;

-- 2. Longgarkan CHECK constraint withdrawals agar mendukung status 'success' / 'completed' dan role 'produser' / 'admin'
DO $$
BEGIN
  IF to_regclass('public.withdrawals') IS NOT NULL THEN
    ALTER TABLE public.withdrawals DROP CONSTRAINT IF EXISTS withdrawals_status_check;
    ALTER TABLE public.withdrawals DROP CONSTRAINT IF EXISTS withdrawals_role_check;
    ALTER TABLE public.withdrawals ADD CONSTRAINT withdrawals_status_check
      CHECK (LOWER(status) IN ('pending', 'processing', 'success', 'completed', 'settlement', 'failed', 'rejected'));
    ALTER TABLE public.withdrawals ADD CONSTRAINT withdrawals_role_check
      CHECK (LOWER(role) IN ('produser', 'producer', 'admin'));
  END IF;
END $$;

-- 3. Backfill komponen biaya & bagi hasil nyata pada seluruh orders yang PAID
DO $$
DECLARE
  v_rec RECORD;
  v_qty INT;
  v_unit_price BIGINT;
  v_harga_tiket BIGINT;
  v_pajak BIGINT;
  v_app_fee BIGINT;
  v_total_paid BIGINT;
  v_bagian_produser BIGINT;
  v_pembulatan BIGINT;
  v_bagian_admin BIGINT;
  v_prod_uuid UUID;
BEGIN
  FOR v_rec IN
    SELECT
      o.id,
      o.concert_id,
      o.tier_id,
      o.quantity,
      o.jumlah_tiket,
      o.harga_satuan,
      o.total_amount,
      o.gross_amount,
      o.total_bayar,
      o.bagian_produser,
      o.bagian_admin,
      o.biaya_aplikasi,
      o.paid_at,
      o.created_at,
      tt.price AS tier_price,
      c.producer_id,
      c.title AS concert_title
    FROM public.orders o
    LEFT JOIN public.ticket_tiers tt ON tt.id::TEXT = o.tier_id::TEXT
    LEFT JOIN public.concerts c ON c.id::TEXT = o.concert_id::TEXT
    WHERE UPPER(COALESCE(o.payment_status, '')) IN ('PAID', 'SETTLEMENT', 'CAPTURE')
  LOOP
    v_qty := GREATEST(1, COALESCE(NULLIF(v_rec.quantity, 0), NULLIF(v_rec.jumlah_tiket, 0), 1));
    v_total_paid := GREATEST(
      0,
      COALESCE(
        NULLIF(v_rec.total_bayar, 0),
        NULLIF(v_rec.total_amount, 0),
        NULLIF(v_rec.gross_amount, 0),
        0
      )
    );

    v_unit_price := COALESCE(
      NULLIF(v_rec.harga_satuan, 0),
      NULLIF(v_rec.tier_price, 0),
      CASE WHEN v_total_paid > 0 THEN ROUND(v_total_paid::NUMERIC / (1.12 * v_qty))::BIGINT ELSE 0 END
    );

    v_harga_tiket := v_unit_price * v_qty;
    v_pajak := ROUND(v_harga_tiket * 0.10)::BIGINT;
    v_app_fee := ROUND(v_harga_tiket * 0.02)::BIGINT;
    v_bagian_produser := v_harga_tiket + v_pajak;

    IF v_total_paid < (v_bagian_produser + v_app_fee) THEN
      v_total_paid := (CEIL((v_bagian_produser + v_app_fee)::NUMERIC / 1000.0) * 1000)::BIGINT;
    END IF;

    v_pembulatan := GREATEST(0, v_total_paid - v_bagian_produser - v_app_fee);
    v_bagian_admin := v_app_fee + v_pembulatan;

    -- Perbarui order jika kolom breakdown masih 0 atau NULL
    IF COALESCE(v_rec.bagian_produser, 0) = 0
       OR COALESCE(v_rec.bagian_admin, 0) = 0
       OR COALESCE(v_rec.biaya_aplikasi, 0) = 0 THEN
      UPDATE public.orders
      SET
        ticket_price = v_unit_price,
        harga_satuan = v_unit_price,
        jumlah_tiket = v_qty,
        harga_tiket = v_harga_tiket,
        pajak_hiburan = v_pajak,
        tax_admin_fee = v_pajak,
        biaya_aplikasi = v_app_fee,
        application_fee = v_app_fee,
        service_fee = v_app_fee,
        subtotal = v_harga_tiket + v_pajak + v_app_fee,
        total_bayar = v_total_paid,
        pembulatan = v_pembulatan,
        rounding = v_pembulatan,
        bagian_produser = v_bagian_produser,
        bagian_admin = v_bagian_admin
      WHERE id = v_rec.id;
    ELSE
      v_bagian_produser := v_rec.bagian_produser;
      v_bagian_admin := v_rec.bagian_admin;
    END IF;

    -- Sinkronkan kredit ke tabel ledger jika belum ada
    BEGIN
      v_prod_uuid := v_rec.producer_id::UUID;
    EXCEPTION WHEN OTHERS THEN
      v_prod_uuid := NULL;
    END;

    IF v_prod_uuid IS NOT NULL AND v_bagian_produser > 0 THEN
      IF NOT EXISTS (
        SELECT 1 FROM public.ledger
        WHERE wallet_type = 'produser' AND transaksi_id = v_rec.id AND LOWER(tipe) = 'kredit'
      ) THEN
        INSERT INTO public.ledger (
          wallet_type, wallet_owner_id, transaksi_id, tipe, jumlah, saldo_setelah, keterangan, created_at
        ) VALUES (
          'produser', v_prod_uuid, v_rec.id, 'kredit', v_bagian_produser, v_bagian_produser,
          'Pendapatan tiket + pajak 10% (' || COALESCE(v_rec.concert_title, 'LiveTix') || ')',
          COALESCE(v_rec.paid_at, v_rec.created_at, NOW())
        );
      END IF;
    END IF;

    IF v_bagian_admin > 0 THEN
      IF NOT EXISTS (
        SELECT 1 FROM public.ledger
        WHERE wallet_type = 'admin' AND transaksi_id = v_rec.id AND LOWER(tipe) = 'kredit'
      ) THEN
        INSERT INTO public.ledger (
          wallet_type, wallet_owner_id, transaksi_id, tipe, jumlah, saldo_setelah, keterangan, created_at
        ) VALUES (
          'admin', NULL, v_rec.id, 'kredit', v_bagian_admin, v_bagian_admin,
          'Biaya admin 2% + pembulatan (' || v_rec.id || ')',
          COALESCE(v_rec.paid_at, v_rec.created_at, NOW())
        );
      END IF;
    END IF;
  END LOOP;
END $$;

-- 4. Sinkronkan agregasi penjualan konser dari orders PAID nyata
UPDATE public.concerts c
SET
  tickets_sold = COALESCE(sub.total_qty, 0),
  gross_revenue = COALESCE(sub.total_prod, 0),
  updated_at = NOW()
FROM (
  SELECT
    concert_id::TEXT AS cid,
    SUM(GREATEST(1, COALESCE(quantity, 1))) AS total_qty,
    SUM(COALESCE(NULLIF(bagian_produser, 0), gross_amount, total_amount, 0)) AS total_prod
  FROM public.orders
  WHERE UPPER(COALESCE(payment_status, '')) IN ('PAID', 'SETTLEMENT', 'CAPTURE')
  GROUP BY concert_id::TEXT
) sub
WHERE c.id::TEXT = sub.cid;

-- 5. Perbarui confirm_ticket_payment agar selalu menghitung biaya nyata (tanpa COALESCE(0,...))
CREATE OR REPLACE FUNCTION public.confirm_ticket_payment(
  p_order_id TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_order RECORD;
  v_concert RECORD;
  v_tier_price BIGINT := 0;
  v_qty INT;
  v_unit_price BIGINT;
  v_harga_tiket BIGINT;
  v_pajak BIGINT;
  v_app_fee BIGINT;
  v_total_paid BIGINT;
  v_pembulatan BIGINT;
  v_bagian_produser BIGINT;
  v_bagian_admin BIGINT;
  v_booking_code TEXT;
  v_clean_code TEXT;
  v_user_uuid UUID;
  v_prod_uuid UUID;
  v_concert_uuid UUID;
BEGIN
  SELECT * INTO v_order
  FROM public.orders
  WHERE id = p_order_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Pesanan tidak ditemukan.');
  END IF;

  v_qty := GREATEST(1, COALESCE(NULLIF(v_order.quantity, 0), NULLIF(v_order.jumlah_tiket, 0), 1));
  v_clean_code := REPLACE(p_order_id, 'ORD-', '');
  v_booking_code := 'LTX-' || v_clean_code || '-2A';

  IF v_order.tier_id IS NOT NULL THEN
    SELECT COALESCE(price, 0) INTO v_tier_price
    FROM public.ticket_tiers
    WHERE id::TEXT = v_order.tier_id::TEXT
    LIMIT 1;
  END IF;

  v_total_paid := GREATEST(
    0,
    COALESCE(
      NULLIF(v_order.total_bayar, 0),
      NULLIF(v_order.total_amount, 0),
      NULLIF(v_order.gross_amount, 0),
      0
    )
  );

  v_unit_price := COALESCE(
    NULLIF(v_order.harga_satuan, 0),
    NULLIF(v_tier_price, 0),
    CASE WHEN v_total_paid > 0 THEN ROUND(v_total_paid::NUMERIC / (1.12 * v_qty))::BIGINT ELSE 0 END
  );

  IF COALESCE(v_order.bagian_produser, 0) > 0 AND COALESCE(v_order.biaya_aplikasi, 0) > 0 THEN
    v_harga_tiket := COALESCE(NULLIF(v_order.harga_tiket, 0), v_unit_price * v_qty);
    v_pajak := COALESCE(NULLIF(v_order.pajak_hiburan, 0), ROUND(v_harga_tiket * 0.10)::BIGINT);
    v_app_fee := v_order.biaya_aplikasi;
    v_bagian_produser := v_order.bagian_produser;
    v_pembulatan := GREATEST(0, COALESCE(v_order.pembulatan, v_order.rounding, 0));
    v_bagian_admin := COALESCE(NULLIF(v_order.bagian_admin, 0), v_app_fee + v_pembulatan);
  ELSE
    v_harga_tiket := v_unit_price * v_qty;
    v_pajak := ROUND(v_harga_tiket * 0.10)::BIGINT;
    v_app_fee := ROUND(v_harga_tiket * 0.02)::BIGINT;
    v_bagian_produser := v_harga_tiket + v_pajak;
    IF v_total_paid < (v_bagian_produser + v_app_fee) THEN
      v_total_paid := (CEIL((v_bagian_produser + v_app_fee)::NUMERIC / 1000.0) * 1000)::BIGINT;
    END IF;
    v_pembulatan := GREATEST(0, v_total_paid - v_bagian_produser - v_app_fee);
    v_bagian_admin := v_app_fee + v_pembulatan;
  END IF;

  -- Jika sebelumnya belum PAID, update sold_count & concerts
  IF UPPER(COALESCE(v_order.payment_status, '')) NOT IN ('PAID', 'SETTLEMENT', 'CAPTURE') THEN
    IF v_order.tier_id IS NOT NULL THEN
      UPDATE public.ticket_tiers
      SET sold_count = COALESCE(sold_count, 0) + v_qty,
          reserved_count = GREATEST(0, COALESCE(reserved_count, 0) - v_qty)
      WHERE id::TEXT = v_order.tier_id::TEXT;
    END IF;

    UPDATE public.concerts
    SET tickets_sold = COALESCE(tickets_sold, 0) + v_qty,
        gross_revenue = COALESCE(gross_revenue, 0) + v_bagian_produser,
        updated_at = NOW()
    WHERE id::TEXT = v_order.concert_id::TEXT;
  END IF;

  UPDATE public.orders
  SET payment_status = 'PAID',
      paid_at = COALESCE(paid_at, NOW()),
      ticket_price = v_unit_price,
      harga_satuan = v_unit_price,
      jumlah_tiket = v_qty,
      harga_tiket = v_harga_tiket,
      pajak_hiburan = v_pajak,
      tax_admin_fee = v_pajak,
      biaya_aplikasi = v_app_fee,
      application_fee = v_app_fee,
      service_fee = v_app_fee,
      subtotal = v_harga_tiket + v_pajak + v_app_fee,
      total_bayar = v_total_paid,
      pembulatan = v_pembulatan,
      rounding = v_pembulatan,
      bagian_produser = v_bagian_produser,
      bagian_admin = v_bagian_admin,
      updated_at = NOW()
  WHERE id = p_order_id;

  BEGIN
    v_user_uuid := v_order.user_id::UUID;
  EXCEPTION WHEN OTHERS THEN
    v_user_uuid := NULL;
  END;

  BEGIN
    v_concert_uuid := v_order.concert_id::UUID;
  EXCEPTION WHEN OTHERS THEN
    v_concert_uuid := NULL;
  END;

  IF NOT EXISTS (SELECT 1 FROM public.tickets WHERE order_id = p_order_id) THEN
    INSERT INTO public.tickets (
      id, order_id, user_id, concert_id, tier_id, ticket_code, status, created_at, updated_at
    ) VALUES (
      'tkt_' || gen_random_uuid()::text, p_order_id, v_user_uuid, v_concert_uuid, v_order.tier_id, v_booking_code, 'aktif', NOW(), NOW()
    );
  END IF;

  SELECT producer_id, title INTO v_concert
  FROM public.concerts
  WHERE id::TEXT = v_order.concert_id::TEXT;

  BEGIN
    v_prod_uuid := v_concert.producer_id::UUID;
  EXCEPTION WHEN OTHERS THEN
    v_prod_uuid := NULL;
  END;

  IF v_prod_uuid IS NOT NULL AND v_bagian_produser > 0 THEN
    IF NOT EXISTS (SELECT 1 FROM public.ledger WHERE wallet_type = 'produser' AND transaksi_id = p_order_id AND LOWER(tipe) = 'kredit') THEN
      INSERT INTO public.ledger (
        wallet_type, wallet_owner_id, transaksi_id, tipe, jumlah, saldo_setelah, keterangan, created_at
      ) VALUES (
        'produser', v_prod_uuid, p_order_id, 'kredit', v_bagian_produser, v_bagian_produser,
        'Pendapatan tiket + pajak 10% (' || COALESCE(v_concert.title, 'LiveTix') || ')', NOW()
      );
    END IF;
  END IF;

  IF v_bagian_admin > 0 THEN
    IF NOT EXISTS (SELECT 1 FROM public.ledger WHERE wallet_type = 'admin' AND transaksi_id = p_order_id AND LOWER(tipe) = 'kredit') THEN
      INSERT INTO public.ledger (
        wallet_type, wallet_owner_id, transaksi_id, tipe, jumlah, saldo_setelah, keterangan, created_at
      ) VALUES (
        'admin', NULL, p_order_id, 'kredit', v_bagian_admin, v_bagian_admin,
        'Biaya admin 2% + pembulatan (' || p_order_id || ')', NOW()
      );
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'booking_code', v_booking_code,
    'order_id', p_order_id,
    'bagian_produser', v_bagian_produser,
    'bagian_admin', v_bagian_admin
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.confirm_ticket_payment(TEXT) TO anon, authenticated, service_role;

-- 6. Bersihkan overload dan buat calculate_promoter_balance tunggal
DROP FUNCTION IF EXISTS public.calculate_promoter_balance(UUID);
DROP FUNCTION IF EXISTS public.calculate_promoter_balance(TEXT);
DROP FUNCTION IF EXISTS public.calculate_promoter_balance(VARCHAR);

CREATE OR REPLACE FUNCTION public.calculate_promoter_balance(p_producer_id TEXT)
RETURNS TABLE (
    total_sales_gross BIGINT,
    total_sales BIGINT,
    total_producer_portion BIGINT,
    total_withdrawn BIGINT,
    available_balance BIGINT,
    held_balance BIGINT,
    pending_balance BIGINT,
    has_pending_withdrawal BOOLEAN
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_available_gross BIGINT := 0;
    v_held_gross BIGINT := 0;
    v_total_sales BIGINT := 0;
    v_total_withdrawn BIGINT := 0;
    v_pending_wd BIGINT := 0;
    v_has_pending BOOLEAN := FALSE;
    v_available_balance BIGINT := 0;
BEGIN
    -- Hitung bagian produser (tiket + pajak 10%) untuk konser yang TIDAK dibatalkan
    SELECT COALESCE(SUM(
      COALESCE(
        NULLIF(o.bagian_produser, 0),
        CASE
          WHEN COALESCE(tt.price, 0) > 0 THEN
            (tt.price * GREATEST(1, COALESCE(o.quantity, 1)))
            + ROUND((tt.price * GREATEST(1, COALESCE(o.quantity, 1))) * 0.10)::BIGINT
          ELSE
            ROUND(COALESCE(NULLIF(o.total_bayar, 0), NULLIF(o.total_amount, 0), NULLIF(o.gross_amount, 0), 0) * (1.10 / 1.12))::BIGINT
        END
      )
    ), 0)
    INTO v_available_gross
    FROM public.orders o
    JOIN public.concerts c ON c.id::TEXT = o.concert_id::TEXT
    LEFT JOIN public.ticket_tiers tt ON tt.id::TEXT = o.tier_id::TEXT
    WHERE c.producer_id::TEXT = p_producer_id
      AND UPPER(COALESCE(o.payment_status, '')) IN ('PAID', 'SETTLEMENT', 'CAPTURE')
      AND LOWER(COALESCE(c.status, '')) NOT IN ('cancelled', 'dibatalkan', 'cancellation_pending')
      AND LOWER(COALESCE(c.cancellation_status, 'none')) NOT IN ('pending', 'approved', 'menungguadmin');

    -- Dana konser yang dibatalkan / menunggu pembatalan dikunci untuk refund
    SELECT COALESCE(SUM(
      COALESCE(
        NULLIF(o.bagian_produser, 0),
        CASE
          WHEN COALESCE(tt.price, 0) > 0 THEN
            (tt.price * GREATEST(1, COALESCE(o.quantity, 1)))
            + ROUND((tt.price * GREATEST(1, COALESCE(o.quantity, 1))) * 0.10)::BIGINT
          ELSE
            ROUND(COALESCE(NULLIF(o.total_bayar, 0), NULLIF(o.total_amount, 0), NULLIF(o.gross_amount, 0), 0) * (1.10 / 1.12))::BIGINT
        END
      )
    ), 0)
    INTO v_held_gross
    FROM public.orders o
    JOIN public.concerts c ON c.id::TEXT = o.concert_id::TEXT
    LEFT JOIN public.ticket_tiers tt ON tt.id::TEXT = o.tier_id::TEXT
    WHERE c.producer_id::TEXT = p_producer_id
      AND UPPER(COALESCE(o.payment_status, '')) IN ('PAID', 'SETTLEMENT', 'CAPTURE')
      AND (
        LOWER(COALESCE(c.status, '')) IN ('cancelled', 'dibatalkan', 'cancellation_pending')
        OR LOWER(COALESCE(c.cancellation_status, 'none')) IN ('pending', 'approved', 'menungguadmin')
      );

    -- Total yang sudah berhasil / sedang ditarik produser (kecuali failed/rejected)
    SELECT COALESCE(SUM(amount), 0)
    INTO v_total_withdrawn
    FROM public.withdrawals
    WHERE (producer_id::TEXT = p_producer_id OR user_id::TEXT = p_producer_id)
      AND LOWER(COALESCE(role, 'produser')) <> 'admin'
      AND LOWER(COALESCE(status, '')) IN ('success', 'completed', 'settlement');

    SELECT COALESCE(SUM(amount), 0)
    INTO v_pending_wd
    FROM public.withdrawals
    WHERE (producer_id::TEXT = p_producer_id OR user_id::TEXT = p_producer_id)
      AND LOWER(COALESCE(role, 'produser')) <> 'admin'
      AND LOWER(COALESCE(status, '')) IN ('pending', 'processing');

    v_has_pending := v_pending_wd > 0;
    v_total_sales := v_available_gross + v_held_gross;
    v_available_balance := GREATEST(0, v_available_gross - v_total_withdrawn - v_pending_wd);

    RETURN QUERY SELECT
        v_total_sales,
        v_total_sales,
        v_total_sales,
        v_total_withdrawn,
        v_available_balance,
        v_held_gross,
        v_held_gross,
        v_has_pending;
END;
$$;

GRANT EXECUTE ON FUNCTION public.calculate_promoter_balance(TEXT) TO anon, authenticated, service_role;

-- 7. Perbarui calculate_admin_balance (2% biaya admin + pembulatan)
CREATE OR REPLACE FUNCTION public.calculate_admin_balance()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_total_app       BIGINT := 0;
  v_total_round     BIGINT := 0;
  v_total_fee       BIGINT := 0;
  v_withdrawn       BIGINT := 0;
  v_pending_wd      BIGINT := 0;
  v_available       BIGINT := 0;
  v_avail_app       BIGINT := 0;
  v_avail_round     BIGINT := 0;
  v_has_pending     BOOLEAN := false;
BEGIN
  SELECT
    COALESCE(SUM(
      COALESCE(
        NULLIF(o.biaya_aplikasi, 0),
        NULLIF(o.application_fee, 0),
        CASE
          WHEN COALESCE(tt.price, 0) > 0 THEN
            ROUND((tt.price * GREATEST(1, COALESCE(o.quantity, 1))) * 0.02)::BIGINT
          ELSE
            ROUND(COALESCE(NULLIF(o.total_bayar, 0), NULLIF(o.total_amount, 0), NULLIF(o.gross_amount, 0), 0) * (0.02 / 1.12))::BIGINT
        END
      )
    ), 0),
    COALESCE(SUM(
      CASE
        WHEN COALESCE(o.pembulatan, o.rounding, 0) > 0 THEN COALESCE(o.pembulatan, o.rounding, 0)
        ELSE GREATEST(
          0,
          COALESCE(NULLIF(o.total_bayar, 0), NULLIF(o.total_amount, 0), NULLIF(o.gross_amount, 0), 0)
          - COALESCE(
              NULLIF(o.bagian_produser, 0),
              CASE
                WHEN COALESCE(tt.price, 0) > 0 THEN
                  (tt.price * GREATEST(1, COALESCE(o.quantity, 1)))
                  + ROUND((tt.price * GREATEST(1, COALESCE(o.quantity, 1))) * 0.10)::BIGINT
                ELSE
                  ROUND(COALESCE(NULLIF(o.total_bayar, 0), NULLIF(o.total_amount, 0), NULLIF(o.gross_amount, 0), 0) * (1.10 / 1.12))::BIGINT
              END
            )
          - COALESCE(
              NULLIF(o.biaya_aplikasi, 0),
              NULLIF(o.application_fee, 0),
              CASE
                WHEN COALESCE(tt.price, 0) > 0 THEN
                  ROUND((tt.price * GREATEST(1, COALESCE(o.quantity, 1))) * 0.02)::BIGINT
                ELSE
                  ROUND(COALESCE(NULLIF(o.total_bayar, 0), NULLIF(o.total_amount, 0), NULLIF(o.gross_amount, 0), 0) * (0.02 / 1.12))::BIGINT
              END
            )
        )
      END
    ), 0)
  INTO v_total_app, v_total_round
  FROM public.orders o
  LEFT JOIN public.ticket_tiers tt ON tt.id::TEXT = o.tier_id::TEXT
  WHERE UPPER(COALESCE(o.payment_status, '')) IN ('PAID', 'SETTLEMENT', 'CAPTURE');

  v_total_fee := v_total_app + v_total_round;

  SELECT COALESCE(SUM(amount), 0)
  INTO v_withdrawn
  FROM public.withdrawals
  WHERE (LOWER(COALESCE(role, '')) = 'admin' OR producer_id IS NULL)
    AND LOWER(COALESCE(status, '')) IN ('success', 'completed', 'settlement');

  SELECT COALESCE(SUM(amount), 0)
  INTO v_pending_wd
  FROM public.withdrawals
  WHERE (LOWER(COALESCE(role, '')) = 'admin' OR producer_id IS NULL)
    AND LOWER(COALESCE(status, '')) IN ('pending', 'processing');

  v_has_pending := v_pending_wd > 0;
  v_available := GREATEST(0, v_total_fee - v_withdrawn - v_pending_wd);

  IF v_total_fee > 0 THEN
    v_avail_app := ROUND((v_available::NUMERIC * v_total_app::NUMERIC) / v_total_fee::NUMERIC)::BIGINT;
    v_avail_round := GREATEST(0, v_available - v_avail_app);
  END IF;

  RETURN jsonb_build_object(
    'total_fee_collected',       v_total_fee,
    'available_fee_balance',     v_available,
    'total_fee_withdrawn',       v_withdrawn,
    'total_biaya_aplikasi',      v_total_app,
    'total_pembulatan',          v_total_round,
    'available_biaya_aplikasi',  v_avail_app,
    'available_pembulatan',      v_avail_round,
    'has_pending_withdrawal',    v_has_pending
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.calculate_admin_balance() TO anon, authenticated, service_role;

-- 8. Perbarui request_producer_withdrawal & request_producer_withdrawal_atomic
DROP FUNCTION IF EXISTS public.request_producer_withdrawal_atomic(UUID, BIGINT, TEXT, TEXT, TEXT, TEXT);
DROP FUNCTION IF EXISTS public.request_producer_withdrawal_atomic(TEXT, BIGINT, TEXT, TEXT, TEXT, TEXT);

CREATE OR REPLACE FUNCTION public.request_producer_withdrawal(
  p_producer_id    TEXT,
  p_amount         BIGINT,
  p_bank_name      TEXT,
  p_account_number TEXT,
  p_account_name   TEXT,
  p_concert_id     TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_bal            RECORD;
  v_available      BIGINT := 0;
  v_held           BIGINT := 0;
  v_ref_no         TEXT;
  v_withdrawal_id  TEXT;
  v_saldo_sebelum  BIGINT;
  v_saldo_setelah  BIGINT;
  v_prod_uuid      UUID;
BEGIN
  IF p_amount < 50000 THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'MINIMUM_AMOUNT',
      'message', 'Nominal penarikan minimum adalah Rp 50.000'
    );
  END IF;

  SELECT * INTO v_bal FROM public.calculate_promoter_balance(p_producer_id) LIMIT 1;
  v_available := COALESCE(v_bal.available_balance, 0);
  v_held := COALESCE(v_bal.held_balance, 0);

  IF COALESCE(v_bal.has_pending_withdrawal, false) THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'PENDING_WITHDRAWAL_EXISTS',
      'message', 'Masih ada penarikan dana yang sedang diproses. Mohon tunggu hingga selesai.'
    );
  END IF;

  IF p_amount > v_available THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'INSUFFICIENT_AVAILABLE_BALANCE',
      'message', 'Saldo tersedia tidak mencukupi (Tersedia: Rp ' || v_available || ').',
      'available_balance', v_available,
      'pending_balance', v_held
    );
  END IF;

  BEGIN
    v_prod_uuid := p_producer_id::UUID;
  EXCEPTION WHEN OTHERS THEN
    v_prod_uuid := NULL;
  END;

  v_saldo_sebelum := v_available;
  v_saldo_setelah := GREATEST(0, v_saldo_sebelum - p_amount);
  v_ref_no := 'WD-PRD-' || TO_CHAR(NOW(), 'YYYYMMDD') || '-' || UPPER(SUBSTRING(md5(random()::TEXT || clock_timestamp()::TEXT), 1, 8));
  v_withdrawal_id := 'wd_' || LOWER(SUBSTRING(md5(random()::TEXT || clock_timestamp()::TEXT), 1, 16));

  INSERT INTO public.withdrawals (
    id, reference_no, user_id, producer_id, role, concert_id,
    amount, bank_name, account_number, account_name, status, created_at, completed_at
  ) VALUES (
    v_withdrawal_id, v_ref_no, v_prod_uuid, v_prod_uuid, 'produser', p_concert_id,
    p_amount, p_bank_name, p_account_number, p_account_name, 'success', NOW(), NOW()
  );

  IF v_prod_uuid IS NOT NULL THEN
    INSERT INTO public.ledger (
      wallet_type, wallet_owner_id, transaksi_id, tipe, jumlah,
      saldo_setelah, keterangan, created_at
    ) VALUES (
      'produser', v_prod_uuid, v_ref_no, 'debit', p_amount,
      v_saldo_setelah, 'Penarikan dana produser: ' || v_ref_no || ' ke ' || p_bank_name || ' ' || p_account_number, NOW()
    );
  END IF;

  RETURN jsonb_build_object(
    'success',       true,
    'withdrawal_id', v_withdrawal_id,
    'reference_no',  v_ref_no,
    'amount',        p_amount,
    'saldo_setelah', v_saldo_setelah,
    'message',       'Penarikan dana Rp ' || p_amount || ' berhasil dan telah diteruskan ke rekening ' || p_bank_name || ' ' || p_account_number || '.'
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.request_producer_withdrawal_atomic(
  p_producer_id    TEXT,
  p_amount         BIGINT,
  p_bank_name      TEXT,
  p_account_number TEXT,
  p_account_name   TEXT,
  p_concert_id     TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  RETURN public.request_producer_withdrawal(
    p_producer_id, p_amount, p_bank_name, p_account_number, p_account_name, p_concert_id
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.request_producer_withdrawal(TEXT, BIGINT, TEXT, TEXT, TEXT, TEXT) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.request_producer_withdrawal_atomic(TEXT, BIGINT, TEXT, TEXT, TEXT, TEXT) TO anon, authenticated, service_role;

-- 9. Perbarui request_admin_withdrawal & request_admin_withdrawal_atomic
DROP FUNCTION IF EXISTS public.request_admin_withdrawal(UUID, BIGINT, TEXT, TEXT, TEXT);
DROP FUNCTION IF EXISTS public.request_admin_withdrawal(TEXT, BIGINT, TEXT, TEXT, TEXT);
DROP FUNCTION IF EXISTS public.request_admin_withdrawal_atomic(UUID, BIGINT, TEXT, TEXT, TEXT);
DROP FUNCTION IF EXISTS public.request_admin_withdrawal_atomic(TEXT, BIGINT, TEXT, TEXT, TEXT);

CREATE OR REPLACE FUNCTION public.request_admin_withdrawal(
  p_admin_id       TEXT,
  p_amount         BIGINT,
  p_bank_name      TEXT,
  p_account_number TEXT,
  p_account_name   TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_role           TEXT;
  v_balance        JSONB;
  v_available      BIGINT;
  v_ref_no         TEXT;
  v_withdrawal_id  TEXT;
  v_saldo_setelah  BIGINT;
  v_admin_uuid     UUID;
BEGIN
  IF p_amount < 50000 THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'MINIMUM_AMOUNT',
      'message', 'Nominal penarikan minimum adalah Rp 50.000'
    );
  END IF;

  SELECT role INTO v_role
  FROM public.profiles
  WHERE id::TEXT = COALESCE(NULLIF(p_admin_id, ''), auth.uid()::TEXT);

  IF v_role IS NULL OR LOWER(v_role) NOT IN ('admin', 'superadmin') THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'FORBIDDEN',
      'message', 'Akses ditolak: Hanya akun admin resmi yang dapat mengajukan penarikan fee.'
    );
  END IF;

  v_balance := public.calculate_admin_balance();
  v_available := (v_balance->>'available_fee_balance')::BIGINT;

  IF COALESCE((v_balance->>'has_pending_withdrawal')::BOOLEAN, false) THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'PENDING_WITHDRAWAL_EXISTS',
      'message', 'Masih ada permohonan penarikan admin yang sedang diproses.'
    );
  END IF;

  IF p_amount > v_available THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'INSUFFICIENT_BALANCE',
      'message', 'Saldo fee admin tidak mencukupi (Tersedia: Rp ' || v_available || ')',
      'available_balance', v_available
    );
  END IF;

  v_saldo_setelah := GREATEST(0, v_available - p_amount);
  v_ref_no := 'WD-ADM-' || TO_CHAR(NOW(), 'YYYYMMDD') || '-' || UPPER(SUBSTRING(md5(random()::TEXT || clock_timestamp()::TEXT), 1, 8));
  v_withdrawal_id := 'wd_adm_' || LOWER(SUBSTRING(md5(random()::TEXT || clock_timestamp()::TEXT), 1, 16));

  BEGIN
    v_admin_uuid := p_admin_id::UUID;
  EXCEPTION WHEN OTHERS THEN
    v_admin_uuid := auth.uid();
  END;

  INSERT INTO public.withdrawals (
    id, reference_no, user_id, producer_id, role,
    amount, bank_name, account_number, account_name, status, created_at, completed_at
  ) VALUES (
    v_withdrawal_id, v_ref_no, v_admin_uuid, NULL, 'admin',
    p_amount, p_bank_name, p_account_number, p_account_name, 'success', NOW(), NOW()
  );

  INSERT INTO public.ledger (
    wallet_type, wallet_owner_id, transaksi_id, tipe, jumlah,
    saldo_setelah, keterangan, created_at
  ) VALUES (
    'admin', NULL, v_ref_no, 'debit', p_amount,
    v_saldo_setelah, 'Penarikan fee admin: ' || v_ref_no || ' ke ' || p_bank_name || ' ' || p_account_number, NOW()
  );

  RETURN jsonb_build_object(
    'success',       true,
    'withdrawal_id', v_withdrawal_id,
    'reference_no',  v_ref_no,
    'amount',        p_amount,
    'saldo_setelah', v_saldo_setelah,
    'message',       'Penarikan fee admin Rp ' || p_amount || ' berhasil diproses ke rekening ' || p_bank_name || ' ' || p_account_number || '.'
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.request_admin_withdrawal_atomic(
  p_admin_id       TEXT,
  p_amount         BIGINT,
  p_bank_name      TEXT,
  p_account_number TEXT,
  p_account_name   TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  RETURN public.request_admin_withdrawal(
    p_admin_id, p_amount, p_bank_name, p_account_number, p_account_name
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.request_admin_withdrawal(TEXT, BIGINT, TEXT, TEXT, TEXT) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.request_admin_withdrawal_atomic(TEXT, BIGINT, TEXT, TEXT, TEXT) TO anon, authenticated, service_role;

NOTIFY pgrst, 'reload schema';
