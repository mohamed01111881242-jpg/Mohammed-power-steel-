-- Allow authorized platform support staff to read courier support conversations,
-- while keeping each courier limited to their own ticket.
CREATE OR REPLACE FUNCTION public.list_courier_support_messages(p_ticket_id uuid)
RETURNS TABLE(message_id uuid, sender_role text, body text, created_at timestamptz)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1
    FROM public.courier_support_tickets t
    WHERE t.id = p_ticket_id
      AND (
        t.courier_user_id = auth.uid()
        OR public.admin_check_platform_permission('support.read')
      )
  ) THEN
    RAISE EXCEPTION 'لا تملك صلاحية عرض هذه المحادثة' USING errcode = '42501';
  END IF;

  RETURN QUERY
  SELECT m.id, m.sender_role, m.body, m.created_at
  FROM public.courier_support_messages m
  WHERE m.ticket_id = p_ticket_id
  ORDER BY m.created_at;
END;
$function$;

REVOKE ALL ON FUNCTION public.list_courier_support_messages(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_courier_support_messages(uuid) TO authenticated, service_role;
