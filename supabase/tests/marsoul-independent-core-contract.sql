-- Contract checks for the isolated Marsoul lane. Run only on disposable PostgreSQL.
begin;

do $test$
declare
  v_name text;
  v_proc regprocedure;
  v_expected text[] := array[
    'marsoul_courier_profiles','marsoul_courier_presence','marsoul_pricing_rules',
    'marsoul_settings','marsoul_jobs','marsoul_delivery_assignments',
    'marsoul_delivery_events','marsoul_courier_wallet_ledger',
    'marsoul_platform_wallet_ledger','marsoul_courier_payout_requests','marsoul_courier_documents',
    'marsoul_partner_assists'
  ];
  v_functions text[] := array[
    'public.marsoul_submit_courier_application(text,text,text,text[],jsonb)',
    'public.marsoul_admin_list_courier_documents(uuid)',
    'public.marsoul_admin_review_courier_documents(uuid,text,text)',
    'public.marsoul_get_my_profile()',
    'public.marsoul_customer_list_pending_fees()',
    'public.marsoul_customer_approve_fee(uuid,numeric)',
    'public.marsoul_admin_review_courier(uuid,text,text)',
    'public.marsoul_set_presence(boolean,double precision,double precision,text,text)',
    'public.marsoul_admin_create_job(uuid)',
    'public.marsoul_admin_save_pricing_rule(integer,text,numeric,numeric,numeric,timestamp with time zone)',
    'public.marsoul_admin_set_incentive(numeric)',
    'public.marsoul_admin_offer_job(uuid,uuid)',
    'public.marsoul_list_my_offers()',
    'public.marsoul_respond_to_offer(uuid,boolean)',
    'public.marsoul_get_my_job_route(uuid)',
    'public.marsoul_update_job_status(uuid,text)',
    'public.marsoul_get_my_wallet_summary()',
    'public.marsoul_request_payout(numeric,text,text,text)',
    'public.marsoul_admin_review_payout(uuid,text,text)',
    'public.marsoul_admin_list_jobs()',
    'public.marsoul_admin_list_unassigned_requests()',
    'public.marsoul_admin_list_couriers()',
    'public.marsoul_admin_list_payouts()',
    'public.marsoul_admin_post_courier_ledger_entry(uuid,text,text,numeric,text,text)',
    'public.marsoul_customer_issue_delivery_code(uuid)',
    'public.marsoul_customer_list_active_deliveries()',
    'public.marsoul_courier_submit_delivery_proof(uuid,text,numeric,numeric)',
    'public.marsoul_courier_pay_restaurant(uuid)',
    'public.marsoul_restaurant_list_pending_cod_remittances()',
    'public.marsoul_restaurant_confirm_cod_remittance(uuid)',
    'public.marsoul_admin_create_partner_assist(uuid,uuid,numeric)',
    'public.marsoul_customer_list_partner_assists()',
    'public.marsoul_customer_review_partner_assist(uuid,text)',
    'public.marsoul_partner_list_assists()',
    'public.marsoul_partner_respond_to_assist(uuid,boolean)',
    'public.marsoul_admin_confirm_partner_assist_payment(uuid,text)',
    'public.marsoul_partner_get_assist_details(uuid)',
    'public.marsoul_partner_complete_assist(uuid)',
    'public.marsoul_admin_list_partner_assists()'
  ];
