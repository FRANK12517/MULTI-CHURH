\set ON_ERROR_STOP on
\ir verify-sequence-acls.sql

-- Disposable fixtures only. The test cluster is loopback-bound and is created
-- from scratch by prepare.ps1. UUIDs below are synthetic and fixed for repeatability.
insert into auth.users(id) values
 ('10000000-0000-0000-0000-000000000001'), -- administrator A
 ('10000000-0000-0000-0000-000000000002'), -- steward A
 ('10000000-0000-0000-0000-000000000003'), -- class leader A
 ('10000000-0000-0000-0000-000000000004'), -- class leader A (other class)
 ('10000000-0000-0000-0000-000000000005'), -- organizational head A
 ('50000000-0000-0000-0000-000000000001'), -- platform owner
 ('20000000-0000-0000-0000-000000000002'), -- steward B
 ('30000000-0000-0000-0000-000000000002'), -- suspended A
 ('40000000-0000-0000-0000-000000000002'); -- expired tenant steward

insert into public.platform_owners(user_id,display_name)
values('50000000-0000-0000-0000-000000000001','Synthetic Platform Owner');

insert into public.tenants(id,tenant_code,society_name,diocese,created_by) values
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','VERIFY-A','Verification Society A','Test Diocese','10000000-0000-0000-0000-000000000001'),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','VERIFY-B','Verification Society B','Test Diocese','20000000-0000-0000-0000-000000000002'),
 ('cccccccc-cccc-4ccc-8ccc-cccccccccccc','VERIFY-EXPIRED','Expired Verification Society','Test Diocese','40000000-0000-0000-0000-000000000002');

insert into public.tenant_memberships(tenant_id,user_id,role,platform_suspended) values
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','10000000-0000-0000-0000-000000000001','administrator',false),
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','10000000-0000-0000-0000-000000000002','steward',false),
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','10000000-0000-0000-0000-000000000003','class_leader',false),
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','10000000-0000-0000-0000-000000000004','class_leader',false),
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','10000000-0000-0000-0000-000000000005','organizational_head',false),
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','30000000-0000-0000-0000-000000000002','steward',true),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','20000000-0000-0000-0000-000000000002','steward',false),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','10000000-0000-0000-0000-000000000002','member',false),
 ('cccccccc-cccc-4ccc-8ccc-cccccccccccc','40000000-0000-0000-0000-000000000002','steward',false);

insert into public.subscriptions(tenant_id,registered_at,trial_started_at,original_trial_ends_at,current_period_starts_at,current_period_ends_at,entitlement) values
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',now(),now()-interval '1 day',now()+interval '29 days',now()-interval '1 day',now()+interval '29 days','active'),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',now(),now()-interval '1 day',now()+interval '29 days',now()-interval '1 day',now()+interval '29 days','active'),
 ('cccccccc-cccc-4ccc-8ccc-cccccccccccc',now()-interval '40 days',now()-interval '40 days',now()-interval '10 days',now()-interval '40 days',now()-interval '10 days','expired');

insert into public.tenant_member_records(id,tenant_id,member_code,display_name,class_name,organization_name,class_leader_user_id,organization_head_user_id) values
 ('aaaaaaaa-0000-4000-8000-000000000001','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','A-1','Member A1','Class One','Choir','10000000-0000-0000-0000-000000000003','10000000-0000-0000-0000-000000000005'),
 ('aaaaaaaa-0000-4000-8000-000000000002','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','A-2','Member A2','Class Two','Youth','10000000-0000-0000-0000-000000000004','10000000-0000-0000-0000-000000000005'),
 ('aaaaaaaa-0000-4000-8000-000000000003','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','A-3','Member A3','Class Three','Other Org',null,null),
 ('aaaaaaaa-0000-4000-8000-000000000004','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','A-4','Member A4','Class Four','Other Org',null,null),
 ('bbbbbbbb-0000-4000-8000-000000000001','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','B-1','Member B1','Class B','Choir',null,null),
 ('cccccccc-0000-4000-8000-000000000001','cccccccc-cccc-4ccc-8ccc-cccccccccccc','E-1','Member E1','Class E','Choir',null,null);

insert into public.tenant_currency_settings(tenant_id,currency_code,minor_unit_exponent,locale,updated_by) values
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','GHS',2,'en-GH','10000000-0000-0000-0000-000000000001');

