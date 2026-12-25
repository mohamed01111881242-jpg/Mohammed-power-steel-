
create or replace function public.decide_ai_action_approval(
  p_approval_id uuid, p_decision text, p_note text default null
)
returns jsonb language plpgsql security invoker set search_path = ''
as $$
declare v_approval public.ai_action_approvals%rowtype;
begin
  if auth.uid() is null or not private.is_platform_admin() then
    raise exception 'غير مصرح: صلاحية مدير المنصة مطلوبة' using errcode = '42501';
  end if;
  if p_decision not in ('approved','rejected') then
    raise exception 'قرار غير صالح' using errcode = '22023';
  end if;
  if p_note is not null and char_length(p_note) > 1000 then
    raise exception 'الملاحظة أطول من المسموح' using errcode = '22023';
  end if;
  update public.ai_action_approvals
     set status = p_decision,
         decision_note = nullif(trim(coalesce(p_note,'')), ''),
         decided_by = auth.uid(), decided_at = now()
   where id = p_approval_id and status = 'pending'
   returning * into v_approval;
  if not found then
    raise exception 'طلب الموافقة غير موجود أو سبق اتخاذ قرار بشأنه' using errcode = 'P0002';
  end if;
  update public.ai_action_log set status = p_decision
   where id = v_approval.action_log_id and status = 'awaiting_approval';
  return jsonb_build_object('success',true,'approval_id',v_approval.id,'status',v_approval.status,'decided_at',v_approval.decided_at);
end;
$$;
grant update (status) on public.ai_action_log to authenticated;
grant update (status, decision_note, decided_by, decided_at) on public.ai_action_approvals to authenticated;
revoke all on function public.decide_ai_action_approval(uuid,text,text) from public, anon;
grant execute on function public.decide_ai_action_approval(uuid,text,text) to authenticated;
