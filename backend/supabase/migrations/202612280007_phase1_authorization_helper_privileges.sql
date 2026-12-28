-- phase1_authorize is an internal SECURITY DEFINER helper. Public transaction
-- RPCs call it as their owner; clients do not need direct execution access.
begin;

revoke all on function public.phase1_authorize(uuid,text[]) from public,anon,authenticated,service_role;

commit;
