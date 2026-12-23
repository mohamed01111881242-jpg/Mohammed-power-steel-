-- Fix scoped staff lookup for assignment; expose only eligible colleagues inside the same support scope.
begin;
create or replace function public.commercial_support_list_staff(p_case_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_case commercial.support_cases%rowtype;v_level smallint;v_result jsonb;
begin
 if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
 select * into v_case from commercial.support_cases where id=p_case_id;
 if not found or not private.commercial_support_can_access_case(p_case_id) then raise exception 'support case access denied' using errcode='42501'; end if;
 select support_level into v_level from commercial.support_staff where user_id=auth.uid() and is_active and 'assign'=any(capabilities);
 if coalesce(v_level,0)<2 then raise exception 'assignment requires level 2/3 and assign permission' using errcode='42501'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('user_id',s.user_id,'support_level',s.support_level) order by s.support_level,s.created_at),'[]'::jsonb)
 into v_result from commercial.support_staff s
 where s.is_active and 'view'=any(s.capabilities)
 and (s.scope_type='all'
   or (s.scope_type='tenant' and v_case.target_type='tenant' and s.scope_id=v_case.tenant_id)
   or (s.scope_type='reseller' and v_case.target_type='reseller' and s.scope_id=v_case.reseller_id));
 return v_result;
end $$;
revoke all on function public.commercial_support_list_staff(uuid) from public,anon,authenticated;
grant execute on function public.commercial_support_list_staff(uuid) to authenticated;
commit;
