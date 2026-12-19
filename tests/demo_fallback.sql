-- =====================================================================
-- demo_fallback.sql - de demo's van de website als gewone SQL
--
-- Voor als de site faalt tijdens de verdediging. Zelfde demo's, zelfde
-- volgorde als demo/app.py. Draait als imdb_owner via tests/psql.py en
-- neemt met SET ROLE de groepsrol aan (app_read, editor, junior_editor,
-- dba): current_user toont dan de groep in plaats van de loginrol, maar
-- de rechten zijn dezelfde (de loginrollen erven ze met INHERIT).
--
-- Op het einde twee demo's die alleen de eigenaar kan doen en die daarom
-- NIET op de site staan: security_invoker op een view en "default deny"
-- bij row-level security.
--
-- Elke demo in een eigen transactie met ROLLBACK: de databank blijft
-- ongewijzigd. (De tellers van de identity-kolommen lopen wel door.)
--
-- Uitvoeren (alles):      python tests/psql.py -f tests/demo_fallback.sql
-- Of in psql een stuk kopiëren, van BEGIN tot ROLLBACK.
-- =====================================================================

\set ON_ERROR_STOP off
\set ON_ERROR_ROLLBACK on
\set ECHO queries
\timing on

-- ---------------------------------------------------------------------
-- 1. Indexen: plan met en zonder indexscans, als editor
-- ---------------------------------------------------------------------
\echo '=== 1a. Indexen: Q5 met indexen ==='
BEGIN;
SET LOCAL ROLE editor;
EXPLAIN (ANALYZE, BUFFERS)
SELECT t.primary_title, t.start_year, rc.name AS rol
FROM person p
JOIN title_principal tp ON tp.person_id = p.person_id
JOIN title t            ON t.title_id = tp.title_id
JOIN role_category rc   ON rc.role_category_id = tp.role_category_id
WHERE p.imdb_nconst = 'nm0634240'
ORDER BY t.start_year, t.primary_title;
ROLLBACK;

\echo '=== 1b. Indexen: Q5 zonder indexscans (SET LOCAL, alleen in deze transactie) ==='
BEGIN;
SET LOCAL ROLE editor;
SET LOCAL enable_indexscan = off;
SET LOCAL enable_bitmapscan = off;
SET LOCAL enable_indexonlyscan = off;
EXPLAIN (ANALYZE, BUFFERS)
SELECT t.primary_title, t.start_year, rc.name AS rol
FROM person p
JOIN title_principal tp ON tp.person_id = p.person_id
JOIN title t            ON t.title_id = tp.title_id
JOIN role_category rc   ON rc.role_category_id = tp.role_category_id
WHERE p.imdb_nconst = 'nm0634240'
ORDER BY t.start_year, t.primary_title;
ROLLBACK;

-- ---------------------------------------------------------------------
-- 2. Views, als app_read
-- ---------------------------------------------------------------------
\echo '=== 2. Views: top 10 Horror, een film, een filmografie, en de tabel zelf (geweigerd) ==='
BEGIN;
SET LOCAL ROLE app_read;
SELECT current_user;
SELECT rang, primary_title, start_year, average_rating, num_votes
FROM v_top_films_per_genre
WHERE genre = 'Horror' AND rang <= 10
ORDER BY rang;
SELECT imdb_tconst, primary_title, start_year, genres, average_rating, num_votes, top_cast
FROM v_film_detail
WHERE lower(primary_title) = lower('Inception')
ORDER BY num_votes DESC NULLS LAST;
SELECT start_year, primary_title, role_category, job
FROM v_filmografie
WHERE lower(primary_name) = lower('Christopher Nolan')
ORDER BY start_year, primary_title, role_category
LIMIT 20;
-- Verwacht: ERROR:  permission denied for table title
SELECT title_id, primary_title, start_year FROM title WHERE lower(primary_title) = lower('Inception');
ROLLBACK;

