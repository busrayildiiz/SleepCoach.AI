import { PGlite } from '@electric-sql/pglite'
import { readFile } from 'node:fs/promises'
import { test, before, beforeEach, after } from 'node:test'
import assert from 'node:assert/strict'
import { randomUUID } from 'node:crypto'

const db = new PGlite()
const [a, b, c, baby, other, event] = Array.from({length: 6}, () => randomUUID())
const query = async (sql, ...args) => (await db.query(sql, args)).rows
const scalar = async (...args) => Object.values((await query(...args))[0])[0]
const denied = promise => assert.rejects(promise, {code: '42501'})
const login = async id => {
    await db.exec('reset role')
    await query("select set_config('request.jwt.claim.sub', $1, false)", id ?? '')
    await db.exec(id ? 'set role authenticated' : 'set role anon')
}
const invite = () => scalar('select family.invite_parent($1,$2)', baby, b)
const accept = token => scalar('select family.accept_invite($1)', token)
const revoke = () => query('select family.revoke_parent($1,$2)', baby, b)
const save = (profile, revision, time = '2026-01-01T08:00:00Z') =>
    scalar("select family.save_event($1,$2,'dayNap',$3,$4)::int", profile, event, time, revision)
const visible = table => query('select * from family.' + table)

before(async () => {
    // Only the test harness impersonates a verified session.
    await db.exec(`
        create role anon;
        create role authenticated;
        create schema auth;
        create table auth.users(id uuid primary key);
        create function auth.uid() returns uuid language sql stable as
            $$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
        grant usage on schema auth to authenticated;
    `)
    await query('insert into auth.users values ($1),($2),($3)', a,b,c)
    await db.exec(await readFile(new URL('family.sql', import.meta.url),'utf8'))
})
beforeEach(async () => {
    await db.exec('reset role; truncate family.profiles cascade')
    await login(a)
    await scalar('select family.create_profile($1)', baby)
    await scalar('select family.create_profile($1)', other)
    await save(baby,0)
    await save(other,0)
})
after(() => db.close())

test('anonymous requests cannot create profiles or read data', async () => {
    await login(null)
    await denied(query('select family.create_profile($1)', randomUUID()))
    await denied(visible('events'))
})

test('a known UUID grants no rights and cannot replace ownership', async () => {
    await login(c)
    assert.deepEqual(await visible('profiles'), [])
    assert.deepEqual(await visible('events'), [])
    await assert.rejects(query('select family.create_profile($1)',baby), {code:'23505'})
    await denied(save(baby,1))
    await denied(invite())
    await denied(query('insert into family.parents values ($1,$2)',baby,c))
    await denied(query('update family.profiles set owner_id=$1',c))
    await denied(query('delete from family.events'))
})

test('only the recipient can accept a current single-use invitation', async () => {
    await login(a)
    const old = await invite()
    const current = await invite()
    await login(c)
    assert.deepEqual(await visible('invites'), [])
    await denied(accept(current))
    await login(b)
    assert.equal((await visible('invites'))[0].id,current)
    assert.deepEqual(await visible('events'), [])
    await denied(accept(old))
    assert.equal(await accept(current),baby)
    await denied(accept(current))
    assert.deepEqual((await visible('profiles')).map(x=>x.id),[baby])
    assert.deepEqual((await visible('events')).map(x=>x.profile_id),[baby])
    await denied(save(other,1))
    await denied(query('select family.invite_parent($1,$2)',baby,c))
    await denied(query('select family.revoke_parent($1,$2)',baby,a))
})

test('both parents can write, stale edits fail and removal blocks the next request', async () => {
    const token = await invite()
    await login(b)
    await accept(token)
    assert.equal(await save(baby,1,'2026-01-01T08:30:00Z'),2)
    await query("select family.save_event($1,$2,'morningWake','2026-01-01T07:00Z',0)",baby,randomUUID())
    await login(a)
    assert.equal((await visible('events')).length,3)
    assert.equal(await scalar('select observed_at from family.events where profile_id=$1 and id=$2',baby,event)
        .then(d=>d.toISOString()),'2026-01-01T08:30:00.000Z')
    await assert.rejects(save(baby,1),/revision conflict/)
    assert.equal(await save(baby,2),3)
    await revoke()
    await login(b)
    assert.deepEqual(await visible('events'),[])
    await denied(save(baby,3))
    await login(a)
    assert.equal((await visible('events')).length,3)
})

test('expired and cancelled invitations cannot restore access', async () => {
    await login(a)
    const expired = await invite()
    await db.exec("reset role; update family.invites set expires_at = now() - interval '1 minute'")
    await login(b)
    await denied(accept(expired))
    await login(a)
    const cancelled = await invite()
    await revoke()
    await login(b)
    await denied(accept(cancelled))
    assert.deepEqual(await visible('profiles'),[])
})