-- Seed this fixture as the isolated cluster owner. Application roles have no
-- direct INSERT grant on funeral_obligations; payment recording is tested by RPC below.
insert into public.funeral_obligations(id,tenant_id,member_id,deceased_name,amount_minor,currency_code,currency_exponent,created_by)
values('bbbbbbbb-0000-4000-8000-000000000001','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','aaaaaaaa-0000-4000-8000-000000000001','Synthetic deceased',300,'GHS',2,'10000000-0000-0000-0000-000000000002');
insert into public.member_obligations(id,tenant_id,member_id,description,amount_minor,currency_code,currency_exponent)
values('bbbbbbbb-0000-4000-8000-000000000002','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','aaaaaaaa-0000-4000-8000-000000000001','Special levy',500,'GHS',2);

-- ACL and RLS assertions under the actual database roles, with synthetic auth.uid claims.
do $test$
begin
 if has_function_privilege('anon','public.finance_list_members(uuid)','EXECUTE') then raise exception 'FAIL anonymous finance RPC execute grant'; end if;
 if not has_function_privilege('authenticated','public.finance_list_members(uuid)','EXECUTE') then raise exception 'FAIL authenticated finance RPC execute grant'; end if;
 if has_function_privilege('anon','public.phase1_authorize(uuid,text[])','EXECUTE') then raise exception 'FAIL anon has internal authorization helper privilege'; end if;
 if has_function_privilege('authenticated','public.phase1_authorize(uuid,text[])','EXECUTE') then raise exception 'FAIL authenticated has internal authorization helper privilege'; end if;
 if has_function_privilege('service_role','public.phase1_authorize(uuid,text[])','EXECUTE') then raise exception 'FAIL service_role has internal authorization helper privilege'; end if;
 if has_table_privilege('anon','public.tenant_memberships','SELECT')
    or has_table_privilege('anon','public.tenant_memberships','INSERT')
    or has_table_privilege('anon','public.tenant_memberships','UPDATE')
    or has_table_privilege('anon','public.tenant_memberships','DELETE')
    or has_table_privilege('anon','public.tenant_memberships','REFERENCES')
    or has_table_privilege('anon','public.tenant_memberships','TRIGGER')
    or has_table_privilege('anon','public.tenant_memberships','TRUNCATE')
    or has_table_privilege('anon','public.tenant_memberships','MAINTAIN') then raise exception 'FAIL anon retains tenant membership table privilege'; end if;
 if not has_table_privilege('authenticated','public.tenant_memberships','SELECT') then raise exception 'FAIL authenticated membership SELECT grant missing'; end if;
 if has_table_privilege('authenticated','public.tenant_memberships','INSERT')
    or has_table_privilege('authenticated','public.tenant_memberships','UPDATE')
    or has_table_privilege('authenticated','public.tenant_memberships','DELETE')
    or has_table_privilege('authenticated','public.tenant_memberships','REFERENCES')
    or has_table_privilege('authenticated','public.tenant_memberships','TRIGGER')
    or has_table_privilege('authenticated','public.tenant_memberships','TRUNCATE')
    or has_table_privilege('authenticated','public.tenant_memberships','MAINTAIN') then raise exception 'FAIL authenticated retains unnecessary tenant membership table privilege'; end if;
 if has_any_column_privilege('anon','public.tenant_memberships','SELECT')
    or has_any_column_privilege('anon','public.tenant_memberships','INSERT')
    or has_any_column_privilege('anon','public.tenant_memberships','UPDATE')
    or has_any_column_privilege('anon','public.tenant_memberships','REFERENCES') then raise exception 'FAIL anon retains tenant membership column privilege'; end if;
 if has_any_column_privilege('authenticated','public.tenant_memberships','INSERT')
    or has_any_column_privilege('authenticated','public.tenant_memberships','UPDATE')
    or has_any_column_privilege('authenticated','public.tenant_memberships','REFERENCES') then raise exception 'FAIL authenticated retains unnecessary tenant membership column privilege'; end if;
 if not has_table_privilege('service_role','public.tenant_memberships','SELECT')
    or not has_table_privilege('service_role','public.tenant_memberships','INSERT')
    or not has_table_privilege('service_role','public.tenant_memberships','UPDATE')
    or not has_table_privilege('service_role','public.tenant_memberships','DELETE') then raise exception 'FAIL service_role administrative privileges were not preserved'; end if;
 if exists (
   select 1 from pg_catalog.pg_class c, lateral aclexplode(c.relacl) a
   where c.oid='public.tenant_memberships'::regclass
     and (a.grantee in (0,'anon'::regrole)
       or (a.grantee='authenticated'::regrole and a.privilege_type<>'SELECT'))
 ) then raise exception 'FAIL direct tenant membership ACL remains for PUBLIC/anon/authenticated'; end if;
 if exists (
   select 1 from pg_catalog.pg_attribute x, lateral aclexplode(x.attacl) a
   where x.attrelid='public.tenant_memberships'::regclass and x.attnum>0 and not x.attisdropped
     and a.grantee in (0,'anon'::regrole,'authenticated'::regrole)
 ) then raise exception 'FAIL column-level tenant membership ACL remains for PUBLIC/anon/authenticated'; end if;
 if not exists (
   select 1 from pg_catalog.pg_default_acl d, lateral aclexplode(d.defaclacl) a
   where d.defaclnamespace='public'::regnamespace and d.defaclobjtype='r'
     and a.grantee='anon'::regrole and a.privilege_type='SELECT'
 ) or not exists (
   select 1 from pg_catalog.pg_default_acl d, lateral aclexplode(d.defaclacl) a
   where d.defaclnamespace='public'::regnamespace and d.defaclobjtype='r'
     and a.grantee='authenticated'::regrole and a.privilege_type='SELECT'
 ) then raise exception 'FAIL local bootstrap does not reproduce hosted broad table defaults'; end if;
 if (select c.relowner from pg_catalog.pg_class c where c.oid='public.tenant_memberships'::regclass)
    <> 'phase1_admin'::regrole then raise exception 'FAIL tenant_memberships has an unexpected owner'; end if;
 if exists (
   select 1 from pg_catalog.pg_auth_members m
   where m.member in ('anon'::regrole,'authenticated'::regrole)
     and m.roleid in ('phase1_admin'::regrole,'service_role'::regrole)
 ) then raise exception 'FAIL client role inherits owner or service_role membership'; end if;
 if has_function_privilege('phase1_admin','public.phase1_authorize(uuid,text[])','EXECUTE') is not true then raise exception 'FAIL function owner cannot call internal authorization helper'; end if;
 if session_user<>'phase1_admin' or current_user<>'phase1_admin' then raise exception 'FAIL verification session does not use the intended migration identity'; end if;
 if exists (
   select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid=p.pronamespace
   where n.nspname='public' and p.prosecdef and p.proowner<>'phase1_admin'::regrole
     and (p.proname like 'phase1_%' or p.proname like 'finance_%' or p.proname like 'member_%' or p.proname like 'governance_%')
 ) then raise exception 'FAIL a Phase 1 SECURITY DEFINER function has an unexpected owner'; end if;
 if exists (
   select 1 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace
   where n.nspname='public' and c.relkind in ('r','p') and c.relname in (
     'tenant_member_records','tenant_member_status_history','tenant_currency_settings','finance_payments',
     'payment_setups','member_obligations','finance_payment_allocations','finance_receipts',
     'funeral_obligations','finance_operation_keys','finance_audit_events','finance_revenue_analysis',
     'funeral_payment_allocations','governance_assignments'
   ) and c.relowner<>'phase1_admin'::regrole
 ) then raise exception 'FAIL a Phase 1 table has an unexpected owner'; end if;
 if not (select relrowsecurity from pg_class where oid='public.finance_payments'::regclass) then raise exception 'FAIL finance_payments RLS disabled'; end if;
 if not (select relrowsecurity from pg_class where oid='public.tenant_member_records'::regclass) then raise exception 'FAIL member RLS disabled'; end if;