-- ---------------------------------------------------------------------
-- 3. Triggers
-- ---------------------------------------------------------------------
\echo '=== 3a. Triggers: score wijzigen als editor -> rij in rating_audit ==='
BEGIN;
SET LOCAL ROLE editor;
UPDATE rating SET average_rating = 9.0, num_votes = num_votes + 1
WHERE title_id = (SELECT title_id FROM title WHERE imdb_tconst = 'tt1375666');
SELECT rating_audit_id, title_id, old_average_rating, new_average_rating,
       old_num_votes, new_num_votes, changed_by, changed_at
FROM rating_audit ORDER BY rating_audit_id DESC LIMIT 5;
ROLLBACK;

\echo '=== 3b. Triggers: stemmen verlagen als editor -> fout van de bewaker ==='
BEGIN;
SET LOCAL ROLE editor;
-- Verwacht: ERROR:  num_votes mag niet dalen (...)
UPDATE rating SET num_votes = num_votes - 1000
WHERE title_id = (SELECT title_id FROM title WHERE imdb_tconst = 'tt1375666');
ROLLBACK;

\echo '=== 3c. Triggers: imdb_tconst wijzigen als dba -> fout van het slot ==='
BEGIN;
SET LOCAL ROLE dba;
-- Verwacht: ERROR:  imdb_tconst mag niet wijzigen (...)
UPDATE title SET imdb_tconst = 'tt9999999' WHERE imdb_tconst = 'tt1375666';
ROLLBACK;

-- ---------------------------------------------------------------------
-- 4. Rechten en row-level security
-- ---------------------------------------------------------------------
\echo '=== 4a. Rechten app_read: view en search_films mogen, tabel en film_search niet ==='
BEGIN;
SET LOCAL ROLE app_read;
SELECT primary_title, genres, average_rating FROM v_film_detail WHERE imdb_tconst = 'tt1375666';
SELECT primary_title, start_year FROM search_films('inception', 3);
-- Verwacht: ERROR:  permission denied for table title
SELECT primary_title FROM title WHERE imdb_tconst = 'tt1375666';
-- Verwacht: ERROR:  permission denied for table film_search
SELECT count(*) FROM film_search;
ROLLBACK;

\echo '=== 4b. Rechten editor: kolomrecht op rating, auditlog lezen; andere kolom en zelf loggen niet ==='
BEGIN;
SET LOCAL ROLE editor;
UPDATE rating SET num_votes = num_votes + 1, average_rating = 8.9 WHERE title_id = 86933;
SELECT old_average_rating, new_average_rating, old_num_votes, new_num_votes, changed_by
FROM rating_audit ORDER BY rating_audit_id DESC LIMIT 1;
-- Verwacht: ERROR:  permission denied for table rating
UPDATE rating SET title_id = title_id WHERE title_id = 86933;
-- Verwacht: ERROR:  permission denied for table rating_audit
INSERT INTO rating_audit (title_id, operation, changed_by) VALUES (86933, 'UPDATE', 'iemand_anders');
ROLLBACK;

\echo '=== 4c. RLS junior_editor: alles lezen, recent UPDATE 1, oud UPDATE 0, kolom zonder recht geweigerd ==='
-- De recente film: de meest gestemde film uit het lopende of het vorige
-- jaar (dezelfde voorwaarde als de policy); \gset bewaart hem in :recent_id.
SELECT t.title_id AS recent_id, t.primary_title AS recent_titel, t.start_year
FROM rating r JOIN title t USING (title_id)
WHERE t.start_year >= extract(year FROM current_date) - 1
ORDER BY r.num_votes DESC, t.title_id LIMIT 1
\gset
BEGIN;
SET LOCAL ROLE junior_editor;
SELECT t.primary_title, t.start_year, r.average_rating, r.num_votes
FROM rating r JOIN title t USING (title_id)
WHERE r.title_id IN (:recent_id, 86933) ORDER BY t.start_year;
-- Verwacht: UPDATE 1 (de recente film)
UPDATE rating SET num_votes = num_votes + 1, average_rating = 8.3 WHERE title_id = :recent_id;
-- Verwacht: UPDATE 0, geen fout (Inception, 2010)
UPDATE rating SET num_votes = num_votes + 1, average_rating = 8.9 WHERE title_id = 86933;
-- Verwacht: ERROR:  permission denied for table rating
UPDATE rating SET title_id = title_id WHERE title_id = :recent_id;
ROLLBACK;

