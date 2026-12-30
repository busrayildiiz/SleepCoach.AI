-- Each assertion aborts the run on failure.
create function public.verify(ok boolean, label text) returns void language plpgsql as $$
begin
    if ok is not true then raise exception 'FAIL: %', label; end if;
    raise notice 'PASS: %', label;
end $$;
create function public.expect_error(stmt text, expected text, label text) returns void language plpgsql as $$
begin
    begin
        execute stmt;
    exception when others then
        if sqlstate <> expected then raise; end if;
        raise notice 'PASS: %', label;
        return;
    end;
    raise exception 'FAIL: %', label;
end $$;

\set a '00000000-0000-4000-8000-000000000001'
\set b '00000000-0000-4000-8000-000000000002'
\set c '00000000-0000-4000-8000-000000000003'
\set baby '10000000-0000-4000-8000-000000000001'
\set other '10000000-0000-4000-8000-000000000002'
\set night '20000000-0000-4000-8000-000000000001'
\set pause '20000000-0000-4000-8000-000000000002'
\set wake '20000000-0000-4000-8000-000000000003'
\set op '30000000-0000-4000-8000-000000000001'
\set sleep '{"kind":"nightSleep","time":800000000.12345,"duration":480,"endDate":800028800,"isOngoing":false,"createdAt":800000001}'
\set awake '{"kind":"awakeBreak","time":800003000,"duration":5,"isOngoing":false,"parentNapID":"20000000-0000-4000-8000-000000000001"}'
\set morning '{"kind":"morningWake","day":800020000,"time":800028800}'
select verify(count(*) = 6 and bool_and(relrowsecurity), 'all private tables enforce RLS')
from pg_class where relnamespace='sleepcoach'::regnamespace and relkind='r';
set role anon;
select expect_error('select * from public.sc_profiles()', '42501', 'anonymous access denied');
set role authenticated;
select expect_error('select * from sleepcoach.profiles', '42501', 'direct read denied');
select expect_error('delete from sleepcoach.observations', '42501', 'direct write denied');
select expect_error('select public.sc_create_profile(gen_random_uuid())', '42501', 'missing actor denied');
set request.jwt.claim.sub = :'a';
select verify(sc_create_profile(:'baby') = :'baby', 'owner creates profile');
select verify(sc_create_profile(:'baby') = :'baby', 'create retry');
select sc_create_profile(:'other');
select sc_invite(:'baby', :'b') as expired \gset
reset role;
update sleepcoach.invites set expires_at=now()-interval '1 minute';
set role authenticated;
set request.jwt.claim.sub = :'b';
select expect_error(format('select sc_accept(%L)', :'expired'), '42501', 'expired invitation');
set request.jwt.claim.sub = :'a';
select sc_invite(:'baby', :'b') as old \gset
select sc_invite(:'baby', :'b') as token \gset
select verify((select count(*) from sc_members(:'baby') where pending) = 1, 'one pending invitation');
set request.jwt.claim.sub = :'c';
select expect_error(format('select sc_accept(%L)', :'token'), '42501', 'wrong recipient');
select expect_error(format('select sc_create_profile(%L)', :'baby'), '42501', 'no UUID takeover');
select expect_error(format('select sc_snapshot(%L)', :'baby'), '42501', 'outsider read denied');
select expect_error(format('select sc_apply(%L,gen_random_uuid(),%L,0,%L)', :'baby', :'night', :'sleep'), '42501', 'outsider write denied');
set request.jwt.claim.sub = :'b';
select verify((select token from sc_invitations()) = :'token', 'recipient inbox');
select verify(not exists(select from sc_profiles()), 'no access before acceptance');
select expect_error(format('select sc_accept(%L)', :'old'), '42501', 'superseded invitation');
select verify(sc_accept(:'token') = :'baby', 'parent joins');
select expect_error(format('select sc_accept(%L)', :'token'), '42501', 'single use');
select verify((select count(*) from sc_profiles() where not is_owner) = 1, 'only shared profile visible');
select expect_error(format('select sc_invite(%L,%L)', :'baby', :'c'), '42501', 'parent cannot invite');
select expect_error(format('select sc_delete_profile(%L)', :'baby'), '42501', 'parent cannot delete family');
select membership_id as first_id from sc_profiles() where profile_id = :'baby' \gset
select expect_error(format('select sc_apply(%L,%L,%L,0,%L)', :'baby', :'op', :'night', :'sleep'), '42501', 'legacy parent denied');
select verify(sc_apply(:'baby', :'op', :'night', 0, :'sleep', :'first_id') = 1, 'parent adds night');
select verify(sc_apply(:'baby', :'op', :'night', 0, :'sleep', :'first_id') = 1, 'lost reply replay');
select expect_error(format('select sc_apply(%L,%L,%L,0,%L,%L)', :'baby', :'op', :'wake', :'morning', :'first_id'), '22023', 'operation ID reuse rejected');
select verify(sc_apply(:'baby',gen_random_uuid(),:'pause',0,:'awake', :'first_id') = 1, 'linked break');
set request.jwt.claim.sub = :'a';
select expect_error(format('select sc_apply(%L,gen_random_uuid(),%L,0,%L)', :'other', :'pause', :'awake'), 'PT409', 'cross-profile link');
select verify(sc_apply(:'baby',gen_random_uuid(),:'wake',0,:'morning') = 1, 'morning wake');
select verify(sc_snapshot(:'baby')->:'night'->'value' = :'sleep'::jsonb, 'precise sleep round trip');
select verify(sc_snapshot(:'baby')->:'wake'->'value' = :'morning'::jsonb, 'wake day preserved');
select verify(sc_snapshot(:'baby')->:'pause'->'value' = :'awake'::jsonb, 'parent ID preserved');
select expect_error(format('select sc_apply(%L,gen_random_uuid(),%L,0,%L)', :'baby', :'wake', :'morning'), 'PT409', 'stale edit');
select expect_error(format('select sc_apply(%L,gen_random_uuid(),%L,1,null)', :'baby', :'night'), 'PT409', 'parent deletion blocked while linked');
select expect_error(format('select sc_apply(%L,gen_random_uuid(),%L,1,%L)', :'baby', :'wake', :'morning'::jsonb || '{"privateNotes":"no"}'::jsonb), '22023', 'extra data rejected');
select sc_remove_parent(:'baby', :'b');
set request.jwt.claim.sub = :'b';
select expect_error(format('select sc_apply(%L,%L,%L,0,%L,%L)', :'baby', :'op', :'night', :'sleep', :'first_id'), '42501', 'revoked retry blocked');
select expect_error(format('select sc_snapshot(%L)', :'baby'), '42501', 'revoked read blocked');
set request.jwt.claim.sub = :'a';
select sc_invite(:'baby', :'b') as again \gset
set request.jwt.claim.sub = :'b';
select sc_accept(:'again');
select expect_error(format('select sc_apply(%L,%L,%L,0,%L,%L)', :'baby', :'op', :'night', :'sleep', :'first_id'),
    '42501', 'old receipt cannot bypass new membership');
