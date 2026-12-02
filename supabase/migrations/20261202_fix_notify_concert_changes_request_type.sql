-- Perbaikan error: record "old" has no field "request_type" (SQLSTATE 42703).
-- Tabel public.concerts tidak memiliki kolom request_type; status pengajuan edit
-- disimpan pada kolom pending_edit_payload dan approval_status = 'pending_edit'.
-- Fungsi ini menggantikan versi 20261201_suppress_edit_concert_user_notif.sql
-- agar setiap UPDATE konser (termasuk ACC edit oleh Admin) tidak lagi gagal.

CREATE OR REPLACE FUNCTION public.notify_concert_changes()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  new_status TEXT;
  old_status TEXT;
  request_status TEXT;
  old_request_status TEXT;
  old_publication_status TEXT;
  is_edit_approval BOOLEAN;
  event_key TEXT;
  v_concert_title TEXT;
BEGIN
  new_status := LOWER(BTRIM(COALESCE(NEW.approval_status, NEW.status, '')));
  old_status := CASE WHEN TG_OP = 'UPDATE'
    THEN LOWER(BTRIM(COALESCE(OLD.approval_status, OLD.status, '')))
    ELSE '' END;
  old_publication_status := CASE WHEN TG_OP = 'UPDATE'
    THEN LOWER(BTRIM(COALESCE(OLD.status, '')))
    ELSE '' END;
  request_status := LOWER(BTRIM(COALESCE(NEW.cancellation_status, '')));
  old_request_status := CASE WHEN TG_OP = 'UPDATE'
    THEN LOWER(BTRIM(COALESCE(OLD.cancellation_status, '')))
    ELSE '' END;

  is_edit_approval := TG_OP = 'UPDATE' AND (
    OLD.pending_edit_payload IS NOT NULL
    OR LOWER(BTRIM(COALESCE(OLD.approval_status, ''))) = 'pending_edit'
    OR old_publication_status = 'published'
  );

  v_concert_title := COALESCE(NULLIF(NEW.title, ''), 'Konser');
  event_key := 'concert:' || NEW.id::TEXT;

  -- 1. Notifikasi ke Admin saat konser baru didaftarkan
  IF TG_OP = 'INSERT' AND new_status IN ('pending', 'pending_create') THEN
    PERFORM public.create_role_notifications(
      'admin',
      event_key || ':submitted',
      'Pengajuan konser baru',
      v_concert_title || ' menunggu persetujuan Admin.',
      'approval',
      'concert',
      NEW.id::TEXT
    );
  END IF;

  -- 2. Notifikasi ke Semua User HANYA saat konser pertama kali dipublikasikan (bukan hasil ACC edit)
  IF NOT is_edit_approval AND (
      (TG_OP = 'INSERT' AND
        (new_status IN ('approved', 'published') OR LOWER(COALESCE(NEW.status, '')) = 'published'))
      OR (TG_OP = 'UPDATE' AND
        ((old_status NOT IN ('approved', 'published') AND new_status IN ('approved', 'published'))
         OR (old_publication_status <> 'published'
             AND LOWER(COALESCE(NEW.status, '')) = 'published')))
    ) THEN
    PERFORM public.create_role_notifications(
      'user',
      event_key || ':new-concert',
      'Konser baru di LiveTix',
      v_concert_title || ' baru saja ditambahkan. Lihat detail konser dan tiketnya.',
      'concert',
      'concert',
      NEW.id::TEXT,
      jsonb_build_object('starts_at', NEW.starts_at)
    );
  END IF;

  -- 3. Notifikasi ke Produser saat konser disetujui / ditolak
  IF TG_OP = 'UPDATE' AND old_status IS DISTINCT FROM new_status
     AND new_status IN ('approved', 'published', 'rejected', 'ditolak') THEN
    IF NEW.producer_id IS NOT NULL THEN
      PERFORM public.create_notification(
        NEW.producer_id::TEXT,
        event_key || ':status:' || new_status || CASE WHEN is_edit_approval THEN ':edit:' || EXTRACT(EPOCH FROM NOW())::BIGINT::TEXT ELSE '' END,
        CASE WHEN new_status IN ('approved', 'published')
          THEN (CASE WHEN is_edit_approval THEN 'Perubahan konser disetujui' ELSE 'Konser disetujui' END)
          ELSE 'Pengajuan konser ditolak'
        END,
        CASE WHEN new_status IN ('approved', 'published')
          THEN (CASE WHEN is_edit_approval
                  THEN 'Perubahan detail konser ' || v_concert_title || ' telah disetujui dan diperbarui.'
                  ELSE v_concert_title || ' telah disetujui dan siap dipublikasikan.'
                END)
          ELSE v_concert_title || ' ditolak. Periksa catatan pada detail konser.'
        END,
        'approval',
        'concert',
        NEW.id::TEXT
      );
    END IF;

    -- Hanya kirim notifikasi konser baru ke User jika BUKAN hasil ACC edit konser
    IF NOT is_edit_approval AND new_status IN ('approved', 'published') THEN
      PERFORM public.create_role_notifications(
        'user',
        event_key || ':new-concert',
        'Konser baru di LiveTix',
        v_concert_title || ' baru saja ditambahkan. Lihat detail konser dan tiketnya.',
        'concert',
        'concert',
        NEW.id::TEXT,
        jsonb_build_object('starts_at', NEW.starts_at)
      );
    END IF;
  END IF;

  -- 4. Notifikasi ke Admin saat produser mengajukan pembatalan konser
  IF TG_OP = 'UPDATE' AND request_status = 'pending'
     AND old_request_status IS DISTINCT FROM request_status THEN
    PERFORM public.create_role_notifications(
      'admin',
      event_key || ':cancellation-request',
      'Pengajuan pembatalan konser',
      v_concert_title || ' menunggu persetujuan pembatalan.',
      'approval',
      'concert',
      NEW.id::TEXT
    );
  END IF;

  -- 5. Notifikasi ke Pemegang Tiket saat konser dibatalkan
  IF TG_OP = 'UPDATE' AND LOWER(COALESCE(NEW.status, '')) = 'cancelled'
     AND LOWER(COALESCE(OLD.status, '')) IS DISTINCT FROM 'cancelled' THEN
    INSERT INTO public.notifications (
      user_id, title, body, category, target_kind, target_id, data, dedupe_key
    )
    SELECT
      t.user_id::UUID,
      'Konser dibatalkan',
      v_concert_title || ' dibatalkan. Tiket ' ||
        COALESCE(NULLIF(t.ticket_code, ''), t.id::TEXT) ||
        ' dapat diajukan refund.',
      'ticket',
      'ticket',
      t.id::TEXT,
      jsonb_build_object(
        'action', 'request_refund',
        'ticket_id', t.id::TEXT,
        'concert_id', NEW.id::TEXT
      ),
      'concert:' || NEW.id::TEXT || ':cancelled:ticket:' || t.id::TEXT
    FROM public.tickets t
    WHERE t.concert_id::TEXT = NEW.id::TEXT
      AND t.user_id IS NOT NULL
      AND t.user_id ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
      AND LOWER(COALESCE(t.status, '')) IN (
        'aktif', 'active', 'paid', 'dibatalkan', 'cancelled', 'canceled'
      )
    ON CONFLICT (dedupe_key) DO NOTHING;
  END IF;

  RETURN NEW;
END;
$$;
