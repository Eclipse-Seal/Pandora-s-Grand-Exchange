-- Allow members to take down and restore their own listings.
-- Accepted/completed listings remain locked because only open/cancelled states are permitted.
drop policy if exists "owners manage own listing visibility" on public.listings;
create policy "owners manage own listing visibility"
on public.listings
for update
to authenticated
using (
  public.is_approved_member()
  and owner_id = auth.uid()
  and status in ('open','cancelled')
)
with check (
  public.is_approved_member()
  and owner_id = auth.uid()
  and status in ('open','cancelled')
);
