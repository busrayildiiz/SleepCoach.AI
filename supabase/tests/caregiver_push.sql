begin;
do $$
declare
  a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); p uuid:=gen_random_uuid();
  sa uuid:=gen_random_uuid(); sb uuid:=gen_random_uuid(); r uuid:=gen_random_uuid();
  da uuid:=gen_random_uuid(); db uuid:=gen_random_uuid(); m uuid; nonce uuid; result text;
  ts numeric:=extract(epoch from now())-978307200;
  nap jsonb:=jsonb_build_object('time',ts-60,'kind','nap','duration',0,'isOngoing',true);
  finished jsonb:=jsonb_build_object('time',ts-60,'endDate',ts,'kind','nap','duration',1,'isOngoing',false);
begin
  if not sleepcoach.push_quiet('2026-01-01 19:00Z','Europe/Istanbul',1320,420)
    or not sleepcoach.push_quiet('2026-01-02 03:59Z','Europe/Istanbul',1320,420)
    or sleepcoach.push_quiet('2026-01-02 04:00Z','Europe/Istanbul',1320,420)
    or not sleepcoach.push_quiet('2026-07-01 16:00Z','America/New_York',720,780)
    or sleepcoach.push_quiet('2026-01-01 16:00Z','America/New_York',720,780)
    then raise exception 'quiet boundaries or DST'; end if;
  insert into auth.users(id) values(a),(b);
  insert into auth.sessions(id,user_id) values(sa,a),(sb,b);
  set local role authenticated;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'session_id',sa)::text,true);
  perform public.sc_create_profile(p);
  nonce:=public.sc_invite(p,b);
  perform public.sc_register_push(da,repeat('a',64),p,null,'UTC',null,null);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',b,'session_id',sb)::text,true);
  begin perform public.sc_register_push(db,repeat('b',64),p,null,'UTC',null,null);
    raise exception 'foreign registration'; exception when insufficient_privilege then null; end;
  perform public.sc_accept(nonce);
  select membership_id into strict m from public.sc_profiles() where profile_id=p;
  perform public.sc_register_push(db,repeat('b',64),p,m,'UTC',null,null);
  perform public.sc_apply(p,gen_random_uuid(),r,0,nap,m);
  reset role;
  select ticket into strict nonce from sleepcoach.push_tickets where profile_id=p;
  if not exists(select from net.http_request_queue where convert_from(body,'UTF8')::jsonb->>'ticket'=nonce::text)
     then raise exception 'missing HTTP webhook'; end if;
  set local role authenticated;
  begin perform public.sc_claim_push(nonce); raise exception 'claim exposed'; exception when insufficient_privilege then null; end;
  reset role;
  select event into strict result from public.sc_claim_push(nonce) where token=repeat('a',64);
  if result <> 'started' or exists(select from public.sc_claim_push(nonce)) then raise exception 'duplicate'; end if;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'session_id',sa)::text,true);
  perform public.sc_apply(p,gen_random_uuid(),r,1,finished,null);
  select ticket into strict nonce from sleepcoach.push_tickets where profile_id=p;
  select event into strict result from public.sc_claim_push(nonce) where token=repeat('b',64);
  if result <> 'ended' then raise exception 'wrong event'; end if;
  perform public.sc_apply(p,gen_random_uuid(),gen_random_uuid(),0,nap,null);
  select ticket into strict nonce from sleepcoach.push_tickets where profile_id=p;
  update sleepcoach.push_devices set quiet_start=(extract(hour from now() at time zone 'UTC')::int*60),
    quiet_end=(extract(hour from now() at time zone 'UTC')::int*60+120)%1440 where installation=db;
  if exists(select from public.sc_claim_push(nonce)) then raise exception 'quiet at claim'; end if;
  perform public.sc_apply(p,gen_random_uuid(),gen_random_uuid(),0,nap,null);
  if exists(select from sleepcoach.push_tickets where profile_id=p) then raise exception 'quiet at enqueue'; end if;
  update sleepcoach.push_devices set quiet_start=null,quiet_end=null where installation=db;
  perform public.sc_apply(p,gen_random_uuid(),gen_random_uuid(),0,nap,null);
  select ticket into strict nonce from sleepcoach.push_tickets where profile_id=p;
  perform public.sc_remove_parent(p,b);
  if exists(select from public.sc_claim_push(nonce)) then raise exception 'revoked'; end if;
  perform public.sc_unregister_push(da);
  if exists(select from sleepcoach.push_devices where installation=da) then raise exception 'unregister'; end if;
end $$;
rollback;
