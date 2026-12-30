begin;
-- Swift JSONEncoder dates are seconds since 2001-01-01 UTC. Keep the original
-- numbers, including fractional seconds. Do not infer local dates or end times.
create function sleepcoach.valid_event(v jsonb) returns boolean
language sql immutable strict set search_path = '' as $$
    select coalesce(
        jsonb_typeof(v) = 'object' and jsonb_typeof(v->'time') = 'number'
        and abs((v->>'time')::numeric) < 300000000000
        and case v->>'kind'
        when 'morningWake' then
            v - array['kind','time','day'] = '{}'::jsonb
            and jsonb_typeof(v->'day') = 'number' and abs((v->>'day')::numeric) < 300000000000
        else
            v->>'kind' in ('nap','nightSleep','awakeBreak')
            and v - array['kind','time','duration','isOngoing','endDate','createdAt','parentNapID'] = '{}'::jsonb
            and jsonb_typeof(v->'duration') = 'number' and (v->>'duration') ~ '^[0-9]{1,9}$'
            and jsonb_typeof(v->'isOngoing') = 'boolean'
            and (not (v ? 'createdAt') or (jsonb_typeof(v->'createdAt') = 'number'
                and abs((v->>'createdAt')::numeric) < 300000000000))
            and (not (v ? 'endDate') or (jsonb_typeof(v->'endDate') = 'number'
                and (v->>'endDate')::numeric > (v->>'time')::numeric
                and (v->>'endDate')::numeric < 300000000000 and v->'isOngoing' = 'false'::jsonb))
            and case when v->>'kind' = 'awakeBreak' then jsonb_typeof(v->'parentNapID') = 'string'
                else not (v ? 'parentNapID') end
        end, false)
$$;
revoke execute on function sleepcoach.valid_event(jsonb) from public, anon, authenticated;

-- One UUID namespace per profile, matching OfflineSync.Replica.
-- SQL NULL is a tombstone. No observation payload survives deletion.
create table sleepcoach.observations (
    profile_id uuid references sleepcoach.profiles on delete cascade,
    record_id uuid,
    revision bigint not null check (revision > 0 and revision < 9223372036854775807),
    value jsonb check (value is null or sleepcoach.valid_event(value)),
    parent_id uuid generated always as ((value->>'parentNapID')::uuid) stored,
    primary key (profile_id, record_id),
    foreign key (profile_id, parent_id) references sleepcoach.observations(profile_id, record_id)
);
create index observation_parent on sleepcoach.observations(profile_id, parent_id) where parent_id is not null;
create table sleepcoach.receipts (
    profile_id uuid references sleepcoach.profiles on delete cascade,
    operation_id uuid,
    actor uuid not null references auth.users(id) on delete cascade,
    fingerprint bytea not null,
    revision bigint not null,
    primary key (profile_id, operation_id)
);
create index receipt_account on sleepcoach.receipts(actor);
alter table sleepcoach.observations enable row level security;
alter table sleepcoach.receipts enable row level security;
revoke all on sleepcoach.observations, sleepcoach.receipts from public, anon, authenticated;

create function public.sc_apply(p_profile uuid, p_operation uuid, p_record uuid,
                                p_base bigint, p_value jsonb) returns bigint
language plpgsql security definer set search_path = '' as $$
declare
    prior sleepcoach.receipts%rowtype;
    current_row sleepcoach.observations%rowtype;
    signature bytea;
    parent uuid;
begin
    perform sleepcoach.require_access(p_profile, false);
    if p_record is null or p_operation is null or p_base is null or p_base < 0
        or p_base >= 9223372036854775806 or pg_column_size(p_value) > 4096 then
        raise invalid_parameter_value;
    end if;
    signature := sha256(convert_to(jsonb_build_array(p_record, p_base, p_value)::text, 'UTF8'));
    select * into prior from sleepcoach.receipts where profile_id = p_profile and operation_id = p_operation;
    if found then
        if prior.actor <> auth.uid() or prior.fingerprint <> signature then raise invalid_parameter_value; end if;
        return prior.revision;
    end if;

    select * into current_row from sleepcoach.observations where profile_id = p_profile and record_id = p_record;
    if (found and (current_row.revision <> p_base or current_row.value is null))
        or (not found and (p_base <> 0 or p_value is null)) then
        raise exception 'revision_conflict' using errcode = 'PT409';
    end if;
    if p_value is not null and not sleepcoach.valid_event(p_value) then raise invalid_parameter_value; end if;
    parent := (p_value->>'parentNapID')::uuid;
    if parent is not null and (parent = p_record or not exists (
        select from sleepcoach.observations where profile_id = p_profile and record_id = parent
            and value->>'kind' in ('nap','nightSleep')
    )) then raise exception 'missing_sleep' using errcode = 'PT409'; end if;
    if (p_value is null or p_value->>'kind' not in ('nap','nightSleep')) and exists (
        select from sleepcoach.observations where profile_id = p_profile and parent_id = p_record
    ) then raise exception 'attached_breaks' using errcode = 'PT409'; end if;

    insert into sleepcoach.observations(profile_id,record_id,revision,value)
        values (p_profile,p_record,p_base+1,p_value)
        on conflict (profile_id,record_id) do update set revision = excluded.revision, value = excluded.value;
    insert into sleepcoach.receipts values (p_profile,p_operation,auth.uid(),signature,p_base+1);
    return p_base+1;
end $$;

-- Scalar JSON avoids Data API row limits truncating a complete snapshot.
create function public.sc_snapshot(p_profile uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
    perform sleepcoach.require_access(p_profile, false);
    return (select coalesce(jsonb_object_agg(record_id::text,
        jsonb_build_object('revision', revision, 'value', value)), '{}'::jsonb)
        from sleepcoach.observations where profile_id = p_profile);
end $$;
revoke execute on function public.sc_apply(uuid,uuid,uuid,bigint,jsonb), public.sc_snapshot(uuid)
    from public, anon, authenticated;
grant execute on function public.sc_apply(uuid,uuid,uuid,bigint,jsonb), public.sc_snapshot(uuid)
    to authenticated;
commit;
