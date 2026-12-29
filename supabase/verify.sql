-- Read-only. Expected: 6 private tables, 10 RPCs, all "ok" flags true.
select c.relname as private_table,
       c.relrowsecurity
       and not has_schema_privilege('anon', n.oid, 'USAGE')
       and not has_schema_privilege('authenticated', n.oid, 'USAGE')
       and not has_table_privilege('anon', c.oid, 'SELECT,INSERT,UPDATE,DELETE')
       and not has_table_privilege('authenticated', c.oid, 'SELECT,INSERT,UPDATE,DELETE') as ok
from pg_class c join pg_namespace n on n.oid=c.relnamespace
where n.nspname='sleepcoach' and c.relkind='r' order by 1;

select p.oid::regprocedure as rpc,
       p.prosecdef and has_function_privilege('authenticated', p.oid, 'EXECUTE')
       and not has_function_privilege('anon', p.oid, 'EXECUTE')
       and coalesce('search_path=""' = any(p.proconfig), false) as ok
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname='public' and left(p.proname,3)='sc_' order by 1;
