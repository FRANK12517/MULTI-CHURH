-- A shared trigger must inspect only columns that exist on the triggering
-- table. Split the payment and obligation comparisons to avoid resolving
-- finance_payments-only fields on member_obligations rows.
begin;

create or replace function public.phase1_guard_financial_snapshots()
returns trigger language plpgsql set search_path = '' as $$
begin
  if tg_table_name='finance_payments' then
    if (new.tenant_id,new.member_id,new.amount_minor,new.currency_code,new.currency_exponent,new.received_at)
       is distinct from (old.tenant_id,old.member_id,old.amount_minor,old.currency_code,old.currency_exponent,old.received_at) then
      raise exception using errcode='55000',message='Payment financial snapshots are immutable';
    end if;
  elsif tg_table_name='member_obligations' then
    if (new.tenant_id,new.member_id,new.setup_id,new.amount_minor,new.currency_code,new.currency_exponent)
       is distinct from (old.tenant_id,old.member_id,old.setup_id,old.amount_minor,old.currency_code,old.currency_exponent) then
      raise exception using errcode='55000',message='Obligation financial snapshots are immutable';
    end if;
  end if;
  return new;
end $$;

revoke all on function public.phase1_guard_financial_snapshots() from public,anon,authenticated;

commit;
