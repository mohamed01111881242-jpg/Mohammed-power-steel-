-- A delivery-company applicant can read only their own application rows.
-- Reviewer identity and review metadata remain inaccessible to applicants.
drop policy if exists delivery_company_applications_select_own_applicant on public.delivery_company_applications;
create policy delivery_company_applications_select_own_applicant
on public.delivery_company_applications
for select to authenticated
using (courier_user_id = (select auth.uid()));

grant select (id, organization_id, courier_user_id, status, applicant_note, company_note, created_at, updated_at)
on public.delivery_company_applications to authenticated;

alter function public.list_my_delivery_company_applications() security invoker;
alter function public.list_my_delivery_company_applications() set search_path = '';
revoke all on function public.list_my_delivery_company_applications() from public, anon;
grant execute on function public.list_my_delivery_company_applications() to authenticated;
