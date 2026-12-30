-- sleepcoach-dev only. APNs sandbox, no personal sleep history.
create extension if not exists pg_net with schema extensions;

create table sleepcoach.push_devices (
  installation uuid primary key,
  token text unique not null check (length(token) between 32 and 512 and token ~ '^[0-9a-f]+$'),
  account uuid not null references auth.users on delete cascade,
  session_id uuid not null references auth.sessions on delete cascade,
  profile_id uuid not null references sleepcoach.profiles on delete cascade,
  membership uuid,
  zone text not null,
  quiet_start integer,
  quiet_end integer,
  registration uuid not null unique default gen_random_uuid(),
  check ((quiet_start is null and quiet_end is null) or
         (quiet_start is not null and quiet_end is not null and quiet_start between 0 and 1439
          and quiet_end between 0 and 1439 and quiet_start <> quiet_end))
);
create index push_profiles on sleepcoach.push_devices(profile_id);
create index push_sessions on sleepcoach.push_devices(session_id);
create table sleepcoach.push_tickets (
  ticket uuid primary key default gen_random_uuid(),
  registration uuid not null references sleepcoach.push_devices(registration) on delete cascade,
  profile_id uuid not null,
  record_id uuid not null,
  revision bigint not null,
  expires timestamptz not null default clock_timestamp() + interval '60 seconds',
  unique(registration,profile_id,record_id,revision)
);
alter table sleepcoach.push_devices enable row level security;
alter table sleepcoach.push_tickets enable row level security;
revoke all on sleepcoach.push_devices, sleepcoach.push_tickets from public,anon,authenticated;

create function public.sc_register_push(p_installation uuid, p_token text, p_profile uuid,
 p_membership uuid, p_zone text, p_start integer, p_end integer)
returns void language plpgsql security definer set search_path='' as $$
declare sid uuid := (auth.jwt()->>'session_id')::uuid;
begin
  if auth.uid() is null or not exists(select from auth.sessions where id=sid and user_id=auth.uid()
      and (not_after is null or not_after > now())) then raise insufficient_privilege; end if;
  perform sleepcoach.require_access(p_profile,p_membership is null);
  if p_membership is not null and not exists(select from sleepcoach.parents
    where profile_id=p_profile and account_id=auth.uid() and membership_id=p_membership)
    then raise insufficient_privilege; end if;
  if not exists(select from pg_catalog.pg_timezone_names where name=p_zone) then raise invalid_parameter_value; end if;
  delete from sleepcoach.push_devices where installation=p_installation or token=p_token;
  insert into sleepcoach.push_devices(installation,token,account,session_id,profile_id,membership,zone,quiet_start,quiet_end)
    values(p_installation,p_token,auth.uid(),sid,p_profile,p_membership,p_zone,p_start,p_end);
end $$;
create function public.sc_unregister_push(p_installation uuid)
returns void language sql security definer set search_path='' as $$
  delete from sleepcoach.push_devices where installation=p_installation and account=auth.uid()
    and session_id=(auth.jwt()->>'session_id')::uuid
$$;
revoke all on function public.sc_register_push(uuid,text,uuid,uuid,text,integer,integer), public.sc_unregister_push(uuid) from public,anon;
grant execute on function public.sc_register_push(uuid,text,uuid,uuid,text,integer,integer), public.sc_unregister_push(uuid) to authenticated;

create function sleepcoach.push_quiet(at_time timestamptz, zone_name text, a int, b int)
returns boolean language sql stable set search_path='' as $$
  select case when a is null then false when a < b then m>=a and m<b else m>=a or m<b end
  from (select extract(hour from t)*60 + extract(minute from t) m
        from (select at_time at time zone zone_name t) as wall) as minutes
$$;
revoke all on function sleepcoach.push_quiet(timestamptz,text,int,int) from public,anon,authenticated;

-- Both enqueue and claim use the current recipient, session, membership and local clock.
create view sleepcoach.eligible_push with (security_invoker=true) as
select d.registration,d.token,c.profile_id,c.record_id,c.revision,c.event
from sleepcoach.caregiver_changes c
join sleepcoach.observations o using(profile_id,record_id,revision)
join sleepcoach.profiles f on f.id=c.profile_id
join sleepcoach.push_devices d on d.profile_id=c.profile_id and d.account<>c.actor
join auth.sessions s on s.id=d.session_id and s.user_id=d.account
where (s.not_after is null or s.not_after>now())
  and ((d.membership is null and f.owner_id=d.account) or exists (
    select from sleepcoach.parents p where p.profile_id=d.profile_id and p.account_id=d.account and p.membership_id=d.membership))
  and (f.owner_id=c.actor or exists(select from sleepcoach.parents p where p.profile_id=c.profile_id and p.account_id=c.actor))
  and not sleepcoach.push_quiet(clock_timestamp(),d.zone,d.quiet_start,d.quiet_end)
  and not sleepcoach.push_quiet(c.changed_at,d.zone,d.quiet_start,d.quiet_end)
  and (case when c.event='started' then o.value->>'time' else o.value->>'endDate' end)::numeric
      between extract(epoch from clock_timestamp())-978307200-300 and extract(epoch from clock_timestamp())-978307200+30;
revoke all on sleepcoach.eligible_push from public,anon,authenticated;

create function sleepcoach.enqueue_push() returns trigger language plpgsql security definer set search_path='' as $$
declare nonce uuid;
begin
  delete from sleepcoach.push_tickets where expires <= clock_timestamp();
  for nonce in
    insert into sleepcoach.push_tickets(registration,profile_id,record_id,revision)
    select registration,profile_id,record_id,revision from sleepcoach.eligible_push
      where profile_id=new.profile_id and record_id=new.record_id and revision=new.revision
    on conflict do nothing returning ticket
  loop
    perform net.http_post(url:='https://hdhjnkyqazwspuxodaku.supabase.co/functions/v1/caregiver-push',
      body:=jsonb_build_object('ticket',nonce),timeout_milliseconds:=10000);
  end loop;
  return new;
exception when others then
  raise warning 'Caregiver push enqueue unavailable: %', sqlstate;
  return new;
end $$;
revoke all on function sleepcoach.enqueue_push() from public,anon,authenticated;
create trigger enqueue_push after insert or update on sleepcoach.caregiver_changes
for each row execute function sleepcoach.enqueue_push();

create function public.sc_claim_push(p_ticket uuid)
returns table (registration uuid, token text, event text) language sql security definer set search_path='' as $$
  with claimed as (delete from sleepcoach.push_tickets where ticket=p_ticket returning *)
  select e.registration,e.token,e.event from claimed t join sleepcoach.eligible_push e
    using(registration,profile_id,record_id,revision) where t.expires>clock_timestamp()
$$;
create function public.sc_retire_push(p_registration uuid)
returns void language sql security definer set search_path='' as $$
  delete from sleepcoach.push_devices where registration=p_registration
$$;
revoke all on function public.sc_claim_push(uuid),public.sc_retire_push(uuid) from public,anon,authenticated;
grant execute on function public.sc_claim_push(uuid),public.sc_retire_push(uuid) to service_role;
