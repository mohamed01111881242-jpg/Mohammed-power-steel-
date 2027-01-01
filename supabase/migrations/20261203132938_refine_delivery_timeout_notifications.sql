do $$
declare
  v_definition text;
begin
  v_definition := pg_get_functiondef('public.process_expired_delivery_dispatches()'::regprocedure);
  v_definition := replace(
    v_definition,
    'if exists(
        select 1 from public.delivery_assignment_events e
        where e.assignment_id=v_assignment_id
          and e.event_type=''automatic_company_reassignment''
      ) then',
    'if not exists(
        select 1 from public.maaref_notifications n
        where n.user_id=v_alt.courier_user_id
          and n.event_key=''courier-assignment:''||v_assignment_id::text
      ) then'
  );
  v_definition := replace(
    v_definition,
    'لم تقبل أي شركة توصيل الطلب خلال 90 دقيقة من إنشائه، لذلك ألغاه النظام تلقائيًا.',
    'لم يكتمل تنفيذ طلب التوصيل خلال 90 دقيقة من إنشائه، بعد انتهاء مهلة تعيين المندوب وإعادة عرض الطلب على الشركات؛ لذلك ألغاه النظام تلقائيًا.'
  );
  execute v_definition;
end $$;

update public.maaref_notifications
set body='لم يكتمل تنفيذ طلب التوصيل خلال 90 دقيقة من إنشائه، بعد انتهاء مهلة تعيين المندوب وإعادة عرض الطلب على الشركات؛ لذلك ألغاه النظام تلقائيًا.'
where event_key='delivery-request-auto-cancelled:d19b4ff2-9c44-42bd-9032-da66419934b9';