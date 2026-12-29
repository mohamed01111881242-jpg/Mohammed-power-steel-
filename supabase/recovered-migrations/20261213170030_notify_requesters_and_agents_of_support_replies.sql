-- Recovered verbatim from hosted Supabase migration history.
-- Original hosted version: 20261213170030
-- Original hosted name: 20261213180000_notify_requesters_and_agents_of_support_replies
-- Archived outside supabase/migrations to preserve history without replaying
-- this SQL under a different version number.

do $$
declare v_def text;v_old text;v_new text;
begin
 select pg_get_functiondef('public.support_reply_case(uuid,text,text,boolean)'::regprocedure) into v_def;
 v_old:='where id=p_case_id;'||chr(10)||'  return v_message_id;';
 v_new:='where id=p_case_id;'||chr(10)||
 '  if v_role in (''agent'',''supervisor'') and not coalesce(p_is_internal,false) then'||chr(10)||
 '    perform private.queue_maaref_notification(v_case.requester_user_id,''support_case_reply:''||v_message_id::text,''system'',''رد جديد من دعم معارف'',''تم الرد على تذكرتك: ''||left(trim(p_body),180),''app.html'',jsonb_build_object(''case_id'',p_case_id));'||chr(10)||
 '  elsif v_role=''requester'' and v_case.assigned_to is not null then'||chr(10)||
 '    perform private.queue_maaref_notification(v_case.assigned_to,''support_case_customer_reply:''||v_message_id::text,''system'',''رد جديد من صاحب التذكرة'',''تمت إضافة رد جديد إلى التذكرة: ''||left(trim(p_body),180),''support.html'',jsonb_build_object(''case_id'',p_case_id));'||chr(10)||
 '  end if;'||chr(10)||'  return v_message_id;';
 if position(v_old in v_def)=0 then raise exception 'Could not locate reply function insertion point';end if;
 v_def:=replace(v_def,v_old,v_new);
 execute v_def;
end $$;

