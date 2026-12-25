-- Run as the trusted migration owner. Only the explicitly granted RPCs are public API.
begin;
create schema sleepcoach;
revoke all on schema sleepcoach from public, anon, authenticated;

create table sleepcoach.profiles (
    id uuid primary key,
    owner_id uuid not null references auth.users(id) on delete restrict
);
create index profiles_owner on sleepcoach.profiles(owner_id);

create table sleepcoach.parents (
    profile_id uuid references sleepcoach.profiles on delete cascade,
    account_id uuid references auth.users(id) on delete cascade,
    primary key (profile_id, account_id)
);
create index parents_account on sleepcoach.parents(account_id);

create table sleepcoach.invites (
    id uuid primary key default gen_random_uuid(),
    profile_id uuid not null references sleepcoach.profiles on delete cascade,
    recipient uuid not null references auth.users(id) on delete cascade,
    expires_at timestamptz not null,
    unique (profile_id, recipient)
);
create index invites_recipient on sleepcoach.invites(recipient);
alter table sleepcoach.profiles enable row level security;
alter table sleepcoach.parents enable row level security;
alter table sleepcoach.invites enable row level security;
revoke all on all tables in schema sleepcoach from public, anon, authenticated;

-- Every write serializes on the profile before checking current membership.
create function sleepcoach.require_access(p_profile uuid, owner_only boolean)
returns void language plpgsql set search_path = '' as $$
declare
    actor uuid := auth.uid();
    owner_account uuid;
begin
    select owner_id into owner_account from sleepcoach.profiles where id = p_profile for update;
    if not found or actor is null or (actor <> owner_account and
        (owner_only or not exists (select from sleepcoach.parents
            where profile_id = p_profile and account_id = actor))) then
        raise insufficient_privilege;
    end if;
end $$;
revoke execute on function sleepcoach.require_access(uuid, boolean) from public, anon, authenticated;

create function public.sc_create_profile(p_profile uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
begin
    if auth.uid() is null then raise insufficient_privilege; end if;
    insert into sleepcoach.profiles values (p_profile, auth.uid()) on conflict do nothing;
    perform sleepcoach.require_access(p_profile, true);
    return p_profile;
end $$;

create function public.sc_profiles() returns table(profile_id uuid, is_owner boolean)
language sql stable security definer set search_path = '' as $$
    select b.id, b.owner_id = auth.uid() from sleepcoach.profiles b
    where b.owner_id = auth.uid() or exists (
        select from sleepcoach.parents p where p.profile_id = b.id and p.account_id = auth.uid()
    )
$$;

create function public.sc_invite(p_profile uuid, p_recipient uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare token uuid;
begin
    perform sleepcoach.require_access(p_profile, true);
    if p_recipient = auth.uid() or exists (
        select from sleepcoach.parents where profile_id = p_profile and account_id = p_recipient
    ) then raise insufficient_privilege; end if;
    insert into sleepcoach.invites(profile_id, recipient, expires_at)
        values (p_profile, p_recipient, clock_timestamp() + interval '24 hours')
        on conflict (profile_id, recipient) do update
        set id = excluded.id, expires_at = excluded.expires_at
        returning id into token;
    return token;
end $$;

create function public.sc_invitations() returns table(token uuid, sender uuid, expires_at timestamptz)
language sql stable security definer set search_path = '' as $$
    select i.id, b.owner_id, i.expires_at from sleepcoach.invites i
    join sleepcoach.profiles b on b.id = i.profile_id
    where i.recipient = auth.uid() and i.expires_at > statement_timestamp()
$$;

create function public.sc_accept(p_token uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare target uuid;
begin
    select b.id into target from sleepcoach.profiles b join sleepcoach.invites i on b.id = i.profile_id
        where i.id = p_token and i.recipient = auth.uid() for update of b;
    delete from sleepcoach.invites where id = p_token and profile_id = target
        and recipient = auth.uid() and expires_at > clock_timestamp();
    if not found then raise insufficient_privilege; end if;
    insert into sleepcoach.parents values (target, auth.uid());
    return target;
end $$;

create function public.sc_members(p_profile uuid) returns table(account_id uuid, pending boolean)
language plpgsql security definer set search_path = '' as $$
begin
    perform sleepcoach.require_access(p_profile, true);
    return query select p.account_id, false from sleepcoach.parents p where p.profile_id = p_profile
        union all select i.recipient, true from sleepcoach.invites i
        where i.profile_id = p_profile and i.expires_at > clock_timestamp();
end $$;

-- Owner can cancel an invite or revoke another parent. A parent may leave.
create function public.sc_remove_parent(p_profile uuid, p_account uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
    perform sleepcoach.require_access(p_profile, p_account is distinct from auth.uid());
    if exists (select from sleepcoach.profiles where id = p_profile and owner_id = p_account)
        then raise insufficient_privilege; end if;
    delete from sleepcoach.invites where profile_id = p_profile and recipient = p_account;
    delete from sleepcoach.parents where profile_id = p_profile and account_id = p_account;
end $$;

revoke execute on function public.sc_create_profile(uuid), public.sc_profiles(),
    public.sc_invite(uuid,uuid), public.sc_invitations(), public.sc_accept(uuid),
    public.sc_members(uuid), public.sc_remove_parent(uuid,uuid) from public, anon, authenticated;
grant execute on function public.sc_create_profile(uuid), public.sc_profiles(),
    public.sc_invite(uuid,uuid), public.sc_invitations(), public.sc_accept(uuid),
    public.sc_members(uuid), public.sc_remove_parent(uuid,uuid) to authenticated;
commit;
