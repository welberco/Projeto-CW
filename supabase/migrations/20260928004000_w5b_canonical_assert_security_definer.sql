-- CW ERP V2 / W5B.3 fix: the deferred canonical-identifier constraint
-- trigger fires at commit time, after the SECURITY DEFINER command RPC has
-- returned, so it runs as the authenticated caller. Its lookup on
-- public.asset_identifiers is then subject to the table RLS policy, which
-- calls private.can_access_w5b_asset_domain -- a helper intentionally not
-- executable by client roles -- and the commit fails with permission
-- denied. Running the assertion as its owner (postgres) keeps the
-- invariant check independent of the caller's RLS visibility without
-- granting execute on the authorization helper to any client role.

alter function private.assert_asset_canonical_identifier()
  security definer;
alter function private.assert_asset_canonical_identifier()
  owner to postgres;
revoke all on function private.assert_asset_canonical_identifier()
  from public, anon, authenticated, service_role, cw_worker;