begin
  foreach v_name in array v_expected loop
    if to_regclass('public.'||v_name) is null then
      raise exception 'Missing Marsoul table: %',v_name;
    end if;
    if not (select relrowsecurity from pg_class where oid=to_regclass('public.'||v_name)) then
      raise exception 'RLS is not enabled on %',v_name;
    end if;
    if has_table_privilege('anon','public.'||v_name,'select') or
       has_table_privilege('authenticated','public.'||v_name,'select') or
       has_table_privilege('authenticated','public.'||v_name,'insert') or
       has_table_privilege('authenticated','public.'||v_name,'update') or
       has_table_privilege('authenticated','public.'||v_name,'delete') then
      raise exception 'Direct table access must remain revoked for %',v_name;
    end if;
  end loop;

  foreach v_name in array v_functions loop
    v_proc:=to_regprocedure(v_name);
    if v_proc is null then raise exception 'Missing Marsoul RPC: %',v_name; end if;
    if not has_function_privilege('authenticated',v_proc,'execute') then
      raise exception 'Authenticated role cannot execute expected RPC %',v_name;
    end if;
    if has_function_privilege('anon',v_proc,'execute') or exists (
      select 1 from pg_proc p
      cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) acl
      where p.oid=v_proc and acl.grantee=0 and acl.privilege_type='EXECUTE'
    ) then
      raise exception 'Anonymous or PUBLIC execution remains on %',v_name;
    end if;
  end loop;

  if has_function_privilege('authenticated','public.marsoul_register_courier(text,text,text,text[])','execute') then
    raise exception 'Legacy profile-only registration RPC must be revoked';
  end if;

  if not exists(
    select 1 from storage.buckets
    where id='marsoul-courier-documents' and public=false and file_size_limit=5242880
  ) then
    raise exception 'Marsoul courier document bucket must remain private and capped at 5 MiB';
  end if;
  if not exists(
    select 1 from pg_policies
    where schemaname='storage' and tablename='objects'
      and policyname='marsoul_courier_docs_read_own_or_admin'
  ) then
    raise exception 'Private courier document read policy is missing';
  end if;
  if position('email_confirmed_at' in lower(pg_get_functiondef(
    'public.marsoul_submit_courier_application(text,text,text,text[],jsonb)'::regprocedure
  )))=0 then
    raise exception 'Courier application must require a confirmed Auth email';
  end if;

  if exists (
    select 1 from pg_constraint c
    join pg_class src on src.oid=c.conrelid
    join pg_class dst on dst.oid=c.confrelid
    join pg_namespace n on n.oid=src.relnamespace
    where n.nspname='public' and src.relname like 'marsoul_%'
      and dst.relname like 'platform_courier_%'
  ) then
    raise exception 'Marsoul must not reference platform courier tables';
  end if;

  if (select count(*) from public.marsoul_pricing_rules where is_active) <> 2 then
    raise exception 'Expected exactly two active initial Marsoul tariffs';
  end if;
  if not exists(select 1 from public.marsoul_pricing_rules where trip_type='intra_city' and price_per_km_egp=8 and base_fee_egp=0) then
    raise exception 'Initial intra-city tariff is not 8 EGP/km with zero base';
  end if;
  if not exists(select 1 from public.marsoul_pricing_rules where trip_type='inter_city' and price_per_km_egp=12 and base_fee_egp=0) then
    raise exception 'Initial inter-city tariff is not 12 EGP/km with zero base';
  end if;
  if not exists(select 1 from public.marsoul_settings where setting_key='courier_incentive_per_delivered_order_egp' and numeric_value=4) then
    raise exception 'Initial completion incentive must be 4 EGP';
  end if;

  if not exists (
    select 1 from information_schema.columns
    where table_schema='public' and table_name='marsoul_jobs' and column_name='quote_valid'
  ) then raise exception 'Marsoul quote validity guard is missing'; end if;
  if not exists (
    select 1 from information_schema.columns
    where table_schema='public' and table_name='marsoul_jobs' and column_name='route_change_delta_fee_egp'
  ) or not exists (
    select 1 from information_schema.columns
    where table_schema='public' and table_name='marsoul_jobs' and column_name='previous_approved_fee_egp'
  ) then raise exception 'Marsoul incremental route repricing fields are missing'; end if;
  if not exists (
    select 1 from pg_trigger where tgname='marsoul_guard_customer_route_change' and not tgisinternal
  ) then raise exception 'Marsoul route-change invalidation trigger is missing'; end if;

  if not exists (
    select 1 from information_schema.columns where table_schema='public' and table_name='marsoul_jobs' and column_name='delivery_proof_code_hash'
  ) or not exists (
    select 1 from information_schema.columns where table_schema='public' and table_name='marsoul_jobs' and column_name='customer_delivery_confirmed_at'
  ) then raise exception 'Customer delivery proof fields are missing'; end if;
  -- COD snapshots, prepayment and restaurant remittance must be isolated and callable only by authenticated roles.
  if not exists (
    select 1 from information_schema.columns where table_schema='public' and table_name='marsoul_jobs'
      and column_name='cod_order_total_egp'
  ) or not exists (
    select 1 from information_schema.columns where table_schema='public' and table_name='marsoul_jobs'
      and column_name='restaurant_paid_at'
  ) or not exists (
    select 1 from information_schema.columns where table_schema='public' and table_name='marsoul_jobs'
      and column_name='restaurant_cod_confirmed_at'
  ) then
    raise exception 'Marsoul COD snapshot and restaurant confirmation fields are missing';
  end if;
  if not exists (
    select 1 from pg_trigger where tgname='marsoul_capture_cod_snapshot' and not tgisinternal
  ) then raise exception 'Marsoul immutable COD snapshot trigger is missing'; end if;
  if position('restaurant_payment' in pg_get_constraintdef((
    select oid from pg_constraint where conname='marsoul_courier_wallet_ledger_entry_type_check'
  )))=0 then
    raise exception 'Restaurant payment ledger entry type is missing';
  end if;
  if position('account_type=''custody''' in lower(pg_get_functiondef(
    'public.marsoul_courier_pay_restaurant(uuid)'::regprocedure
  )))=0 or position('v_custody<v_job.cod_order_total_egp' in lower(pg_get_functiondef(
    'public.marsoul_courier_pay_restaurant(uuid)'::regprocedure
  )))=0 then
    raise exception 'Restaurant payment must be debited from custody with an insufficient-balance guard';
  end if;
  if position('restaurant_paid_at is null' in lower(pg_get_functiondef(
    'public.marsoul_update_job_status(uuid,text)'::regprocedure
  )))=0 then
    raise exception 'Food order pickup must be blocked until restaurant payment';
  end if;
  if position('collection_due' in lower(pg_get_functiondef(
    'public.marsoul_courier_submit_delivery_proof(uuid,text,numeric,numeric)'::regprocedure
  )))=0 or position('cod_order_total_egp' in lower(pg_get_functiondef(
    'public.marsoul_courier_submit_delivery_proof(uuid,text,numeric,numeric)'::regprocedure
  )))=0 then
    raise exception 'COD delivery proof must book custody and restaurant remittance debt';
  end if;
  if position('member_role in (''owner'',''admin'',''manager'')' in lower(pg_get_functiondef(
    'public.marsoul_restaurant_confirm_cod_remittance(uuid)'::regprocedure
  )))=0 or position('collection_remitted' in lower(pg_get_functiondef(
    'public.marsoul_restaurant_confirm_cod_remittance(uuid)'::regprocedure
  )))=0 then
    raise exception 'Restaurant remittance confirmation must be tenant-scoped and close collection debt';
  end if;

  if position('customer_approved_fee_egp=null' in lower(pg_get_functiondef(
    'public.marsoul_restaurant_review_price(uuid,boolean)'::regprocedure
  )))=0 or position('awaiting_customer_approval' in lower(pg_get_functiondef(
    'public.marsoul_restaurant_review_price(uuid,boolean)'::regprocedure
  )))=0 then
    raise exception 'Restaurant acceptance of a courier counteroffer must still require customer approval';
  end if;
  if position('customer_approved_courier_price' in lower(pg_get_functiondef(
    'public.marsoul_customer_approve_fee(uuid,numeric)'::regprocedure
  )))=0 or position('status=''assigned''' in lower(pg_get_functiondef(
    'public.marsoul_customer_approve_fee(uuid,numeric)'::regprocedure
  )))=0 then
    raise exception 'Customer approval must be the step that accepts the courier counteroffer';
  end if;

  if position('marsoul_auto_dispatch_approved_job' in lower(pg_get_functiondef(
    'public.marsoul_customer_approve_fee(uuid,numeric)'::regprocedure
  )))=0 or position('auto_geo_offer_created' in lower(pg_get_functiondef(
    'public.marsoul_auto_dispatch_approved_job(uuid)'::regprocedure
  )))=0 or position('limit 10' in lower(pg_get_functiondef(
    'public.marsoul_auto_dispatch_approved_job(uuid)'::regprocedure
  )))=0 or position('v_live_offers+v_created>=3' in lower(pg_get_functiondef(
    'public.marsoul_auto_dispatch_approved_job(uuid)'::regprocedure
  )))=0 then
    raise exception 'Customer-approved non-restaurant jobs must automatically offer to nearest eligible couriers';
  end if;
  if has_function_privilege('authenticated','public.marsoul_auto_dispatch_approved_job(uuid)','execute') then
    raise exception 'Internal automatic dispatch helper must not be directly executable by clients';
  end if;

  if not exists (
    select 1 from pg_indexes where schemaname='public' and indexname='marsoul_one_live_assignment_per_job'
  ) or not exists (
    select 1 from pg_indexes where schemaname='public' and indexname='marsoul_one_live_offer_per_job_courier'
  ) then
    raise exception 'Missing concurrency guard indexes';
  end if;
  if position('p_next_status=''delivered''' in pg_get_functiondef('public.marsoul_update_job_status(uuid,text)'::regprocedure))=0 then
    raise exception 'Courier status RPC must block unverified direct delivery completion';
  end if;

  -- Inspect the critical proof/collection guards in the deployed function definitions.
  -- These checks complement the migration replay; they do not replace runtime integration tests.
  if position('customer_user_id=v_user' in lower(pg_get_functiondef(
    'public.marsoul_customer_issue_delivery_code(uuid)'::regprocedure
  )))=0 then
    raise exception 'Customer delivery code must be restricted to the owning customer';
  end if;

  if position('extensions.crypt' in lower(pg_get_functiondef(
    'public.marsoul_customer_issue_delivery_code(uuid)'::regprocedure
  )))=0 or position('extensions.gen_random_bytes' in lower(pg_get_functiondef(
    'public.marsoul_customer_issue_delivery_code(uuid)'::regprocedure
  )))=0 or position('extensions.crypt' in lower(pg_get_functiondef(
    'public.marsoul_courier_submit_delivery_proof(uuid,text,numeric,numeric)'::regprocedure
  )))=0 then
    raise exception 'Delivery proof code generation and storage must use cryptographically secure bcrypt hashing';
  end if;

  if position('interval ''10 minutes''' in lower(pg_get_functiondef(
    'public.marsoul_courier_submit_delivery_proof(uuid,text,numeric,numeric)'::regprocedure
  )))=0 or position('delivery_proof_attempts>=5' in lower(pg_get_functiondef(
    'public.marsoul_courier_submit_delivery_proof(uuid,text,numeric,numeric)'::regprocedure
  )))=0 then
    raise exception 'Delivery proof expiry or attempt limit is missing';
  end if;

  if position('p_collected_delivery_fee_egp>v_job.delivery_fee_egp' in lower(pg_get_functiondef(
    'public.marsoul_courier_submit_delivery_proof(uuid,text,numeric,numeric)'::regprocedure
  )))=0 then
    raise exception 'Cash delivery-fee collection must not exceed the approved delivery fee';
  end if;

  if position('marsoul:job:' in lower(pg_get_functiondef(
    'public.marsoul_courier_submit_delivery_proof(uuid,text,numeric,numeric)'::regprocedure
  )))=0 or position('on conflict(idempotency_key) do nothing' in lower(pg_get_functiondef(
    'public.marsoul_courier_submit_delivery_proof(uuid,text,numeric,numeric)'::regprocedure
  )))=0 then
    raise exception 'Delivery proof financial postings must remain idempotent';
  end if;

  -- Verified onboarding and private document review must be enforced by the database,
  -- not merely by the browser form.
  if not exists (
    select 1 from storage.buckets
    where id='marsoul-courier-documents' and public=false and file_size_limit=5242880
      and allowed_mime_types @> array['image/jpeg','image/png','application/pdf']
  ) then
    raise exception 'Marsoul document bucket must be private and limited to approved MIME types / 5 MiB';
  end if;
  if not exists (
    select 1 from pg_policies
    where schemaname='storage' and tablename='objects'
      and policyname='marsoul_courier_docs_read_own_or_admin'
  ) or not exists (
    select 1 from pg_policies
    where schemaname='storage' and tablename='objects'
      and policyname='marsoul_courier_docs_insert_own'
  ) then
    raise exception 'Marsoul private document storage policies are missing';
  end if;
  if has_function_privilege(
    'authenticated','public.marsoul_register_courier(text,text,text,text[])','execute'
  ) or has_function_privilege(
    'anon','public.marsoul_register_courier(text,text,text,text[])','execute'
  ) then
    raise exception 'Legacy courier registration RPC must not bypass verified onboarding';
  end if;
  if position('email_confirmed_at' in lower(pg_get_functiondef(
    'public.marsoul_submit_courier_application(text,text,text,text[],jsonb)'::regprocedure
  )))=0 or position('storage.objects' in lower(pg_get_functiondef(
    'public.marsoul_submit_courier_application(text,text,text,text[],jsonb)'::regprocedure
  )))=0 then
    raise exception 'Application submission must verify Auth email and uploaded Storage objects';
  end if;
  if position('email_verified_at' in lower(pg_get_functiondef(
    'public.marsoul_admin_review_courier(uuid,text,text)'::regprocedure
  )))=0 or position('review_status=''approved''' in lower(pg_get_functiondef(
    'public.marsoul_admin_review_courier(uuid,text,text)'::regprocedure
  )))=0 then
    raise exception 'Courier approval must require confirmed email and approved documents';
  end if;
  if position('private.is_platform_admin' in lower(pg_get_functiondef(
    'public.marsoul_admin_list_courier_documents(uuid)'::regprocedure
  )))=0 or position('private.is_platform_admin' in lower(pg_get_functiondef(
    'public.marsoul_admin_review_courier_documents(uuid,text,text)'::regprocedure
  )))=0 then
    raise exception 'Document review RPCs must enforce platform-admin authorization';
  end if;

  -- Partner assistance is an independent helper workflow and never replaces the primary assignment.
  if position('primary_assignment_id' in lower(pg_get_functiondef(
    'public.marsoul_admin_create_partner_assist(uuid,uuid,numeric)'::regprocedure
  )))=0 or position('status in (''accepted'',''heading_to_pickup'',''picked_up'',''heading_to_customer'')'
    in lower(pg_get_functiondef('public.marsoul_admin_create_partner_assist(uuid,uuid,numeric)'::regprocedure)))=0 then
    raise exception 'Partner assistance must be attached to an existing accepted primary courier assignment';
  end if;
  if position('customer_user_id=v_user' in lower(pg_get_functiondef(
    'public.marsoul_customer_review_partner_assist(uuid,text)'::regprocedure
  )))=0 then
    raise exception 'Only the owning customer may approve or reject partner compensation';
  end if;
  if position('payment_required' in lower(pg_get_functiondef(
    'public.marsoul_partner_respond_to_assist(uuid,boolean)'::regprocedure
  )))=0 or position('addresses_hidden' in lower(pg_get_functiondef(
    'public.marsoul_partner_respond_to_assist(uuid,boolean)'::regprocedure
  )))=0 then
    raise exception 'Partner acceptance must require a payment verification step before address release';
  end if;
  if position('payment_verified_at' in lower(pg_get_functiondef(
    'public.marsoul_admin_confirm_partner_assist_payment(uuid,text)'::regprocedure
  )))=0 or position('private.is_platform_admin' in lower(pg_get_functiondef(
    'public.marsoul_admin_confirm_partner_assist_payment(uuid,text)'::regprocedure
  )))=0 then
    raise exception 'Partner payment release must require platform-admin verification';
  end if;
  if position('status<>''active''' in lower(pg_get_functiondef(
    'public.marsoul_partner_get_assist_details(uuid)'::regprocedure
  )))=0 or position('payment_status<>''paid''' in lower(pg_get_functiondef(
    'public.marsoul_partner_get_assist_details(uuid)'::regprocedure
  )))=0 then
    raise exception 'Partner addresses must remain hidden until verified payment';
  end if;
  if position('primary_assignment_unchanged' in lower(pg_get_functiondef(
    'public.marsoul_partner_complete_assist(uuid)'::regprocedure
  )))=0 then
    raise exception 'Partner completion must not change the primary courier assignment';
  end if;

end;
$test$;

rollback;
