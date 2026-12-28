-- Correct the receipt helper's payment UUID reference. This helper is only
-- called by authorized SECURITY DEFINER transaction RPCs and remains private.
begin;

create or replace function public.phase1_issue_receipt(p_tenant uuid,p_payment uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_payment public.finance_payments%rowtype;
  v_member public.tenant_member_records%rowtype;
  v_receipt public.finance_receipts%rowtype;
begin
  select * into strict v_payment
    from public.finance_payments
    where tenant_id=p_tenant and id=p_payment;
  if v_payment.status<>'approved' then
    raise exception using errcode='22023',message='Receipt requires an approved payment';
  end if;
  select * into strict v_member
    from public.tenant_member_records
    where tenant_id=p_tenant and id=v_payment.member_id;
  insert into public.finance_receipts(tenant_id,payment_id,receipt_number,snapshot,issued_by)
  values(
    p_tenant,
    p_payment,
    'R-'||to_char(v_payment.received_at at time zone 'UTC','YYYYMMDD')||'-'||upper(substr(replace(v_payment.id::text,'-',''),1,12)),
    jsonb_build_object(
      'paymentId',v_payment.id,
      'memberId',v_member.id,
      'memberCode',v_member.member_code,
      'memberName',v_member.display_name,
      'amountMinor',v_payment.amount_minor,
      'currencyCode',v_payment.currency_code,
      'currencyExponent',v_payment.currency_exponent,
      'channel',v_payment.channel,
      'reference',v_payment.reference,
      'receivedAt',v_payment.received_at
    ),
    auth.uid()
  ) on conflict (tenant_id,payment_id) do nothing;
  select * into strict v_receipt
    from public.finance_receipts
    where tenant_id=p_tenant and payment_id=p_payment;
  return to_jsonb(v_receipt);
end $$;

revoke all on function public.phase1_issue_receipt(uuid,uuid) from public,anon,authenticated;

commit;
