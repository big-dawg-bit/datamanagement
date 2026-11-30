-- =====================================================================
-- btree_keuze.sql - welke soort B-tree-index voor het zoeken op titel?
--
-- Drie kandidaten, elk in een eigen transactie die we terugdraaien
-- (ROLLBACK): de index bestaat dus maar even en er blijft niets achter.
-- In PostgreSQL is CREATE INDEX transactioneel, net als INSERT.
--
--   A. gewone index             ON title (primary_title)
--   B. text_pattern_ops         ON title (primary_title text_pattern_ops)
--   C. lower + text_pattern_ops ON title (lower(primary_title) text_pattern_ops)
--
-- Per kandidaat vragen we met EXPLAIN (zonder ANALYZE: we willen alleen
-- weten OF de index bruikbaar is, niet hoe snel) het plan van:
--   1. exact, hoofdlettergevoelig:      primary_title = 'Inception'
--   2. prefix, hoofdlettergevoelig:     primary_title LIKE 'Harry Potter%'
--   3. exact, hoofdletterongevoelig:    lower(primary_title) = 'inception'
--   4. prefix, hoofdletterongevoelig:   lower(primary_title) LIKE 'harry potter%'
--   5. prefix met ILIKE:                primary_title ILIKE 'harry potter%'
--
-- Belangrijk: de databank heeft collatie English_United Kingdom.1252
-- (geen "C"). Daardoor kan een gewone B-tree LIKE 'prefix%' niet gebruiken.
--
-- Uitvoeren: python tests/psql.py -f tests/btree_keuze.sql
-- =====================================================================

SELECT datcollate AS collatie FROM pg_database WHERE datname = current_database();

\set ECHO queries

-- ---------------------------------------------------------------------
\echo '##### A. gewone B-tree op primary_title #####'
BEGIN;
CREATE INDEX tmp_title_plain ON title (primary_title);
EXPLAIN SELECT title_id FROM title WHERE primary_title = 'Inception';
EXPLAIN SELECT title_id FROM title WHERE primary_title LIKE 'Harry Potter%';
EXPLAIN SELECT title_id FROM title WHERE lower(primary_title) = 'inception';
EXPLAIN SELECT title_id FROM title WHERE lower(primary_title) LIKE 'harry potter%';
EXPLAIN SELECT title_id FROM title WHERE primary_title ILIKE 'harry potter%';
ROLLBACK;

-- ---------------------------------------------------------------------
\echo '##### B. B-tree met text_pattern_ops op primary_title #####'
BEGIN;
CREATE INDEX tmp_title_pattern ON title (primary_title text_pattern_ops);
EXPLAIN SELECT title_id FROM title WHERE primary_title = 'Inception';
EXPLAIN SELECT title_id FROM title WHERE primary_title LIKE 'Harry Potter%';
EXPLAIN SELECT title_id FROM title WHERE lower(primary_title) = 'inception';
EXPLAIN SELECT title_id FROM title WHERE lower(primary_title) LIKE 'harry potter%';
EXPLAIN SELECT title_id FROM title WHERE primary_title ILIKE 'harry potter%';
ROLLBACK;

-- ---------------------------------------------------------------------
\echo '##### C. B-tree met text_pattern_ops op lower(primary_title) #####'
BEGIN;
CREATE INDEX tmp_title_lower ON title (lower(primary_title) text_pattern_ops);
EXPLAIN SELECT title_id FROM title WHERE primary_title = 'Inception';
EXPLAIN SELECT title_id FROM title WHERE primary_title LIKE 'Harry Potter%';
EXPLAIN SELECT title_id FROM title WHERE lower(primary_title) = 'inception';
EXPLAIN SELECT title_id FROM title WHERE lower(primary_title) LIKE 'harry potter%';
EXPLAIN SELECT title_id FROM title WHERE primary_title ILIKE 'harry potter%';
ROLLBACK;
