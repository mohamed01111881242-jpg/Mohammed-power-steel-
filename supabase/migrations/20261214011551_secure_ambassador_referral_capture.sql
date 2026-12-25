
create or replace function public.register_maaref_ambassador_referral(
  p_referral_code text,
  p_source text default 'signup'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := auth.uid();
  v_ambassador_id uuid;
  v_referral_id uuid;
begin
  if v_user_id is null then
    raise exception 'Authentication required';
  end if;

  select a.id into v_ambassador_id
  from public.maaref_ambassadors a
  where a.referral_code = upper(trim(coalesce(p_referral_code,'')))
    and a.status = 'active'
  limit 1;

  if v_ambassador_id is null then
    raise exception 'Referral code is invalid or inactive';
  end if;

  insert into public.maaref_ambassador_referrals
    (ambassador_id, referral_code, referred_user_id, source, status, registered_at)
  values
    (v_ambassador_id, upper(trim(p_referral_code)),
     v_user_id, left(coalesce(nullif(trim(p_source),''),'signup'),80),
     'registered', now())
  on conflict (referred_user_id) where referred_user_id is not null
  do nothing
  returning id into v_referral_id;

  if v_referral_id is null then
    select r.id into v_referral_id
    from public.maaref_ambassador_referrals r
    where r.referred_user_id = v_user_id
    limit 1;
  end if;

  return v_referral_id;
end;
$function$;

revoke all on function public.register_maaref_ambassador_referral(text,text) from public;
revoke all on function public.register_maaref_ambassador_referral(text,text) from anon;
grant execute on function public.register_maaref_ambassador_referral(text,text) to authenticated;
