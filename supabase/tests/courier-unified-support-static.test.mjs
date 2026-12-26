import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const courier = readFileSync('courier.html', 'utf8');
const support = readFileSync('support.html', 'utf8');
const unified = readFileSync('supabase/migrations/20261213170000_unified_support_ticketing_and_assignment.sql', 'utf8');
const courierOrderLink = readFileSync('supabase/migrations/20261213183300_allow_couriers_to_link_assigned_deliveries_to_support.sql', 'utf8');

test('new courier support requests enter the unified courier sector', () => {
  assert.match(courier, /db\\.rpc\\('create_support_case'/);
  assert.match(courier, /p_sector:\\s*'courier'/);
  assert.match(courier, /p_category:/);
  assert.match(courier, /p_related_entity_type:\\s*null/);
  assert.match(courier, /p_related_entity_id:\\s*null/);
});

test('courier keeps access to historical legacy tickets while new cases use unified RPCs', () => {
  assert.match(courier, /db\\.rpc\\('list_my_courier_support_tickets'/);
  assert.match(courier, /db\\.rpc\\('list_my_support_cases'/);
  assert.match(courier, /c\\.sector===?'courier'/);
  assert.match(courier, /db\\.rpc\\('support_get_case_messages'/);
  assert.match(courier, /db\\.rpc\\('support_reply_case'/);
  assert.match(courier, /db\\.rpc\\('list_courier_support_messages'/);
  assert.match(courier, /db\\.rpc\\('reply_courier_support_ticket'/);
});

test('new courier cases are assigned only to active delivery support staff, with admin fallback', () => {
  assert.match(unified, /p_sector in \\('courier','delivery_company'\\) then 'delivery'/);
  assert.match(unified, /s\\.is_active and 'support\\.read'=any\\(s\\.permissions\\)/);
  assert.match(unified, /s\\.support_departments @> array\\[v_department\\]/);
  assert.match(unified, /lower\\(u\\.email\\)='mohamed01111881242@gmail\\.com'/);
  assert.match(unified, /update public\\.support_cases set assigned_to=v_agent/);
  assert.match(unified, /support_case_assigned:/);
});

test('requester lists are owner-scoped and staff queue is assignment-scoped', () => {
  assert.match(unified, /from public\\.support_cases c where c\\.requester_user_id=auth\\.uid\\(\)/);
  assert.match(unified, /v_manager or c\\.assigned_to=auth\\.uid\\(\)/);
  assert.match(unified, /grant execute on function public\\.list_my_support_cases\\(\\) to authenticated/);
  assert.match(unified, /grant execute on function public\\.support_list_queue\\(text,text\\) to authenticated/);
});

test('messages enforce requester, assigned agent, or supervisor access and hide internal notes', () => {
  assert.match(unified, /auth\\.uid\\(\\) is distinct from v_case\\.requester_user_id and auth\\.uid\\(\\) is distinct from v_case\\.assigned_to and not v_manager/);
  assert.match(unified, /not m\\.is_internal or v_manager or auth\\.uid\\(\\)=v_case\\.assigned_to/);
  assert.match(unified, /v_role:=case when v_manager then 'supervisor' else 'agent' end/);
  assert.match(unified, /if p_is_internal then raise exception 'Requesters cannot send internal notes'/);
  assert.match(support, /get_my_platform_staff_access/);
  assert.match(support, /includes\\('support\\.read'\\)/);
});

test('courier UI uses the unified thread RPCs and preserves legacy conversation RPCs', () => {
  assert.match(courier, /db\\.rpc\\('support_get_case_messages'/);
  assert.match(courier, /db\\.rpc\\('support_reply_case'/);
  assert.match(courier, /db\\.rpc\\('list_courier_support_messages'/);
  assert.match(courier, /db\\.rpc\\('reply_courier_support_ticket'/);
  assert.match(courier, /currentCourierSupportType==='unified'/);
});

test('courier order linking remains ownership-scoped', () => {
  assert.match(courierOrderLink, /delivery_courier_assignments/);
  assert.match(courierOrderLink, /platform_delivery_assignments/);
  assert.match(courierOrderLink, /d\\.courier_user_id=auth\\.uid\\(\\)/);
});