end $test$;

set role authenticated;
select set_config('request.jwt.claim.role','authenticated',false);
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000002',false);

do $test$
declare v_setup jsonb; v_obligation uuid; v_obligation2 uuid; v_payment jsonb; v_payment2 jsonb; v_rollback_payment uuid; v_leader_payment uuid; v_report jsonb; v_before bigint;
begin
 if (select count(*) from public.tenant_memberships where tenant_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa')<>1 then raise exception 'FAIL membership RLS exposed other users in tenant'; end if;
 if (select count(*) from public.tenant_memberships where tenant_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb' and user_id=auth.uid())<>1 then raise exception 'FAIL membership resolver could not read own membership in another society'; end if;
 if exists(select 1 from public.tenant_memberships where tenant_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb' and user_id<>auth.uid()) then raise exception 'FAIL membership RLS exposed another users membership in another tenant'; end if;
 begin perform public.phase1_authorize('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'); raise exception 'FAIL authenticated directly executed internal authorization helper'; exception when insufficient_privilege then null; end;
 -- Tenant isolation at both RLS and RPC boundaries.
 if exists(select 1 from public.tenant_member_records where tenant_id='cccccccc-cccc-4ccc-8ccc-cccccccccccc') then raise exception 'FAIL RLS exposed a tenant without membership'; end if;
 begin perform public.finance_list_members('cccccccc-cccc-4ccc-8ccc-cccccccccccc'); raise exception 'FAIL cross-tenant RPC was allowed'; exception when insufficient_privilege then null; end;

 -- Payment Setup creation and recurring-period obligation generation.
 v_setup:=public.finance_create_payment_setup('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',jsonb_build_object('name','Annual Levy','amountMinor',1000,'cadence','annual','currencyCode','GHS'),'verify-setup-create-0001');
 perform public.finance_assign_payment_setup('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',(v_setup->>'id')::uuid,array['aaaaaaaa-0000-4000-8000-000000000001'::uuid],'verify-setup-assign-0001');
 select id into strict v_obligation from public.member_obligations where tenant_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' and setup_id=(v_setup->>'id')::uuid;
 perform public.finance_assign_payment_setup('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',(v_setup->>'id')::uuid,array['aaaaaaaa-0000-4000-8000-000000000001'::uuid],'verify-setup-assign-0002');
 if (select count(*) from public.member_obligations where tenant_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' and setup_id=(v_setup->>'id')::uuid)<>1 then raise exception 'FAIL duplicate obligation generation'; end if;

 -- Atomic settlement issues a canonical payment, allocation and receipt.
 v_payment:=public.finance_settle_payment_setup('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',v_obligation,100,'GHS','verify-settlement-0001');
 if (select settled_minor from public.member_obligations where id=v_obligation)<>100 then raise exception 'FAIL payment setup settlement'; end if;
 if not exists(select 1 from public.finance_receipts where payment_id=(v_payment->'payment'->>'id')::uuid) then raise exception 'FAIL settlement receipt missing'; end if;
 v_before:=(select count(*) from public.finance_payments where note='Payment setup settlement');
 begin perform public.finance_settle_payment_setup('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',v_obligation,1000,'GHS','verify-settlement-too-large'); raise exception 'FAIL settlement exceeded outstanding balance'; exception when sqlstate '22023' then null; end;
 if (select settled_minor from public.member_obligations where id=v_obligation)<>100 then raise exception 'FAIL over-settlement changed obligation'; end if;
 if (select count(*) from public.finance_payments where note='Payment setup settlement')<>v_before then raise exception 'FAIL over-settlement left a payment'; end if;

 v_obligation2:='bbbbbbbb-0000-4000-8000-000000000002';

 -- Canonical payment submission and idempotent replay.
 v_payment:=public.finance_submit_payment('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',jsonb_build_object('memberId','aaaaaaaa-0000-4000-8000-000000000001','amountMinor',1800,'channel','cash','reference','VERIFY-PAY-1','kind','tithe'),'verify-payment-submit-0001');
 v_payment2:=public.finance_submit_payment('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',jsonb_build_object('memberId','aaaaaaaa-0000-4000-8000-000000000001','amountMinor',1800,'channel','cash','reference','VERIFY-PAY-1','kind','tithe'),'verify-payment-submit-0001');
 if v_payment->'payment'->>'id' is distinct from v_payment2->'payment'->>'id' then raise exception 'FAIL idempotent payment replay changed payment ID'; end if;
 if not exists(select 1 from public.finance_revenue_analysis where payment_id=(v_payment->'payment'->>'id')::uuid) then raise exception 'FAIL tithe Revenue Analysis relationship missing'; end if;
 if not exists(select 1 from public.finance_receipts where payment_id=(v_payment->'payment'->>'id')::uuid) then raise exception 'FAIL approved payment receipt missing'; end if;
 if (public.finance_receipt_preview('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',(v_payment->'payment'->>'id')::uuid)->>'issued')::boolean is not true then raise exception 'FAIL receipt preview did not reflect issued receipt'; end if;
 if jsonb_array_length(public.finance_list_receipts('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','{}'::jsonb))<1 then raise exception 'FAIL receipt listing returned no issued receipts'; end if;

 -- One payment can settle two obligations; remainder stays unallocated.
 perform public.finance_allocate_payment('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',(v_payment->'payment'->>'id')::uuid,
  jsonb_build_array(jsonb_build_object('obligationId',v_obligation,'amountMinor',700),jsonb_build_object('obligationId',v_obligation2,'amountMinor',400)),'verify-allocation-0001');
 if (select sum(amount_minor) from public.finance_payment_allocations where payment_id=(v_payment->'payment'->>'id')::uuid)<>1100 then raise exception 'FAIL multi-obligation allocation'; end if;
 if (select amount_minor-coalesce((select sum(amount_minor) from public.finance_payment_allocations a where a.payment_id=p.id),0) from public.finance_payments p where p.id=(v_payment->'payment'->>'id')::uuid)<>700 then raise exception 'FAIL excess credit was not preserved'; end if;

 -- A non-steward cannot approve/reject; Steward rejection persists without receipt.
 perform set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000003',false);
 v_leader_payment:=((public.finance_submit_payment('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',jsonb_build_object('memberId','aaaaaaaa-0000-4000-8000-000000000001','amountMinor',250,'channel','cash'),'verify-leader-payment-reject')->'payment')->>'id')::uuid;
 perform set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000002',false);
 perform public.finance_review_payment('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',v_leader_payment,'reject','Reference could not be confirmed','verify-review-reject-0001');
 if (select status from public.finance_payments where id=v_leader_payment)<>'rejected' then raise exception 'FAIL rejected payment status'; end if;
 if exists(select 1 from public.finance_receipts where payment_id=v_leader_payment) then raise exception 'FAIL rejected payment issued a receipt'; end if;

 -- Assignment validates the role in the same tenant; a same-ID role in B is not enough.
 begin
  perform public.governance_assign('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',jsonb_build_object('memberId','aaaaaaaa-0000-4000-8000-000000000003','assignmentType','class_leader','leaderUserId','20000000-0000-0000-0000-000000000002'),'verify-cross-tenant-assignment');
  raise exception 'FAIL cross-tenant leader assignment was allowed';
 exception when insufficient_privilege then null; end;
 perform public.governance_assign('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',jsonb_build_object('memberId','aaaaaaaa-0000-4000-8000-000000000003','assignmentType','class_leader','leaderUserId','10000000-0000-0000-0000-000000000003','responsibility','Class shepherd'),'verify-class-assignment');
 if not exists(select 1 from jsonb_array_elements(public.governance_list_assignments('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',jsonb_build_object('memberId','aaaaaaaa-0000-4000-8000-000000000003','activeOnly',true))) a where a->>'member_id'='aaaaaaaa-0000-4000-8000-000000000003' and a->>'leader_user_id'='10000000-0000-0000-0000-000000000003') then raise exception 'FAIL valid class leadership assignment'; end if;
 perform public.governance_assign('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',jsonb_build_object('memberId','aaaaaaaa-0000-4000-8000-000000000003','assignmentType','organizational_head','leaderUserId','10000000-0000-0000-0000-000000000005','responsibility','Choir coordinator'),'verify-org-assignment');
 if not exists(select 1 from jsonb_array_elements(public.governance_list_assignments('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',jsonb_build_object('memberId','aaaaaaaa-0000-4000-8000-000000000003','assignmentType','organizational_head'))) a where a->>'responsibility'='Choir coordinator') then raise exception 'FAIL organizational responsibility assignment'; end if;

 -- Duplicate external reference is constrained even with a different key.
 begin
  perform public.finance_submit_payment('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',jsonb_build_object('memberId','aaaaaaaa-0000-4000-8000-000000000001','amountMinor',100,'channel','cash','reference','VERIFY-PAY-1'),'verify-payment-submit-0002');
  raise exception 'FAIL duplicate reference was allowed';
 exception when unique_violation then null; end;

 -- A mid-batch over-allocation rolls back earlier inserts in the same RPC.
 v_payment:=public.finance_submit_payment('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',jsonb_build_object('memberId','aaaaaaaa-0000-4000-8000-000000000001','amountMinor',700,'channel','cash','reference','VERIFY-ROLLBACK'),'verify-payment-submit-0003');
 v_rollback_payment:=(v_payment->'payment'->>'id')::uuid;
 select settled_minor into v_before from public.member_obligations where id=v_obligation;
 begin
  perform public.finance_allocate_payment('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',v_rollback_payment,
   jsonb_build_array(jsonb_build_object('obligationId',v_obligation,'amountMinor',100),jsonb_build_object('obligationId',v_obligation2,'amountMinor',400)),'verify-allocation-rollback');
  raise exception 'FAIL invalid allocation batch was allowed';
 exception when sqlstate '22023' then null; end;
 if exists(select 1 from public.finance_payment_allocations where payment_id=v_rollback_payment) then raise exception 'FAIL allocation batch did not roll back'; end if;
 if (select settled_minor from public.member_obligations where id=v_obligation)<>v_before then raise exception 'FAIL obligation settlement did not roll back'; end if;

 -- Review, report totals and snapshot immutability.
 perform set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000003',false);
 v_leader_payment:=((public.finance_submit_payment('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',jsonb_build_object('memberId','aaaaaaaa-0000-4000-8000-000000000001','amountMinor',200,'channel','cash'),'verify-leader-payment-0001')->'payment')->>'id')::uuid;
 begin perform public.finance_review_payment('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',v_leader_payment,'approve',null,'verify-review-denied-0001'); raise exception 'FAIL Class Leader approved payment'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000002',false);
 perform public.finance_review_payment('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',v_leader_payment,'approve',null,'verify-review-approve-0001');
 if has_table_privilege('authenticated','public.finance_payments','UPDATE') then raise exception 'FAIL direct payment UPDATE grant'; end if;
 v_report:=public.finance_report('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','{}'::jsonb);
 if (v_report->>'approvedCount')::integer<2 then raise exception 'FAIL financial report approved count'; end if;

 -- Funeral payment is canonical, allocated, receipted, and settled atomically.
 v_obligation2:='bbbbbbbb-0000-4000-8000-000000000001';
 perform public.finance_record_funeral_payment('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',v_obligation2,300,'GHS','verify-funeral-0001');
 if (select settled_minor from public.funeral_obligations where id=v_obligation2)<>300 then raise exception 'FAIL funeral obligation settlement'; end if;
 if jsonb_array_length(public.finance_list_funeral_obligations('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'))<1 then raise exception 'FAIL funeral obligations list'; end if;
end $test$;

-- Platform owners can resolve all tenant memberships through the same policy.
select set_config('request.jwt.claim.sub','50000000-0000-0000-0000-000000000001',false);
do $test$
begin
 if (select count(*) from public.tenant_memberships)<>9 then raise exception 'FAIL platform owner membership access'; end if;
end $test$;
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000002',false);

-- Class Leader and Organizational Head scopes; non-manager cannot read other assignments.
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000003',false);
do $test$
begin
 if exists(select 1 from public.tenant_member_records where id='aaaaaaaa-0000-4000-8000-000000000002') then raise exception 'FAIL Class Leader saw another class'; end if;
 if not exists(select 1 from public.tenant_member_records where id='aaaaaaaa-0000-4000-8000-000000000001') then raise exception 'FAIL Class Leader could not see assigned member'; end if;
 begin perform public.finance_submit_payment('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',jsonb_build_object('memberId','aaaaaaaa-0000-4000-8000-000000000002','amountMinor',100,'channel','cash'),'verify-leader-out-of-scope'); raise exception 'FAIL Class Leader submitted for another class'; exception when insufficient_privilege then null; end;
end $test$;

select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000005',false);
do $test$
begin
 if exists(select 1 from public.tenant_member_records where id='aaaaaaaa-0000-4000-8000-000000000004') then raise exception 'FAIL Organizational Head saw another organization'; end if;
 begin perform public.finance_review_payment('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','00000000-0000-0000-0000-000000000001','approve',null,'verify-orghead-review-denied'); raise exception 'FAIL Organizational Head reviewed payment'; exception when insufficient_privilege then null; end;
end $test$;

select set_config('request.jwt.claim.sub','30000000-0000-0000-0000-000000000002',false);
do $test$ begin perform public.finance_list_members('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'); raise exception 'FAIL suspended membership was allowed'; exception when insufficient_privilege then null; end $test$;
select set_config('request.jwt.claim.sub','40000000-0000-0000-0000-000000000002',false);
do $test$ begin perform public.finance_list_members('cccccccc-cccc-4ccc-8ccc-cccccccccccc'); raise exception 'FAIL expired subscription was allowed'; exception when insufficient_privilege then null; end $test$;

-- Anonymous cannot execute protected RPCs even if it supplies a UUID claim.
reset role;
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000002',false);
select set_config('request.jwt.claim.role','anon',false);
set role anon;
do $test$
begin
 if has_function_privilege(current_user,'public.finance_list_members(uuid)','EXECUTE') then raise exception 'FAIL anon has protected function privilege'; end if;
 if has_function_privilege(current_user,'public.phase1_authorize(uuid,text[])','EXECUTE') then raise exception 'FAIL anon directly executes internal authorization helper'; end if;
 if has_table_privilege(current_user,'public.tenant_memberships','SELECT') then raise exception 'FAIL anon has tenant membership SELECT ACL'; end if;
 begin perform (select count(*) from public.tenant_memberships); raise exception 'FAIL anonymous membership SELECT was allowed'; exception when insufficient_privilege then null; end;
end $test$;
reset role;

-- The service role keeps its Supabase-style server access and bypasses RLS.
set role service_role;
do $test$
begin
 if (select count(*) from public.tenant_memberships)<>9 then raise exception 'FAIL service_role membership access'; end if;
end $test$;
reset role;

-- Execute immutable triggers as the disposable cluster owner, separately from
-- authenticated-role table ACL checks above. The auth.uid shim remains the
-- synthetic steward claim and no security-definer function is added to the app.
do $test$
begin
 begin update public.finance_payments set currency_code='USD' where reference='VERIFY-PAY-1'; raise exception 'FAIL payment snapshot trigger allowed update'; exception when sqlstate '55000' then null; end;
 begin update public.member_obligations set currency_code='USD' where id='bbbbbbbb-0000-4000-8000-000000000002'; raise exception 'FAIL obligation snapshot trigger allowed update'; exception when sqlstate '55000' then null; end;
 begin update public.tenant_member_records set tenant_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',class_leader_user_id=null,organization_head_user_id=null where member_code='A-2'; raise exception 'FAIL tenant immutability trigger allowed update'; exception when sqlstate '55000' then null; end;
end $test$;

-- Protected status operation writes the member row and effective-dated history together.
set role authenticated;
select set_config('request.jwt.claim.role','authenticated',false);
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000002',false);
do $test$
declare v_id uuid:='aaaaaaaa-0000-4000-8000-000000000002';
begin
 perform public.members_change_status('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',v_id,'inactive','Synthetic verification transition','verify-status-0001');
 if (select status from public.tenant_member_records where id=v_id)<>'inactive' then raise exception 'FAIL status transition not applied'; end if;
 if not exists(select 1 from public.tenant_member_status_history where member_id=v_id and new_status='inactive' and actor_id=auth.uid() and reason='Synthetic verification transition') then raise exception 'FAIL status history not generated'; end if;
 if has_table_privilege('authenticated','public.tenant_member_status_history','UPDATE') then raise exception 'FAIL status history UPDATE grant'; end if;
 if has_table_privilege('authenticated','public.tenant_member_records','UPDATE') then raise exception 'FAIL member UPDATE grant'; end if;
end $test$;

-- Updating tenant defaults never rewrites existing financial snapshots.
select public.finance_set_currency_settings('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',jsonb_build_object('currencyCode','USD','minorUnitExponent',2,'locale','en-US'));
do $test$
begin
 if (select currency_code from public.tenant_currency_settings where tenant_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa')<>'USD' then raise exception 'FAIL tenant currency settings did not update'; end if;
 if (select currency_code from public.finance_payments where reference='VERIFY-PAY-1')<>'GHS' then raise exception 'FAIL existing payment currency snapshot changed'; end if;
 if (select currency_code from public.member_obligations where id='bbbbbbbb-0000-4000-8000-000000000002')<>'GHS' then raise exception 'FAIL existing obligation currency snapshot changed'; end if;
 begin perform public.finance_set_currency_settings('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',jsonb_build_object('currencyCode','USD','minorUnitExponent',2.5,'locale','en-US')); raise exception 'FAIL fractional currency exponent was accepted'; exception when sqlstate '22023' then null; end;
end $test$;

reset role;
do $test$
begin
 begin update public.tenant_member_status_history set reason='tampered' where member_id='aaaaaaaa-0000-4000-8000-000000000002'; raise exception 'FAIL history trigger allowed update'; exception when sqlstate '55000' then null; end;
end $test$;
\echo 'PASS: SQL assertions completed. Concurrency requires multiple independent psql sessions and is not tested by this single-session file.'
