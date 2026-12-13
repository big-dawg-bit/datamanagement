-- =====================================================================
-- search_plans.sql - meting kaart 10: zoeken relationeel vs film_search,
-- en de kost van de synchronisatie bij het wijzigen van een naam
--
-- Zoekterm: washington (zit in titels en in namen, bv. Denzel Washington).
--
-- Q1  relationeel: ILIKE op titel, originele titel en de naam van acteurs,
--     actrices en regisseurs, met de joins. Geschreven als UNION van twee
--     delen (titel / naam): een OR over de joins heen zou films zonder
--     cast missen en geeft een slechter plan.
-- Q2  film_search: een woord zoeken in de tsvector (GIN-index).
--
-- K1-K3  UPDATE van primary_name, met en zonder de synchronisatie-trigger
--        (zonder: ALTER TABLE ... DISABLE TRIGGER in de transactie), voor
--        een persoon met 1 film (Doris Day, de mediaan is 1 film), met 38
--        films (Denzel Washington) en met 888 films (Jordan Hill, het
--        maximum in de data). Alles met ROLLBACK: geen naam verandert echt.
-- K4     de hele tabel opnieuw vullen (de extra stap van de importer).
--
-- K0 is dezelfde UPDATE als K1, maar als eerste aanroep van de sessie.
--
-- Uitvoeren (3 keer, zie results/search/):
--   python tests/psql.py -f tests/search_plans.sql > results/search/run_1.txt 2>&1
-- =====================================================================

\set ECHO queries

\echo '=== ANALYZE: verse statistieken voor de planner ==='
ANALYZE title, person, title_principal, role_category, film_search;

\echo '=== Q1 relationeel: ILIKE met joins ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT t.title_id, t.primary_title
FROM title t
WHERE t.primary_title ILIKE '%washington%'
   OR t.original_title ILIKE '%washington%'
UNION
SELECT t.title_id, t.primary_title
FROM person p
JOIN title_principal tp ON tp.person_id = p.person_id
JOIN role_category rc   ON rc.role_category_id = tp.role_category_id
JOIN title t            ON t.title_id = tp.title_id
WHERE p.primary_name ILIKE '%washington%'
  AND rc.name IN ('actor', 'actress', 'director');

\echo '=== Q2 film_search: tsvector met GIN-index ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT title_id, primary_title
FROM film_search
WHERE document @@ websearch_to_tsquery('simple', 'washington');

\echo '=== Aantal treffers (niet gemeten, ter vergelijking) ==='
-- ILIKE zoekt een stuk tekst (ook "Washingtonian"), de tsvector zoekt
-- een heel woord. De aantallen hoeven dus niet gelijk te zijn.
SELECT (SELECT count(*) FROM (
            SELECT t.title_id FROM title t
            WHERE t.primary_title ILIKE '%washington%' OR t.original_title ILIKE '%washington%'
            UNION
            SELECT tp.title_id
            FROM person p
            JOIN title_principal tp ON tp.person_id = p.person_id
            JOIN role_category rc   ON rc.role_category_id = tp.role_category_id
            WHERE p.primary_name ILIKE '%washington%'
              AND rc.name IN ('actor', 'actress', 'director')) x) AS treffers_relationeel,
       (SELECT count(*) FROM film_search
        WHERE document @@ websearch_to_tsquery('simple', 'washington')) AS treffers_film_search;

\echo '=== K0 eerste aanroep van de trigger in deze sessie (Doris Day, MET trigger) ==='
-- De eerste keer in een sessie compileert PostgreSQL de PL/pgSQL-functies
-- en plant hij de queries erin; daarna hergebruikt hij dat. K0 toont die
-- eenmalige kost apart, zodat K1 t.e.m. K3 de gewone kost meten.
BEGIN;
EXPLAIN (ANALYZE, BUFFERS)
UPDATE person SET primary_name = primary_name || ' (test)' WHERE person_id = 13;
ROLLBACK;

\echo '=== K1 naam wijzigen, 1 film (Doris Day): MET trigger ==='
BEGIN;
EXPLAIN (ANALYZE, BUFFERS)
UPDATE person SET primary_name = primary_name || ' (test)' WHERE person_id = 13;
ROLLBACK;

\echo '=== K1 naam wijzigen, 1 film (Doris Day): ZONDER trigger ==='
BEGIN;
ALTER TABLE person DISABLE TRIGGER trg_person_search;
EXPLAIN (ANALYZE, BUFFERS)
UPDATE person SET primary_name = primary_name || ' (test)' WHERE person_id = 13;
ROLLBACK;

\echo '=== K2 naam wijzigen, 38 films (Denzel Washington): MET trigger ==='
BEGIN;
EXPLAIN (ANALYZE, BUFFERS)
UPDATE person SET primary_name = primary_name || ' (test)' WHERE person_id = 231;
ROLLBACK;

\echo '=== K2 naam wijzigen, 38 films (Denzel Washington): ZONDER trigger ==='
BEGIN;
ALTER TABLE person DISABLE TRIGGER trg_person_search;
EXPLAIN (ANALYZE, BUFFERS)
UPDATE person SET primary_name = primary_name || ' (test)' WHERE person_id = 231;
ROLLBACK;

\echo '=== K3 naam wijzigen, 888 films (Jordan Hill): MET trigger ==='
BEGIN;
EXPLAIN (ANALYZE, BUFFERS)
UPDATE person SET primary_name = primary_name || ' (test)' WHERE person_id = 1510111;
ROLLBACK;

\echo '=== K3 naam wijzigen, 888 films (Jordan Hill): ZONDER trigger ==='
BEGIN;
ALTER TABLE person DISABLE TRIGGER trg_person_search;
EXPLAIN (ANALYZE, BUFFERS)
UPDATE person SET primary_name = primary_name || ' (test)' WHERE person_id = 1510111;
ROLLBACK;

\echo '=== K4 volledige herbouw: rebuild_film_search() (zoals na een import) ==='
-- In een transactie met ROLLBACK: film_search blijft zoals ze was.
BEGIN;
EXPLAIN (ANALYZE, BUFFERS)
SELECT rebuild_film_search();
ROLLBACK;

\echo '=== Grootte: de prijs in schijfruimte ==='
SELECT pg_size_pretty(pg_table_size('film_search'))                AS film_search_tabel,
       pg_size_pretty(pg_relation_size('idx_film_search_document')) AS gin_index,
       pg_size_pretty(pg_relation_size('film_search_pkey'))         AS primary_key;

