-- V0.6 gated family foundation. No public mutation RPCs.
create schema codays_private;
revoke all on schema codays_private from public, anon, authenticated;
grant usage on schema codays_private to authenticated;

create table public.families (
 id uuid primary key default gen_random_uuid(),
 created_at timestamptz not null default now()
);
create table public.family_members (
 family_id uuid not null references public.families(id) on delete restrict,
 user_id uuid not null references auth.users(id) on delete restrict,
 slot text not null check (slot in ('A','B')),
 display_name text not null check (char_length(btrim(display_name)) between 1 and 32),
 joined_at timestamptz not null default now(),
 primary key (family_id, user_id),
 unique (family_id, slot),
 unique (user_id)
);
create table codays_private.family_invitations (
 id uuid primary key default gen_random_uuid(),
 family_id uuid not null,
 inviter_id uuid not null,
 target_email text not null check (target_email = lower(btrim(target_email)) and char_length(target_email) between 3 and 254),
 token_hash bytea not null unique check (octet_length(token_hash)=32),
 created_at timestamptz not null default now(),
 expires_at timestamptz not null,
 status text not null default 'pending' check (status in ('pending','consumed','revoked')),
 consumed_at timestamptz,
 foreign key (family_id, inviter_id) references public.family_members(family_id,user_id) on delete restrict,
 check (expires_at > created_at),
 check ((status='consumed') = (consumed_at is not null))
);
create unique index family_one_pending_invite on codays_private.family_invitations(family_id) where status='pending';
create index family_invite_rate_idx on codays_private.family_invitations(inviter_id,created_at);

alter table public.families enable row level security;
alter table public.family_members enable row level security;
alter table codays_private.family_invitations enable row level security;
revoke all on public.families, public.family_members, codays_private.family_invitations from public, anon, authenticated;
grant select on public.families, public.family_members to authenticated;

create function codays_private.verified_email() returns text
language sql stable security definer set search_path = ''
as $$ select lower(btrim(u.email)) from auth.users u
 where u.id=(select auth.uid()) and u.email_confirmed_at is not null
 and not coalesce(u.is_anonymous,false) and (u.banned_until is null or u.banned_until<=now())
 and u.email is not null and btrim(u.email)<>'' $$;
revoke all on function codays_private.verified_email() from public,anon,authenticated;

create function codays_private.is_family_member(fid uuid) returns boolean
language sql stable security definer set search_path = ''
as $$ select codays_private.verified_email() is not null and exists(
 select 1 from public.family_members m where m.family_id=fid and m.user_id=(select auth.uid())
) $$;
revoke all on function codays_private.is_family_member(uuid) from public,anon,authenticated;
grant execute on function codays_private.is_family_member(uuid) to authenticated;
create policy family_read on public.families for select to authenticated
using (codays_private.is_family_member(id));
create policy family_members_read on public.family_members for select to authenticated
using (codays_private.is_family_member(family_id));

-- All mutations remain private and ungranted until the release gate.
create function codays_private.create_family(p_name text) returns uuid
language plpgsql security definer set search_path=''
as $$
declare uid uuid:=auth.uid(); fid uuid;
begin
 if uid is null or codays_private.verified_email() is null then raise exception 'Access denied' using errcode='42501'; end if;
 if p_name is null or char_length(btrim(p_name)) not between 1 and 32 then raise exception 'Invalid name' using errcode='22023'; end if;
 if exists(select 1 from public.family_members where user_id=uid) then raise exception 'Already a member' using errcode='23505'; end if;
 insert into public.families default values returning id into fid;
 insert into public.family_members(family_id,user_id,slot,display_name) values(fid,uid,'A',btrim(p_name));
 return fid;
end $$;
revoke all on function codays_private.create_family(text) from public,anon,authenticated;

create function codays_private.issue_invite(fid uuid,p_email text) returns text
language plpgsql security definer set search_path=''
as $$
declare uid uuid:=auth.uid(); own_email text:=codays_private.verified_email(); target text:=lower(btrim(p_email)); tok text;
begin
 if uid is null or own_email is null or not codays_private.is_family_member(fid) then raise exception 'Access denied' using errcode='42501'; end if;
 if target is null or char_length(target)>254 or target !~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$' or target=own_email then raise exception 'Invalid invitation email' using errcode='22023'; end if;
 perform 1 from public.families where id=fid for update;
 if (select count(*) from public.family_members where family_id=fid)<>1 then raise exception 'Family unavailable' using errcode='22023'; end if;
 if (select count(*) from codays_private.family_invitations where inviter_id=uid and created_at>now()-interval '24 hours')>=5 then raise exception 'Invitation limit reached' using errcode='22023'; end if;
 update codays_private.family_invitations set status='revoked' where family_id=fid and status='pending';
 tok:=replace(gen_random_uuid()::text,'-','')||replace(gen_random_uuid()::text,'-','');
 insert into codays_private.family_invitations(family_id,inviter_id,target_email,token_hash,expires_at)
 values(fid,uid,target,sha256(convert_to(tok,'UTF8')),now()+interval '72 hours');
 return tok;
end $$;
revoke all on function codays_private.issue_invite(uuid,text) from public,anon,authenticated;

create function codays_private.redeem_invite(p_token text,p_name text) returns uuid
language plpgsql security definer set search_path=''
as $$
declare uid uuid:=auth.uid(); own_email text:=codays_private.verified_email(); fid uuid; inv codays_private.family_invitations%rowtype; h bytea;
begin
 if uid is null or own_email is null then raise exception 'Access denied' using errcode='42501'; end if;
 if p_token is null or p_token !~ '^[a-f0-9]{64}$' or p_name is null or char_length(btrim(p_name)) not between 1 and 32 then raise exception 'Invalid invitation' using errcode='22023'; end if;
 h:=sha256(convert_to(p_token,'UTF8'));
 select family_id into fid from codays_private.family_invitations where token_hash=h;
 if fid is null then raise exception 'Invalid invitation' using errcode='22023'; end if;
 perform 1 from public.families where id=fid for update;
 select * into inv from codays_private.family_invitations where token_hash=h for update;
 if not found or inv.status<>'pending' or inv.expires_at<=now() or inv.target_email<>own_email or inv.inviter_id=uid
 or exists(select 1 from public.family_members where user_id=uid)
 or (select count(*) from public.family_members where family_id=fid)<>1
 then raise exception 'Invalid invitation' using errcode='22023'; end if;
 insert into public.family_members(family_id,user_id,slot,display_name) values(fid,uid,'B',btrim(p_name));
 update codays_private.family_invitations set status='consumed',consumed_at=now() where id=inv.id;
 return fid;
end $$;
revoke all on function codays_private.redeem_invite(text,text) from public,anon,authenticated;

create function codays_private.revoke_invite(fid uuid) returns void
language plpgsql security definer set search_path=''
as $$
begin
 if not codays_private.is_family_member(fid) then raise exception 'Access denied' using errcode='42501'; end if;
 perform 1 from public.families where id=fid for update;
 update codays_private.family_invitations set status='revoked' where family_id=fid and inviter_id=auth.uid() and status='pending';
end $$;
revoke all on function codays_private.revoke_invite(uuid) from public,anon,authenticated;
