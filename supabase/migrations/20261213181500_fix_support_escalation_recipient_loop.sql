-- Fix PL/pgSQL record variable naming in the scheduled SLA escalation worker.
do $$
declare v_def text;
begin
 select pg_get_functiondef('private.escalate_overdue_support_cases()'::regprocedure) into v_def;
 v_def:=replace(v_def,'a record;','v_recipient record;');
 v_def:=replace(v_def,'for a in','for v_recipient in');
 v_def:=replace(v_def,'a.user_id::text','v_recipient.user_id::text');
 v_def:=replace(v_def,'(a.user_id,','(v_recipient.user_id,');
 execute v_def;
end $$;
