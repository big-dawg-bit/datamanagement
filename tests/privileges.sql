-- =====================================================================
-- privileges.sql - wie heeft welk recht op welk object? (systeemcatalogus)
--
-- PostgreSQL bewaart rechten als een ACL (access control list) in een
-- kolom van de catalogus: pg_class.relacl (tabellen, views, sequences),
-- pg_attribute.attacl (kolommen), pg_namespace.nspacl (schema's),
-- pg_database.datacl, pg_proc.proacl (functies). Een ACL ziet er zo uit:
--   {imdb_owner=arwdDxtm/imdb_owner,app_read=r/imdb_owner}
--   rol=letters/wie_het_gaf     (r = SELECT, w = UPDATE, a = INSERT, ...)
-- aclexplode() zet zo'n lijst om naar een rij per recht, leesbaar.
-- grantee 0 betekent PUBLIC.
--
-- De eigenaar (imdb_owner) laten we weg: die heeft altijd alles.
--
-- Row-level security (kaart 9b) staat NIET in een ACL: een ACL zegt
-- alleen welke tabel of kolom, niet welke rijen. De policies staan in
-- pg_policies; die toont tests/rls.sql.
--
-- Uitvoeren:
--   python tests/psql.py -f tests/privileges.sql > results/security/privileges_output.txt
-- In psql kan het ook kort met \dp (tabellen) en \l (databanken), maar
-- deze query toont alles in een overzicht.
-- =====================================================================

\set ECHO queries

\echo '=== 1. Rechten op databank, schema, tabellen, views, sequences, functies en kolommen ==='
WITH acl AS (
    SELECT 'database' AS soort, d.datname AS object, d.datdba AS eigenaar, d.datacl AS acl
    FROM pg_database d WHERE d.datname = current_database()
  UNION ALL
    SELECT 'schema', n.nspname, n.nspowner, n.nspacl
    FROM pg_namespace n WHERE n.nspname = 'public'
  UNION ALL
    SELECT CASE c.relkind WHEN 'r' THEN 'tabel' WHEN 'v' THEN 'view'
                          WHEN 'S' THEN 'sequence' ELSE c.relkind::text END,
           c.relname, c.relowner, c.relacl
    FROM pg_class c
    WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'v', 'S')
  UNION ALL
    SELECT 'functie', p.proname || '()', p.proowner, p.proacl
    FROM pg_proc p
    WHERE p.pronamespace = 'public'::regnamespace
      AND (p.proname LIKE 'fn\_%'                                -- triggerfuncties
           OR p.proname IN ('refresh_film_search', 'rebuild_film_search', 'search_films'))  -- kaart 10
  UNION ALL
    SELECT 'kolom', c.relname || '.' || a.attname, c.relowner, a.attacl
    FROM pg_attribute a JOIN pg_class c ON c.oid = a.attrelid
    WHERE c.relnamespace = 'public'::regnamespace AND a.attacl IS NOT NULL
)
SELECT acl.soort,
       acl.object,
       CASE WHEN x.grantee = 0 THEN 'PUBLIC' ELSE pg_get_userbyid(x.grantee) END AS wie,
       string_agg(x.privilege_type, ', ' ORDER BY x.privilege_type) AS rechten
FROM acl
CROSS JOIN LATERAL aclexplode(acl.acl) AS x
WHERE x.grantee <> acl.eigenaar
  AND acl.object NOT LIKE 'stg\_%'           -- staging: alleen dba, zie 05_security.sql
GROUP BY acl.soort, acl.object, x.grantee
ORDER BY wie, acl.soort, acl.object;

\echo '=== 2. Wie is lid van welke rol ==='
-- inherit: krijgt het lid de rechten automatisch?
-- set:     mag het lid SET ROLE doen naar die rol?
SELECT r.rolname  AS rol,
       m.rolname  AS lid,
       am.inherit_option AS inherit,
       am.set_option     AS set,
       am.admin_option   AS admin
FROM pg_auth_members am
JOIN pg_roles r ON r.oid = am.roleid
JOIN pg_roles m ON m.oid = am.member
WHERE r.rolname IN ('app_read', 'editor', 'dba', 'junior_editor')
ORDER BY r.rolname, m.rolname;

\echo '=== 3. Standaardrechten voor objecten die imdb_owner later maakt ==='
SELECT pg_get_userbyid(d.defaclrole) AS voor_objecten_van,
       CASE WHEN d.defaclnamespace = 0 THEN '(alle schemas)'     -- 0 = globaal
            ELSE d.defaclnamespace::regnamespace::text END AS schema,
       CASE d.defaclobjtype WHEN 'r' THEN 'tabellen en views' WHEN 'S' THEN 'sequences'
                            WHEN 'f' THEN 'functies' ELSE d.defaclobjtype::text END AS soort,
       d.defaclacl AS acl
FROM pg_default_acl d
ORDER BY 2, 3;
