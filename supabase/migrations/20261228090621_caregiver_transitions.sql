-- Development only. Existing observations never generate catch-up alerts.
create table sleepcoach.caregiver_changes (
  profile_id uuid not null,
  record_id uuid not null,
  revision bigint not null,
  actor uuid references auth.users(id) on delete set null,
  changed_at timestamptz not null default clock_timestamp(),
  event text not null check (event in ('started','ended')),
  primary key (profile_id,record_id),
  foreign key (profile_id,record_id) references sleepcoach.observations(profile_id,record_id) on delete cascade
);
alter table sleepcoach.caregiver_changes enable row level security;
revoke all on sleepcoach.caregiver_changes from public, anon, authenticated;

create function sleepcoach.capture_caregiver_change() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  action text;
begin
  if auth.uid() is null or new.value is null or new.value->>'kind' not in ('nap','nightSleep') then return new; end if;
  if tg_op = 'INSERT' and new.value->>'isOngoing' = 'true' then
    action := 'started';
  elsif tg_op = 'UPDATE' and old.value->>'isOngoing' = 'true' and new.value->>'isOngoing' = 'false' then
    action := 'ended';
  else return new;
  end if;
  insert into sleepcoach.caregiver_changes(profile_id,record_id,revision,actor,event)
    values(new.profile_id,new.record_id,new.revision,auth.uid(),action)
    on conflict(profile_id,record_id) do update set revision=excluded.revision,
      actor=excluded.actor,event=excluded.event,changed_at=excluded.changed_at;
  return new;
end $$;
revoke all on function sleepcoach.capture_caregiver_change() from public, anon, authenticated;
create trigger capture_caregiver_change after insert or update on sleepcoach.observations
for each row execute function sleepcoach.capture_caregiver_change();

create function public.sc_caregiver_snapshot(p_profile uuid, p_membership uuid default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform sleepcoach.require_access(p_profile, p_membership is null);
  if p_membership is not null and not exists (
    select from sleepcoach.parents where profile_id=p_profile and account_id=auth.uid()
    and membership_id=p_membership
  ) then raise insufficient_privilege; end if;
  return (select coalesce(jsonb_object_agg(o.record_id::text,
    jsonb_build_object('revision',o.revision,'value',o.value,'caregiver',
      case when c.actor <> auth.uid() and c.changed_at > clock_timestamp() - interval '5 minutes'
      then c.event end)), '{}'::jsonb)
    from sleepcoach.observations o left join sleepcoach.caregiver_changes c
    using(profile_id,record_id,revision) where o.profile_id=p_profile);
end $$;
revoke all on function public.sc_caregiver_snapshot(uuid,uuid) from public, anon;
grant execute on function public.sc_caregiver_snapshot(uuid,uuid) to authenticated;
