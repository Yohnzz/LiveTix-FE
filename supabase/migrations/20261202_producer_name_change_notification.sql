-- Notifikasi pengajuan perubahan nama Produser ke Admin, serta notifikasi
-- persetujuan/penolakan perubahan nama ke Produser.
--
-- Trigger lama hanya memberi notifikasi Admin saat INSERT pengajuan baru dan
-- tidak membedakan approval perubahan nama dari approval akun biasa.

CREATE OR REPLACE FUNCTION public.notify_promoter_status_changes()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  recipient_id UUID;
  new_status TEXT;
  old_status TEXT;
  producer_name TEXT;
  pending_name TEXT;
  old_pending_name TEXT;
  change_status TEXT;
BEGIN
  recipient_id := NULL;
  IF COALESCE(NEW.user_id, '') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
    recipient_id := NEW.user_id::UUID;
  ELSIF NEW.id ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
    recipient_id := NEW.id::UUID;
  END IF;
  new_status := LOWER(BTRIM(COALESCE(NEW.approval_status, '')));
  old_status := CASE WHEN TG_OP = 'UPDATE'
    THEN LOWER(BTRIM(COALESCE(OLD.approval_status, '')))
    ELSE ''
  END;
  producer_name := COALESCE(NULLIF(NEW.company_name, ''), 'Produser');
  pending_name := NULLIF(BTRIM(COALESCE(NEW.pending_name, '')), '');
  old_pending_name := CASE WHEN TG_OP = 'UPDATE'
    THEN NULLIF(BTRIM(COALESCE(OLD.pending_name, '')), '')
    ELSE NULL
  END;
  change_status := LOWER(BTRIM(COALESCE(NEW.profile_change_status, '')));

  IF TG_OP = 'INSERT' AND new_status IN ('pending', 'unverified') THEN
    PERFORM public.create_role_notifications(
      'admin',
      'producer-application:' || NEW.id::TEXT,
      'Pengajuan produser baru',
      producer_name || ' mengajukan verifikasi akun produser.',
      'approval',
      'producer',
      NEW.id::TEXT
    );
  END IF;

  -- Pengajuan perubahan nama dari Produser (hanya saat nama pending berubah).
  IF TG_OP = 'UPDATE'
     AND pending_name IS NOT NULL
     AND old_pending_name IS DISTINCT FROM pending_name THEN
    PERFORM public.create_role_notifications(
      'admin',
      'producer-name-change:' || NEW.id::TEXT || ':' || pending_name,
      'Pengajuan ubah nama produser',
      producer_name || ' mengajukan perubahan nama menjadi ' || pending_name || '.',
      'approval',
      'producer',
      NEW.id::TEXT,
      jsonb_build_object(
        'old_name', producer_name,
        'pending_name', pending_name
      )
    );
  END IF;

  IF new_status IN ('approved', 'rejected', 'nonaktif')
     AND old_status IS DISTINCT FROM new_status THEN
    PERFORM public.create_notification(
      recipient_id,
      'producer-status:' || NEW.id::TEXT || ':' || new_status || ':' ||
        COALESCE(NEW.updated_at::TEXT, NOW()::TEXT),
      CASE
        WHEN new_status = 'approved' AND old_pending_name IS NOT NULL
             AND change_status = 'rejected'
          THEN 'Perubahan nama produser ditolak'
        WHEN new_status = 'approved' AND old_pending_name IS NOT NULL
          THEN 'Perubahan nama produser disetujui'
        WHEN new_status = 'approved' THEN 'Akun produser disetujui'
        WHEN new_status = 'rejected' THEN 'Pengajuan produser ditolak'
        ELSE 'Akun produser dinonaktifkan'
      END,
      CASE
        WHEN new_status = 'approved' AND old_pending_name IS NOT NULL
             AND change_status = 'rejected'
          THEN 'Perubahan nama produser menjadi "' || old_pending_name ||
            '" ditolak. Alasan: ' ||
            COALESCE(NULLIF(NEW.rejection_reason, ''), 'Silakan periksa kembali data Anda.')
        WHEN new_status = 'approved' AND old_pending_name IS NOT NULL
          THEN 'Perubahan nama produser menjadi "' || old_pending_name ||
            '" telah disetujui Admin.'
        WHEN new_status = 'approved'
          THEN 'Akun produser Anda telah disetujui.'
        WHEN new_status = 'rejected'
          THEN COALESCE(NULLIF(NEW.rejection_reason, ''), 'Silakan periksa kembali data pengajuan Anda.')
        ELSE COALESCE(NULLIF(NEW.deactivation_reason, ''), 'Silakan hubungi Admin untuk informasi lebih lanjut.')
      END,
      'approval',
      'producer',
      NEW.id::TEXT
    );
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS notifications_promoter_status_changes ON public.promoter_profiles;
CREATE TRIGGER notifications_promoter_status_changes
  AFTER INSERT OR UPDATE OF approval_status, rejection_reason,
    deactivation_reason, pending_name, profile_change_status
  ON public.promoter_profiles
  FOR EACH ROW EXECUTE FUNCTION public.notify_promoter_status_changes();
