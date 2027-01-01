create or replace function public.assign_membership_code()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_code text;
begin
  if new.member_role = 'owner' then
    return new;
  end if;
  if new.member_code is null or btrim(new.member_code) = '' then
    loop
      v_code := 'MRF-' || upper(substr(encode(extensions.gen_random_bytes(5), 'hex'), 1, 10));
      exit when not exists (
        select 1 from public.memberships where member_code = v_code
      );
    end loop;
    new.member_code := v_code;
  end if;
  return new;
end;
$function$;