\echo '=== 4d. Rechten dba: elke tabel wijzigen mag, een rol aanmaken niet ==='
BEGIN;
SET LOCAL ROLE dba;
UPDATE title SET primary_title = 'Inception (dba-test)' WHERE title_id = 86933;
-- Verwacht: ERROR:  permission denied to create role
CREATE ROLE indringer;
ROLLBACK;

-- ---------------------------------------------------------------------
-- 5. Zoeken: film_search tegenover relationeel
-- ---------------------------------------------------------------------
\echo '=== 5a. Zoeken via search_films als app_read ==='
BEGIN;
SET LOCAL ROLE app_read;
SELECT primary_title, start_year, directors, round(rang::numeric, 3) AS rang
FROM search_films('washington', 20);
ROLLBACK;

\echo '=== 5b. Zoeken relationeel als dba (ILIKE met joins, zoals tests/search_plans.sql) ==='
BEGIN;
SET LOCAL ROLE dba;
SELECT count(*) AS treffers FROM (
    SELECT t.title_id, t.primary_title
    FROM title t
    WHERE t.primary_title ILIKE '%washington%' OR t.original_title ILIKE '%washington%'
    UNION
    SELECT t.title_id, t.primary_title
    FROM person p
    JOIN title_principal tp ON tp.person_id = p.person_id
    JOIN role_category rc   ON rc.role_category_id = tp.role_category_id
    JOIN title t            ON t.title_id = tp.title_id
    WHERE p.primary_name ILIKE '%washington%'
      AND rc.name IN ('actor', 'actress', 'director')) x;
ROLLBACK;

-- ---------------------------------------------------------------------
-- 6. Synchronisatie, als dba
-- ---------------------------------------------------------------------
\echo '=== 6. Synchronisatie: naam en titel wijzigen, zoekrij voor en na, zoeken op het nieuwe ==='
BEGIN;
SET LOCAL ROLE dba;
SELECT title_id, primary_title, actors FROM film_search WHERE title_id = 86933;
UPDATE person SET primary_name = 'Leonardo Hernoemd' WHERE imdb_nconst = 'nm0000138';
SELECT title_id, primary_title, actors FROM film_search WHERE title_id = 86933;
SELECT primary_title, start_year, round(rang::numeric, 3) AS rang FROM search_films('Leonardo Hernoemd', 5);
UPDATE title SET primary_title = 'Inception Titeltest' WHERE imdb_tconst = 'tt1375666';
SELECT title_id, primary_title FROM film_search WHERE title_id = 86933;
SELECT primary_title, start_year, round(rang::numeric, 3) AS rang FROM search_films('Inception Titeltest', 5);
ROLLBACK;
\echo '--- na de ROLLBACK: zoals voorheen ---'
SELECT title_id, primary_title, left(actors, 40) AS actors FROM film_search WHERE title_id = 86933;

-- ---------------------------------------------------------------------
-- Alleen als eigenaar (daarom niet op de site)
-- ---------------------------------------------------------------------
\echo '=== Extra 1 (eigenaar): security_invoker op een view ==='
-- Een gewone view leest de tabellen met de rechten van haar eigenaar.
-- Met security_invoker = on met de rechten van wie de view leest: dan
-- heeft app_read niets meer aan de view. ALTER VIEW mag alleen de eigenaar.
BEGIN;
ALTER VIEW v_film_detail SET (security_invoker = on);
SET LOCAL ROLE app_read;
-- Verwacht: ERROR:  permission denied for table title
SELECT primary_title FROM v_film_detail WHERE imdb_tconst = 'tt1375666';
ROLLBACK;

\echo '=== Extra 2 (eigenaar): default deny bij row-level security ==='
-- Even SELECT op rating voor app_read, zonder policy: hij ziet 0 rijen,
-- zonder fout. Een GRANT op rating mag alleen de eigenaar geven.
BEGIN;
GRANT SELECT ON rating TO app_read;
SET LOCAL ROLE app_read;
-- Verwacht: 0
SELECT count(*) AS zichtbare_ratings FROM rating;
ROLLBACK;
