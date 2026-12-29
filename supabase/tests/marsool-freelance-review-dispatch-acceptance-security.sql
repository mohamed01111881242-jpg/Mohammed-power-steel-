\set ON_ERROR_STOP on
begin;
do $test$
declare v_def text;
begin
  if to_regprocedure('public.marsool_admin_review_freelance_courier(uuid,text,text,text)') is null
     or to_regprocedure('public.marsool_support_offer_freelance_delivery(uuid,uuid,text)') is null
     or to_regprocedure('public.marsool_freelance_accept_offer(uuid,text)') is null then
    raise exception 'Marsool review/dispatch/accept RPCs are incomplete';
  end if;
  if has_function_privilege('anon','public.marsool_admin_review_freelance_courier(uuid,text,text,text)','EXECUTE')
     or has_function_privilege('anon','public.marsool_support_offer_freelance_delivery(uuid,uuid,text)','EXECUTE')
     or has_function_privilege('anon','public.marsool_freelance_accept_offer(uuid,text)','EXECUTE') then
    raise exception 'Anonymous execution must be denied';
  end if;
  if not has_function_privilege('authenticated','public.marsool_admin_review_freelance_courier(uuid,text,text,text)','EXECUTE')
     or not has_function_privilege('authenticated','public.marsool_support_offer_freelance_delivery(uuid,uuid,text)','EXECUTE')
     or not has_function_privilege('authenticated','public.marsool_freelance_accept_offer(uuid,text)','EXECUTE') then
    raise exception 'Authenticated RPC grants are missing';
  end if;
  if has_table_privilege('authenticated','public.marsool_courier_review_events','INSERT')
     or has_table_privilege('authenticated','public.marsool_courier_review_events','UPDATE')
     or has_table_privilege('authenticated','public.marsool_courier_review_events','DELETE') then
    raise exception 'Courier review event stream must be append-only and server-written';
  end if;

  select pg_get_functiondef('public.marsool_admin_review_freelance_courier(uuid,text,text,text)'::regprocedure) into v_def;
  if position('private.is_platform_admin' in v_def)=0
     or position('courier_kind' in v_def)=0
     or position('marsool_courier_review_events' in v_def)=0 then
    raise exception 'Admin review must require platform owner, freelance lane and append-only audit';
  end if;

  select pg_get_functiondef('public.marsool_support_offer_freelance_delivery(uuid,uuid,text)'::regprocedure) into v_def;
  if position('support.manage' in v_def)=0
     or position('approval_status' in v_def)=0
     or position('last_location_at' in v_def)=0
     or position('45 seconds' in v_def)=0
     or position('platform_courier' in v_def)>0
     or position('delivery_courier' in v_def)>0 then
    raise exception 'Dispatch offer must require support, approved online freelance courier and exclude legacy lanes';
  end if;

  select pg_get_functiondef('public.marsool_freelance_accept_offer(uuid,text)'::regprocedure) into v_def;
  if position('for update' in lower(v_def))=0
     or position('assignment_status' in v_def)=0
     or position('request_status' in v_def)=0
     or position('cancelled' in v_def)=0
     or position('freelance' in v_def)=0
     or position('another active offer or assignment' in lower(v_def))=0 then
    raise exception 'Acceptance must lock the request, claim one assignment and cancel competing offers';
  end if;
  if position('platform_courier' in v_def)>0 or position('delivery_courier' in v_def)>0 then
    raise exception 'Marsool acceptance must not touch restaurant-direct courier tables';
  end if;
end
$test$;
rollback;
