begin;

alter table sleepcoach.parents
add column membership_id uuid not null
default gen_random_uuid() unique;

drop function public.sc_profiles();

create function public.sc_profiles()
returns table(
    profile_id uuid,
    is_owner boolean,
    membership_id uuid
)
language sql stable security definer set search_path = '' as $$
    select b.id, b.owner_id = auth.uid(), p.membership_id
    from sleepcoach.profiles b
    left join sleepcoach.parents p
      on p.profile_id = b.id
      and p.account_id = auth.uid()
    where b.owner_id = auth.uid()
       or p.membership_id is not null
$$;

alter function public.sc_apply(uuid,uuid,uuid,bigint,jsonb)
set schema sleepcoach;

revoke execute on function
sleepcoach.sc_apply(uuid,uuid,uuid,bigint,jsonb)
from public, anon, authenticated;

create function public.sc_apply(
    p_profile uuid,
    p_operation uuid,
    p_record uuid,
    p_base bigint,
    p_value jsonb,
    p_membership uuid default null
) returns bigint
language plpgsql security definer set search_path = '' as $$
begin
    perform sleepcoach.require_access(
        p_profile, p_membership is null
    );

    if p_membership is not null and not exists (
        select from sleepcoach.parents
        where profile_id = p_profile
        and account_id = auth.uid()
        and membership_id = p_membership
    ) then
        raise insufficient_privilege;
    end if;

    return sleepcoach.sc_apply(
        p_profile,p_operation,p_record,p_base,p_value
    );
end $$;

revoke execute on function
public.sc_profiles(),
public.sc_apply(uuid,uuid,uuid,bigint,jsonb,uuid)
from public, anon, authenticated;

grant execute on function
public.sc_profiles(),
public.sc_apply(uuid,uuid,uuid,bigint,jsonb,uuid)
to authenticated;

commit;
