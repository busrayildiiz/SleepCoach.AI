begin;
-- Keep only the retired random ID to block delayed profile creation retries.
create table sleepcoach.retired_profiles (id uuid primary key);
alter table sleepcoach.retired_profiles enable row level security;
revoke all on sleepcoach.retired_profiles from public, anon, authenticated;

create function sleepcoach.reject_retired_id() returns trigger
language plpgsql set search_path = '' as $$
begin
    if exists (select from sleepcoach.retired_profiles where id = new.id)
        then raise insufficient_privilege; end if;
    return new;
end $$;
revoke execute on function sleepcoach.reject_retired_id() from public, anon, authenticated;
create trigger reject_retired after insert on sleepcoach.profiles
    for each row execute function sleepcoach.reject_retired_id();

create function public.sc_delete_profile(p_profile uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
    perform sleepcoach.require_access(p_profile, true);
    insert into sleepcoach.retired_profiles values (p_profile);
    delete from sleepcoach.profiles where id = p_profile;
end $$;
revoke execute on function public.sc_delete_profile(uuid) from public, anon, authenticated;
grant execute on function public.sc_delete_profile(uuid) to authenticated;
commit;
