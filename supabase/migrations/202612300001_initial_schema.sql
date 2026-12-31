create extension if not exists pgcrypto;

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  discord_id text unique,
  username text unique,
  role text not null default 'member' check (role in ('member','admin')),
  status text not null default 'pending' check (status in ('pending','approved','rejected','suspended')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.invite_codes (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (length(code) between 4 and 80),
  max_uses integer not null default 1 check (max_uses > 0),
  uses integer not null default 0 check (uses >= 0),
  active boolean not null default true,
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now()
);

create table public.listings (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  offering_item text not null check (length(trim(offering_item)) between 1 and 80),
  offering_quantity integer not null check (offering_quantity between 1 and 1000000),
  wanted_item text not null check (length(trim(wanted_item)) between 1 and 80),
  wanted_quantity integer not null check (wanted_quantity between 1 and 1000000),
  category text not null default 'other' check (category in ('materials','food','gear','other')),
  notes text check (notes is null or length(notes) <= 500),
  status text not null default 'open' check (status in ('open','agreed','completed','cancelled','expired')),
  accepted_offer_id uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.offers (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid not null references public.listings(id) on delete cascade,
  from_user_id uuid not null references public.profiles(id) on delete cascade,
  to_user_id uuid not null references public.profiles(id) on delete cascade,
  parent_offer_id uuid references public.offers(id) on delete set null,
  offering_item text not null check (length(trim(offering_item)) between 1 and 80),
  offering_quantity integer not null check (offering_quantity between 1 and 1000000),
  wanted_item text not null check (length(trim(wanted_item)) between 1 and 80),
  wanted_quantity integer not null check (wanted_quantity between 1 and 1000000),
  message text check (message is null or length(message) <= 500),
  status text not null default 'pending' check (status in ('pending','accepted','rejected','superseded','completed')),
  from_confirmed boolean not null default false,
  to_confirmed boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (from_user_id <> to_user_id)
);

alter table public.listings add constraint listings_accepted_offer_fk foreign key (accepted_offer_id) references public.offers(id) on delete set null;

create table public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null,
  title text not null,
  body text not null,
  related_listing_id uuid references public.listings(id) on delete cascade,
  related_offer_id uuid references public.offers(id) on delete cascade,
  read_at timestamptz,
  created_at timestamptz not null default now()
);

create index listings_open_created_idx on public.listings(status, created_at desc);
create index listings_owner_idx on public.listings(owner_id, created_at desc);
create index offers_from_idx on public.offers(from_user_id, created_at desc);
create index offers_to_idx on public.offers(to_user_id, created_at desc);
create index notifications_user_idx on public.notifications(user_id, created_at desc);

create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles(id, discord_id, username)
  values (new.id, new.raw_user_meta_data->>'provider_id', null)
  on conflict (id) do nothing;
  return new;
end; $$;

drop trigger if exists on_auth_user_created_profile on auth.users;
create trigger on_auth_user_created_profile after insert on auth.users
for each row execute procedure public.handle_new_user();

create or replace function public.is_approved_member()
returns boolean language sql stable security definer set search_path = public as $$
  select exists(select 1 from public.profiles where id = auth.uid() and status = 'approved');
$$;
create or replace function public.is_admin()
returns boolean language sql stable security definer set search_path = public as $$
  select exists(select 1 from public.profiles where id = auth.uid() and status = 'approved' and role = 'admin');
$$;

create or replace function public.redeem_invite_code(p_code text, p_username text)
returns void language plpgsql security definer set search_path = public as $$
declare v_code public.invite_codes%rowtype; v_uid uuid := auth.uid(); v_name text := trim(p_username);
begin
  if v_uid is null then raise exception 'Sign in required'; end if;
  if length(v_name) < 2 or length(v_name) > 24 then raise exception 'Invalid username'; end if;
  select * into v_code from public.invite_codes where upper(code)=upper(trim(p_code)) and active=true for update;
  if not found or v_code.uses >= v_code.max_uses then raise exception 'Invalid or exhausted invitation code'; end if;
  if exists(select 1 from public.profiles where lower(username)=lower(v_name) and id <> v_uid) then raise exception 'Username already in use'; end if;
  update public.invite_codes set uses=uses+1 where id=v_code.id;
  update public.profiles set username=v_name, status='pending', updated_at=now() where id=v_uid and status in ('pending','rejected');
  if not found then raise exception 'Membership cannot be requested in current state'; end if;
end; $$;

create or replace function public.respond_to_offer(p_offer_id uuid, p_action text)
returns void language plpgsql security definer set search_path = public as $$
declare v_offer public.offers%rowtype;
begin
  if not public.is_approved_member() then raise exception 'Approved membership required'; end if;
  if p_action not in ('accept','reject') then raise exception 'Invalid action'; end if;
  select * into v_offer from public.offers where id=p_offer_id for update;
  if not found or v_offer.to_user_id <> auth.uid() or v_offer.status <> 'pending' then raise exception 'Offer unavailable'; end if;
  if p_action='reject' then
    update public.offers set status='rejected', updated_at=now() where id=p_offer_id;
    insert into public.notifications(user_id,kind,title,body,related_listing_id,related_offer_id)
    values(v_offer.from_user_id,'offer_rejected','Offer declined','Your trade offer was declined.',v_offer.listing_id,v_offer.id);
    return;
  end if;
  if exists(select 1 from public.listings where id=v_offer.listing_id and status='open') is false then raise exception 'Listing is no longer open'; end if;
  update public.offers set status='accepted', updated_at=now() where id=p_offer_id;
  update public.offers set status='superseded', updated_at=now() where listing_id=v_offer.listing_id and id<>p_offer_id and status='pending';
  update public.listings set status='agreed', accepted_offer_id=p_offer_id, updated_at=now() where id=v_offer.listing_id;
  insert into public.notifications(user_id,kind,title,body,related_listing_id,related_offer_id)
  values(v_offer.from_user_id,'offer_accepted','Trade agreed','Your offer was accepted. Meet at the Grand Exchange to complete the trade.',v_offer.listing_id,v_offer.id);
end; $$;

create or replace function public.confirm_trade_completion(p_offer_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_offer public.offers%rowtype; v_done boolean;
begin
  if not public.is_approved_member() then raise exception 'Approved membership required'; end if;
  select * into v_offer from public.offers where id=p_offer_id for update;
  if not found or v_offer.status not in ('accepted','completed') or auth.uid() not in (v_offer.from_user_id,v_offer.to_user_id) then raise exception 'Trade unavailable'; end if;
  update public.offers set from_confirmed=from_confirmed or (auth.uid()=v_offer.from_user_id), to_confirmed=to_confirmed or (auth.uid()=v_offer.to_user_id), updated_at=now() where id=p_offer_id returning (from_confirmed and to_confirmed) into v_done;
  if v_done then
    update public.offers set status='completed' where id=p_offer_id;
    update public.listings set status='completed',updated_at=now() where id=v_offer.listing_id;
    insert into public.notifications(user_id,kind,title,body,related_listing_id,related_offer_id)
    values (v_offer.from_user_id,'trade_completed','Trade completed','Both players confirmed the in-game exchange.',v_offer.listing_id,v_offer.id),
           (v_offer.to_user_id,'trade_completed','Trade completed','Both players confirmed the in-game exchange.',v_offer.listing_id,v_offer.id);
  else
    insert into public.notifications(user_id,kind,title,body,related_listing_id,related_offer_id)
    values(case when auth.uid()=v_offer.from_user_id then v_offer.to_user_id else v_offer.from_user_id end,'trade_confirmation','Trade confirmation received','The other player confirmed the in-game exchange.',v_offer.listing_id,v_offer.id);
  end if;
end; $$;

create or replace function public.admin_set_member_status(p_user_id uuid, p_status text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Administrator access required'; end if;
  if p_status not in ('approved','rejected','suspended') then raise exception 'Invalid member status'; end if;
  update public.profiles set status=p_status,updated_at=now() where id=p_user_id;
  if not found then raise exception 'Member not found'; end if;
end; $$;

create or replace function public.admin_remove_listing(p_listing_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Administrator access required'; end if;
  update public.listings set status='cancelled',updated_at=now() where id=p_listing_id;
end; $$;

alter table public.profiles enable row level security;
alter table public.invite_codes enable row level security;
alter table public.listings enable row level security;
alter table public.offers enable row level security;
alter table public.notifications enable row level security;

create policy "approved members can read approved profiles" on public.profiles for select to authenticated using (public.is_approved_member() or id=auth.uid());
create policy "users can update own pending profile username" on public.profiles for update to authenticated using (id=auth.uid() and status in ('pending','rejected')) with check (id=auth.uid() and status in ('pending','rejected'));
create policy "admins manage profiles" on public.profiles for all to authenticated using (public.is_admin()) with check (public.is_admin());

create policy "admins manage invite codes" on public.invite_codes for all to authenticated using (public.is_admin()) with check (public.is_admin());

create policy "approved members read listings" on public.listings for select to authenticated using (public.is_approved_member());
create policy "approved members create own listings" on public.listings for insert to authenticated with check (public.is_approved_member() and owner_id=auth.uid());
create policy "owners update own open listings" on public.listings for update to authenticated using (public.is_approved_member() and owner_id=auth.uid() and status='open') with check (public.is_approved_member() and owner_id=auth.uid());
create policy "admins manage listings" on public.listings for all to authenticated using (public.is_admin()) with check (public.is_admin());

create policy "participants read offers" on public.offers for select to authenticated using (public.is_approved_member() and auth.uid() in (from_user_id,to_user_id));
create policy "approved members create offers" on public.offers for insert to authenticated with check (
  public.is_approved_member() and from_user_id=auth.uid() and exists(select 1 from public.listings l where l.id=listing_id and l.status='open' and l.owner_id=to_user_id and l.owner_id<>auth.uid())
  or public.is_approved_member() and from_user_id=auth.uid() and parent_offer_id is not null and exists(select 1 from public.offers prev where prev.id=parent_offer_id and prev.status='pending' and prev.to_user_id=auth.uid() and prev.from_user_id=to_user_id and prev.listing_id=listing_id)
);
create policy "admins read offers" on public.offers for select to authenticated using (public.is_admin());

create policy "users read own notifications" on public.notifications for select to authenticated using (user_id=auth.uid() and public.is_approved_member());
create policy "users mark own notifications read" on public.notifications for update to authenticated using (user_id=auth.uid() and public.is_approved_member()) with check (user_id=auth.uid() and public.is_approved_member());

grant execute on function public.redeem_invite_code(text,text) to authenticated;
grant execute on function public.respond_to_offer(uuid,text) to authenticated;
grant execute on function public.confirm_trade_completion(uuid) to authenticated;
grant execute on function public.admin_set_member_status(uuid,text) to authenticated;
grant execute on function public.admin_remove_listing(uuid) to authenticated;
grant execute on function public.is_approved_member() to authenticated;
grant execute on function public.is_admin() to authenticated;

grant select,insert,update on public.profiles to authenticated;
grant select,insert,update,delete on public.invite_codes to authenticated;
grant select,insert,update,delete on public.listings to authenticated;
grant select,insert on public.offers to authenticated;
grant select,update on public.notifications to authenticated;

create or replace function public.create_counteroffer(
  p_offer_id uuid, p_offering_item text, p_offering_quantity integer,
  p_wanted_item text, p_wanted_quantity integer, p_message text default null
) returns uuid language plpgsql security definer set search_path = public as $$
declare v_offer public.offers%rowtype; v_new_id uuid;
begin
  if not public.is_approved_member() then raise exception 'Approved membership required'; end if;
  if length(trim(p_offering_item)) not between 1 and 80 or length(trim(p_wanted_item)) not between 1 and 80
     or p_offering_quantity not between 1 and 1000000 or p_wanted_quantity not between 1 and 1000000 then
    raise exception 'Invalid counteroffer';
  end if;
  select * into v_offer from public.offers where id=p_offer_id for update;
  if not found or v_offer.to_user_id<>auth.uid() or v_offer.status<>'pending' then raise exception 'Offer unavailable'; end if;
  if not exists(select 1 from public.listings where id=v_offer.listing_id and status='open') then raise exception 'Listing is no longer open'; end if;
  update public.offers set status='superseded',updated_at=now() where id=p_offer_id;
  insert into public.offers(listing_id,from_user_id,to_user_id,parent_offer_id,offering_item,offering_quantity,wanted_item,wanted_quantity,message)
  values(v_offer.listing_id,auth.uid(),v_offer.from_user_id,v_offer.id,trim(p_offering_item),p_offering_quantity,trim(p_wanted_item),p_wanted_quantity,nullif(trim(coalesce(p_message,'')),''))
  returning id into v_new_id;
  insert into public.notifications(user_id,kind,title,body,related_listing_id,related_offer_id)
  values(v_offer.from_user_id,'counteroffer_received','New counteroffer','A player sent you a counteroffer. Review it in My Trades.',v_offer.listing_id,v_new_id);
  return v_new_id;
end; $$;
grant execute on function public.create_counteroffer(uuid,text,integer,text,integer,text) to authenticated;

create or replace function public.create_offer(
  p_listing_id uuid, p_offering_item text, p_offering_quantity integer,
  p_wanted_item text, p_wanted_quantity integer, p_message text default null
) returns uuid language plpgsql security definer set search_path = public as $$
declare v_owner uuid; v_id uuid;
begin
  if not public.is_approved_member() then raise exception 'Approved membership required'; end if;
  if length(trim(p_offering_item)) not between 1 and 80 or length(trim(p_wanted_item)) not between 1 and 80
     or p_offering_quantity not between 1 and 1000000 or p_wanted_quantity not between 1 and 1000000 then raise exception 'Invalid offer'; end if;
  select owner_id into v_owner from public.listings where id=p_listing_id and status='open' for update;
  if not found or v_owner=auth.uid() then raise exception 'Listing unavailable'; end if;
  insert into public.offers(listing_id,from_user_id,to_user_id,offering_item,offering_quantity,wanted_item,wanted_quantity,message)
  values(p_listing_id,auth.uid(),v_owner,trim(p_offering_item),p_offering_quantity,trim(p_wanted_item),p_wanted_quantity,nullif(trim(coalesce(p_message,'')),'')) returning id into v_id;
  insert into public.notifications(user_id,kind,title,body,related_listing_id,related_offer_id)
  values(v_owner,'offer_received','New trade offer','A player made an offer on your listing. Review it in My Trades.',p_listing_id,v_id);
  return v_id;
end; $$;
grant execute on function public.create_offer(uuid,text,integer,text,integer,text) to authenticated;
