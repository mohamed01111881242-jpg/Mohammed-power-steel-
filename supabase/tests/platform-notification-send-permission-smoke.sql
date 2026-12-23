-- Disposable smoke test for the dedicated platform notification-send permission.
\set ON_ERROR_STOP on

CREATE SCHEMA IF NOT EXISTS private;
CREATE TABLE public.platform_admin_staff (
  user_id uuid PRIMARY KEY,
  permissions text[] NOT NULL DEFAULT '{}',
  CONSTRAINT platform_admin_staff_permissions_allowed CHECK (
    permissions <@ ARRAY[
      'users.read','users.review','organizations.read','organizations.moderate',
      'requests.read','requests.review','subscriptions.read','subscriptions.manage',
      'finance.read','finance.manage','delivery.read','delivery.manage',
      'ai.read','ai.manage','reports.read','settings.read'
    ]::text[]
  )
);

CREATE FUNCTION private.has_platform_permission(p_permission text) RETURNS boolean
LANGUAGE sql STABLE AS $stub$ SELECT p_permission = 'notifications.send' $stub$;

CREATE FUNCTION public.admin_set_platform_staff(p_user_id uuid,p_permissions text[],p_is_active boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql AS $stub$
DECLARE
  v_allowed constant text[] := ARRAY[
    'users.read','users.review','organizations.read','organizations.moderate',
    'requests.read','requests.review','subscriptions.read','subscriptions.manage',
    'finance.read','finance.manage','delivery.read','delivery.manage',
    'ai.read','ai.manage','reports.read','settings.read'
  ]::text[];
BEGIN
  RETURN jsonb_build_object('allowed',v_allowed,'user_id',p_user_id,'active',p_is_active);
END;
$stub$;

CREATE FUNCTION public.admin_send_platform_notification(p_target_type text,p_user_id uuid,p_sector text,p_title text,p_body text,p_target_path text,p_channels text[])
RETURNS jsonb LANGUAGE plpgsql AS $stub$
BEGIN
  IF NOT coalesce(private.has_platform_permission('reports.read'),false) THEN
    RAISE EXCEPTION 'not authorized';
  END IF;
  RETURN '{}'::jsonb;
END;
$stub$;

\ir ../proposed/20261223_platform_notification_send_permission.sql

DO $assert$
DECLARE v_def text;
BEGIN
  INSERT INTO public.platform_admin_staff(user_id,permissions)
  VALUES('10000000-0000-0000-0000-000000000001',ARRAY['notifications.send']);
  BEGIN
    INSERT INTO public.platform_admin_staff(user_id,permissions)
    VALUES('10000000-0000-0000-0000-000000000002',ARRAY['not-a-real-permission']);
    RAISE EXCEPTION 'Unsupported permission unexpectedly passed';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  SELECT pg_get_functiondef('public.admin_set_platform_staff(uuid,text[],boolean)'::regprocedure) INTO v_def;
  IF position('notifications.send' in v_def)=0 THEN
    RAISE EXCEPTION 'Staff permission allowlist was not extended';
  END IF;
  SELECT pg_get_functiondef('public.admin_send_platform_notification(text,uuid,text,text,text,text,text[])'::regprocedure) INTO v_def;
  IF position('notifications.send' in v_def)=0 OR position('reports.read' in v_def)>0 THEN
    RAISE EXCEPTION 'Notification sender capability was not isolated';
  END IF;
END
$assert$;

DROP FUNCTION public.admin_set_platform_staff(uuid,text[],boolean);
DROP FUNCTION public.admin_send_platform_notification(text,uuid,text,text,text,text,text[]);
DROP FUNCTION private.has_platform_permission(text);
DROP TABLE public.platform_admin_staff;
DROP SCHEMA private;
