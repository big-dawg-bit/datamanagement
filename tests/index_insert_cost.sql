-- =====================================================================
-- index_insert_cost.sql - wat kost een index bij het schrijven?
--
-- We voegen 10.000 testrijen toe, een keer MET en een keer ZONDER de
-- indexen van 02_indexes.sql, telkens in een transactie die we terugdraaien
-- (ROLLBACK). Er blijft dus geen testdata achter.
--
-- "Zonder indexen": DROP INDEX binnen dezelfde transactie. In PostgreSQL
-- is DDL transactioneel: na ROLLBACK bestaat de index gewoon weer, zonder
-- dat hij opnieuw opgebouwd moet worden.
--
-- Twee tabellen:
--   title           MET: pkey + UNIQUE tconst + lower-B-tree + trigram-GIN
--                   ZONDER: alleen pkey + UNIQUE tconst
--   title_principal MET: pkey + index op person_id
--                   ZONDER: alleen pkey
-- De testrijen zijn kopieen van bestaande rijen (echte titels, dus een
-- realistische hoeveelheid trigrammen) met een andere sleutel.
--
-- EXPLAIN (ANALYZE, BUFFERS, WAL): WAL toont hoeveel er naar het
-- transactielogboek geschreven werd. Elke index schrijft daar ook naar.
--
-- VACUUM na elke test: de teruggedraaide rijen blijven als "dode" rijen
-- in de tabel en de indexen staan tot VACUUM ze opruimt. Zo start elke
-- meting van dezelfde toestand.
-- INDEX_CLEANUP ON: zonder die optie slaat VACUUM het opkuisen van de
-- indexen over als minder dan ongeveer 2% van de tabelpagina's dode rijen
-- heeft ("index scan bypassed"). Dan blijven er indexverwijzingen naar
-- de teruggedraaide testrijen staan.
--
-- Let op: de teller van title.title_id wordt NIET teruggedraaid. Elke
-- titeltest verbruikt 10.000 nummers. Dat geeft gaten in title_id, maar
-- dat is onschuldig: een id moet uniek zijn, niet aaneensluitend.
--
-- Uitvoeren (3 keer):
--   python tests/psql.py -f tests/index_insert_cost.sql > results/indexes/insert_cost/run_1.txt
-- =====================================================================

\set ECHO queries

-- ---------------------------------------------------------------------
\echo '=== title MET indexen ==='
BEGIN;
EXPLAIN (ANALYZE, BUFFERS, WAL)
INSERT INTO title (imdb_tconst, primary_title, original_title, is_adult, start_year, runtime_minutes)
SELECT 'test' || title_id, primary_title, original_title, is_adult, start_year, runtime_minutes
FROM title
ORDER BY title_id
LIMIT 10000;
ROLLBACK;
VACUUM (INDEX_CLEANUP ON) title;

-- ---------------------------------------------------------------------
\echo '=== title ZONDER de extra indexen ==='
BEGIN;
DROP INDEX idx_title_lower_primary_title, idx_title_primary_title_trgm;
EXPLAIN (ANALYZE, BUFFERS, WAL)
INSERT INTO title (imdb_tconst, primary_title, original_title, is_adult, start_year, runtime_minutes)
SELECT 'test' || title_id, primary_title, original_title, is_adult, start_year, runtime_minutes
FROM title
ORDER BY title_id
LIMIT 10000;
ROLLBACK;
VACUUM (INDEX_CLEANUP ON) title;

-- ---------------------------------------------------------------------
\echo '=== title_principal MET indexen ==='
-- ordering + 100: de hoogste ordering in de data is 56, dus geen botsing
-- met de primary key (title_id, ordering).
BEGIN;
EXPLAIN (ANALYZE, BUFFERS, WAL)
INSERT INTO title_principal (title_id, ordering, person_id, role_category_id, job, characters)
SELECT title_id, ordering + 100, person_id, role_category_id, job, characters
FROM title_principal
ORDER BY title_id, ordering
LIMIT 10000;
ROLLBACK;
VACUUM (INDEX_CLEANUP ON) title_principal;

-- ---------------------------------------------------------------------
\echo '=== title_principal ZONDER de extra index ==='
BEGIN;
DROP INDEX idx_title_principal_person_id;
EXPLAIN (ANALYZE, BUFFERS, WAL)
INSERT INTO title_principal (title_id, ordering, person_id, role_category_id, job, characters)
SELECT title_id, ordering + 100, person_id, role_category_id, job, characters
FROM title_principal
ORDER BY title_id, ordering
LIMIT 10000;
ROLLBACK;
VACUUM (INDEX_CLEANUP ON) title_principal;

-- ---------------------------------------------------------------------
\echo '=== Controle: er bleef niets achter, de indexen bestaan nog ==='
SELECT count(*) AS testrijen_over FROM title WHERE imdb_tconst LIKE 'test%';
SELECT count(*) AS testrijen_over FROM title_principal WHERE ordering > 100;
SELECT indexname FROM pg_indexes WHERE indexname LIKE 'idx\_%' ORDER BY 1;
