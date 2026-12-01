-- Fix error 42501: permission denied for table notifications saat aplikasi mencatat notifikasi ke database
BEGIN;

GRANT INSERT ON TABLE public.notifications TO authenticated;

DROP POLICY IF EXISTS "Users insert their notifications" ON public.notifications;
CREATE POLICY "Users insert their notifications"
  ON public.notifications
  FOR INSERT
  TO authenticated
  WITH CHECK (user_id = auth.uid());

COMMIT;
