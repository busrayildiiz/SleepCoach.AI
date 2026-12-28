begin;
do $$
declare
  a uuid := gen_random_uuid(); b uuid := gen_random_uuid(); stranger uuid := gen_random_uuid();
  p uuid := gen_random_uuid(); r uuid := gen_random_uuid(); token uuid; m uuid; op uuid := gen_random_uuid();
  nap jsonb := '{"time":800000000,"kind":"nap","duration":0,"isOngoing":true}';
  done jsonb := '{"time":800000000,"kind":"nap","duration":30,"isOngoing":false,"endDate":800001800}';
begin
  insert into auth.users(id) values(a),(b),(stranger);
  set local role authenticated;
  perform set_config('request.jwt.claim.sub',a::text,true);
  perform public.sc_create_profile(p);
  token := public.sc_invite(p,b);
  perform set_config('request.jwt.claim.sub',stranger::text,true);
  begin perform public.sc_accept(token); raise exception 'wrong recipient'; exception when insufficient_privilege then null; end;
  begin perform public.sc_caregiver_snapshot(p,null); raise exception 'foreign snapshot'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',b::text,true);
  perform public.sc_accept(token);
  select membership_id into strict m from public.sc_profiles() where profile_id=p;
  perform public.sc_apply(p,op,r,0,nap,m);
  perform public.sc_apply(p,op,r,0,nap,m);
  if public.sc_caregiver_snapshot(p,m)->r::text->>'caregiver' is not null then raise exception 'own alert'; end if;
  perform set_config('request.jwt.claim.sub',a::text,true);
  if public.sc_caregiver_snapshot(p,null)->r::text->>'caregiver' is distinct from 'started' then raise exception 'start'; end if;
  begin perform public.sc_apply(p,gen_random_uuid(),r,0,nap,null); raise exception 'stale accepted'; exception when sqlstate 'PT409' then null; end;
  perform public.sc_apply(p,gen_random_uuid(),r,1,done,null);
  perform set_config('request.jwt.claim.sub',b::text,true);
  if public.sc_caregiver_snapshot(p,m)->r::text->>'caregiver' is distinct from 'ended' then raise exception 'end'; end if;
  perform set_config('request.jwt.claim.sub',a::text,true);
  perform public.sc_remove_parent(p,b);
  token := public.sc_invite(p,b);
  perform set_config('request.jwt.claim.sub',b::text,true);
  begin perform public.sc_caregiver_snapshot(p,m); raise exception 'revoked read'; exception when insufficient_privilege then null; end;
  perform public.sc_accept(token);
  begin perform public.sc_apply(p,gen_random_uuid(),r,2,done,m); raise exception 'old queue'; exception when insufficient_privilege then null; end;
  begin perform public.sc_caregiver_snapshot(p,m); raise exception 'old session'; exception when insufficient_privilege then null; end;
end $$;
rollback;
