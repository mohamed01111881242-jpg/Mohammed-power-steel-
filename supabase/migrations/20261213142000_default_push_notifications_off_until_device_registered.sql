-- A push preference must not default to enabled before any device has subscribed.
ALTER TABLE public.maaref_notification_preferences
  ALTER COLUMN push_enabled SET DEFAULT false;
