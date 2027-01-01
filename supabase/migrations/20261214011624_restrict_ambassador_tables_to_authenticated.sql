
revoke all on table public.maaref_ambassadors, public.maaref_ambassador_referrals, public.maaref_ambassador_commissions from anon, public;
grant select, insert, update, delete on table public.maaref_ambassadors, public.maaref_ambassador_referrals, public.maaref_ambassador_commissions to authenticated;