set request.jwt.claim.sub = :'a';
select verify(sc_apply(:'baby',gen_random_uuid(),:'pause',1,null) = 2, 'delete break');
select verify(sc_apply(:'baby',gen_random_uuid(),:'night',1,null) = 2, 'delete night');
select verify(sc_snapshot(:'baby')->:'night' = '{"revision":2,"value":null}'::jsonb, 'tombstone only');
select expect_error(format('select sc_apply(%L,gen_random_uuid(),%L,2,%L)', :'baby', :'night', :'sleep'), 'PT409', 'no resurrection');
select sc_delete_profile(:'baby');
select expect_error(format('select sc_create_profile(%L)', :'baby'), '42501', 'retired profile');
reset role;
select verify(not exists(select from sleepcoach.observations) and not exists(select from sleepcoach.receipts), 'profile purges observations and receipts');
select expect_error(format('delete from auth.users where id=%L', :'a'), '23503', 'owned profile prevents accidental account deletion');

-- Leave one shared profile for the multi-session write test.
set role authenticated;
set request.jwt.claim.sub = :'a';
select sc_invite(:'other', :'b') as cancelled \gset
select sc_remove_parent(:'other', :'b');
set request.jwt.claim.sub = :'b';
select expect_error(format('select sc_accept(%L)', :'cancelled'), '42501', 'cancelled invitation');
set request.jwt.claim.sub = :'a';
select sc_invite(:'other', :'b') as shared \gset
set request.jwt.claim.sub = :'b';
select sc_accept(:'shared');
select sc_remove_parent(:'other', :'b');
select verify(not exists(select from sc_profiles()), 'parent leaves');
set request.jwt.claim.sub = :'a';
select sc_invite(:'other', :'b') as shared \gset
set request.jwt.claim.sub = :'b';
select sc_accept(:'shared');
select membership_id as first_shared from sc_profiles() where profile_id = :'other' \gset
set request.jwt.claim.sub = :'a';
select sc_remove_parent(:'other', :'b');
select sc_invite(:'other', :'b') as reinvite \gset
set request.jwt.claim.sub = :'b';
select sc_accept(:'reinvite');
select membership_id as current_id from sc_profiles() where profile_id = :'other' \gset
select verify(:'first_shared' <> :'current_id', 'reinvite rotates membership');
select expect_error(format('select sc_apply(%L,gen_random_uuid(),%L,0,%L,%L)', :'other', :'night', :'sleep', :'first_shared'),
    '42501', 'offline edit from previous membership refused');
select verify(sc_apply(:'other', gen_random_uuid(), :'night', 0,
    '{"kind":"nap","time":800000000,"duration":0,"isOngoing":true}', :'current_id') = 1, 'ongoing nap');
select expect_error(format('select sc_apply(%L,gen_random_uuid(),%L,1,%L,%L)', :'other', :'night',
    '{"kind":"nap","time":800000000,"duration":0,"isOngoing":true,"endDate":800000001}', :'current_id'),
    '22023', 'no invented end for ongoing nap');
select expect_error(format('select sc_apply(%L,gen_random_uuid(),%L,1,%L,%L)', :'other', :'night',
    '{"kind":"nap","time":800000000,"isOngoing":true}', :'current_id'),
    '22023', 'missing duration rejected');
