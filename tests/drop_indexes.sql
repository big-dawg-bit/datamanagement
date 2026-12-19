-- =====================================================================
-- drop_indexes.sql - verwijdert de indexen van 02_indexes.sql weer
--
-- Voor een live voor/na-demo:
--   1. python tests/psql.py -f tests/drop_indexes.sql      (indexen weg)
--   2. python tests/psql.py -f tests/queries_indexes.sql   (Seq Scans)
--   3. python tests/psql.py -f 02_indexes.sql              (ongeveer 8 s)
--   4. python tests/psql.py -f tests/queries_indexes.sql   (Index Scans)
--
-- Alleen de zes indexen van 02_indexes.sql verdwijnen. De indexen van PRIMARY KEY
-- en UNIQUE blijven: die horen bij de constraints in 01_schema.sql.
-- De extensie pg_trgm blijft ook staan: ze kost niets zolang er geen
-- index mee gemaakt is, en 06_search.sql gebruikt ze later misschien.
--
-- Herhaalbaar: IF EXISTS geeft geen fout als een index al weg is.
-- =====================================================================

DROP INDEX IF EXISTS idx_title_lower_primary_title;
DROP INDEX IF EXISTS idx_title_primary_title_trgm;
DROP INDEX IF EXISTS idx_person_lower_primary_name;
DROP INDEX IF EXISTS idx_title_principal_person_id;
DROP INDEX IF EXISTS idx_title_genre_genre_id;
DROP INDEX IF EXISTS idx_person_profession_profession_id;

-- De planner baseert zijn keuzes op statistieken. De statistieken op de
-- expressies lower(...) verdwijnen met de index; ANALYZE zorgt dat alles
-- weer klopt met de toestand zonder indexen.
ANALYZE title, person, title_principal, title_genre, person_profession;

\echo
\echo '== Overgebleven indexen (alleen PK/UNIQUE) =='
SELECT tablename, indexname
FROM pg_indexes
WHERE schemaname = 'public'
  AND tablename IN ('title', 'person', 'title_principal', 'title_genre', 'person_profession')
ORDER BY tablename, indexname;
