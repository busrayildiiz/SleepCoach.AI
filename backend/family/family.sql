-- Local prototype. Requires Supabase-compatible auth.users, auth.uid() and roles.
begin;
create schema family;
revoke all on schema family from public, anon, authenticated;
grant usage on schema family to authenticated;

-- The owner is intrinsic to a profile. A second parent cannot acquire ownership
-- through an invite. Restrict account removal until ownership is resolved.
create table family.profiles (
    id uuid primary key,
    owner_id uuid not null references auth.users(id) on delete restrict
);
create index profiles_owner on family.profiles(owner_id);
create table family.parents (
    profile_id uuid references family.profiles on delete cascade,
    account_id uuid references auth.users on delete cascade,
    primary key (profile_id, account_id)
);
create index parents_account on family.parents(account_id);
create table family.invites (
    id uuid primary key default gen_random_uuid(),
    profile_id uuid not null references family.profiles on delete cascade,
    recipient uuid not null references auth.users on delete cascade,
    expires_at timestamptz not null,
    unique (profile_id, recipient)
);
create index invites_recipient on family.invites(recipient);

-- Only synthetic events for access tests. Not the migration format.
create table family.events (
    profile_id uuid references family.profiles on delete cascade,
    id uuid,
    kind text not null check (kind in ('dayNap', 'nightSleep', 'morningWake')),
    observed_at timestamptz not null check (isfinite(observed_at)),
    revision bigint not null default 1,
    primary key (profile_id, id)
);

alter table family.profiles enable row level security;
alter table family.parents enable row level security;
alter table family.invites enable row level security;
alter table family.events enable row level security;
revoke all on all tables in schema family from public, anon, authenticated;
grant select on family.profiles, family.parents, family.invites, family.events to authenticated;

create policy own_membership on family.parents for select to authenticated
    using (account_id = (select auth.uid()));
create policy visible_profiles on family.profiles for select to authenticated
    using (owner_id = (select auth.uid()) or exists (
        select 1 from family.parents p where p.profile_id = profiles.id
    ));
create policy visible_events on family.events for select to authenticated
    using (exists (select 1 from family.profiles b where b.id = events.profile_id));
create policy incoming_invites on family.invites for select to authenticated
    using (recipient = (select auth.uid()) and expires_at > statement_timestamp());

-- No caller-supplied actor ID. Definer functions must be owned by the trusted
-- migration role. Explicitly check access on every write, including retries.
create function family.create_profile(p_id uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
begin
    insert into family.profiles values (p_id, auth.uid());
    return p_id;
end $$;

create function family.invite_parent(p_profile uuid, p_recipient uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare token uuid;
begin
    perform 1 from family.profiles where id = p_profile and owner_id = auth.uid() for update;
    if not found or p_recipient = auth.uid() or exists (
        select 1 from family.parents where profile_id = p_profile and account_id = p_recipient
    ) then
        raise insufficient_privilege;
    end if;
    insert into family.invites(profile_id, recipient, expires_at)
        values (p_profile, p_recipient, clock_timestamp() + interval '24 hours')
        on conflict (profile_id, recipient) do update
        set id = excluded.id, expires_at = excluded.expires_at
        returning id into token;
    return token;
end $$;

create function family.accept_invite(p_token uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare target uuid;
begin
    -- Lock the same profile first as invitation, revocation and event writes.
    select b.id into target from family.profiles b
        join family.invites i on i.profile_id = b.id
        where i.id = p_token and i.recipient = auth.uid() for update of b;
    delete from family.invites where id = p_token and profile_id = target
        and recipient = auth.uid() and expires_at > clock_timestamp();
    if not found then raise insufficient_privilege; end if;
    insert into family.parents values (target, auth.uid());
    return target;
end $$;

create function family.revoke_parent(p_profile uuid, p_account uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
    perform 1 from family.profiles where id = p_profile and owner_id = auth.uid() for update;
    if not found or p_account = auth.uid() then raise insufficient_privilege; end if;
    delete from family.invites where profile_id = p_profile and recipient = p_account;
    delete from family.parents where profile_id = p_profile and account_id = p_account;
end $$;

create function family.save_event(p_profile uuid, p_id uuid, p_kind text,
                                  p_observed timestamptz, p_expected bigint)
returns bigint language plpgsql security definer set search_path = '' as $$
declare owner_account uuid;
declare result bigint;
begin
    select owner_id into owner_account from family.profiles where id = p_profile for update;
    if not found or auth.uid() is null or (owner_account <> auth.uid() and not exists (
        select 1 from family.parents where profile_id = p_profile and account_id = auth.uid()
    )) then raise insufficient_privilege; end if;
    if p_expected = 0 then
        insert into family.events(profile_id, id, kind, observed_at)
            values (p_profile, p_id, p_kind, p_observed)
            on conflict do nothing returning revision into result;
    else
        update family.events set observed_at = p_observed, revision = revision + 1
            where profile_id = p_profile and id = p_id and kind = p_kind and revision = p_expected
            returning revision into result;
    end if;
    if result is null then raise exception 'event revision conflict'; end if;
    return result;
end $$;

revoke execute on all functions in schema family from public, anon, authenticated;
grant execute on all functions in schema family to authenticated;
commit;
