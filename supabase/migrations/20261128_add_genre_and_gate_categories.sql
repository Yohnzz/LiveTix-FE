-- =============================================================================
-- FEATURE: Genre Konser & Kategori Tiket per Gate
-- File: 20261128_add_genre_and_gate_categories.sql
-- Komponen:
--   1. Kolom gate_categories (JSONB) pada tabel concerts
--   2. Pastikan kolom category (genre) tersedia
--   3. RLS tetap mengikuti policy concerts yang ada
-- =============================================================================

-- 1. Kolom kategori tiket per gate (map gate -> daftar kategori tiket)
ALTER TABLE public.concerts
  ADD COLUMN IF NOT EXISTS gate_categories JSONB DEFAULT '{}'::jsonb;

-- 2. Pastikan kolom genre tersedia (sudah ada di sebagian besar migrasi, ini jaring pengaman)
ALTER TABLE public.concerts
  ADD COLUMN IF NOT EXISTS category TEXT DEFAULT 'Pop';

-- 3. Index untuk query berdasarkan genre
CREATE INDEX IF NOT EXISTS idx_concerts_category ON public.concerts(category);

-- 4. Verifikasi
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'concerts'
      AND column_name = 'gate_categories'
  ) THEN
    RAISE EXCEPTION 'Kolom gate_categories gagal ditambahkan';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'concerts'
      AND column_name = 'category'
  ) THEN
    RAISE EXCEPTION 'Kolom category gagal ditambahkan';
  END IF;

  RAISE NOTICE 'Migrasi OK: gate_categories & category tersedia';
END;
$$;
