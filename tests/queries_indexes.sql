-- =====================================================================
-- queries_indexes.sql - de vijf testqueries voor de indexen
--
-- Elke query staat in EXPLAIN (ANALYZE, BUFFERS):
--   ANALYZE  = de query wordt echt uitgevoerd en PostgreSQL meet de tijd
--              en het echte aantal rijen per stap (plan node);
--   BUFFERS  = hoeveel 8 kB-pagina's gelezen werden: "shared hit" uit het
--              geheugen van PostgreSQL, "read" van schijf / OS-cache.
-- De rijen zelf worden niet getoond, alleen het plan.
--
-- Dezelfde file wordt gebruikt voor de nulmeting (zonder 02_indexes.sql)
-- en voor de meting erna. De querytekst mag dus nooit veranderen.
--
-- Zoekwaarden (bestaan in de subset vanaf 2000):
--   'Inception'          1 film
--   'harry potter%'     19 films
--   '%zombie%'         488 films
--   'Christopher Nolan'  nm0634240
--
-- Uitvoeren (3 keer, uitvoer per run bewaren):
--   python tests/psql.py -f tests/queries_indexes.sql > results/indexes/before/run_1.txt
-- =====================================================================

-- Toon elke query in de uitvoer, zodat het resultaatbestand op zichzelf leesbaar is.
\set ECHO queries

\echo '=== Q1: exacte titel (hoofdletterongevoelig) ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT title_id, primary_title, start_year
FROM title
WHERE lower(primary_title) = lower('Inception');

\echo '=== Q2: titel begint met (prefix) ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT title_id, primary_title, start_year
FROM title
WHERE lower(primary_title) LIKE 'harry potter%';

\echo '=== Q3: titel bevat een woord (ILIKE met % vooraan) ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT title_id, primary_title, start_year
FROM title
WHERE primary_title ILIKE '%zombie%';

\echo '=== Q4: persoon op naam ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT person_id, imdb_nconst, primary_name, birth_year
FROM person
WHERE lower(primary_name) = lower('Christopher Nolan');

\echo '=== Q5: alle films van een persoon (via title_principal) ==='
-- De persoon zoeken we op imdb_nconst: daar bestaat al een UNIQUE-index.
-- Zo meet deze query alleen het effect van een index op
-- title_principal(person_id), en niet nog eens dat van Q4.
EXPLAIN (ANALYZE, BUFFERS)
SELECT t.primary_title, t.start_year, rc.name AS rol
FROM person p
JOIN title_principal tp ON tp.person_id = p.person_id
JOIN title t            ON t.title_id = tp.title_id
JOIN role_category rc   ON rc.role_category_id = tp.role_category_id
WHERE p.imdb_nconst = 'nm0634240'
ORDER BY t.start_year, t.primary_title;
