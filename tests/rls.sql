-- =====================================================================
-- rls.sql - test van de row-level security uit 05b_rls.sql
--
-- Draait als imdb_owner (python tests/psql.py) en neemt met SET ROLE de
-- rollen aan, zoals tests/security.sql.
--
-- Testfilms:
--   recent: Project Hail Mary (2026), title_id 62533, tt12042730
--   oud:    Inception (2010),          title_id 86933, tt1375666
-- (Project Hail Mary blijft "recent" tot eind 2027: de policy rekent met
-- current_date.)
--
-- Alles in een transactie met ROLLBACK op het einde: de data blijft zoals
-- ze was. (De teller van rating_audit loopt wel door bij de UPDATEs.)
--
-- Uitvoeren:
--   python tests/psql.py -f tests/rls.sql > results/security/rls_output.txt 2>&1
-- =====================================================================

\set ON_ERROR_STOP off
\set ON_ERROR_ROLLBACK on
\set ECHO queries

BEGIN;

\echo '=== RLS staat aan op rating, met deze policies ==='
-- Verwacht: rating | t | f  (FORCE staat uit: de eigenaar slaat RLS over)
SELECT relname, relrowsecurity AS rls, relforcerowsecurity AS force
FROM pg_class WHERE oid = 'rating'::regclass;

-- Verwacht: 4 policies
SELECT policyname, roles, cmd, qual AS using_expr, with_check
FROM pg_policies WHERE tablename = 'rating' ORDER BY policyname;

-- ---------------------------------------------------------------------
-- junior_editor
-- ---------------------------------------------------------------------
\echo '=== junior_editor ==='
SET ROLE junior_editor;

\echo '--- junior_editor, mag: alle ratings lezen, oud en recent ---'
-- Verwacht: 2 rijen (Inception 2010 en Project Hail Mary 2026)
SELECT t.primary_title, t.start_year, r.average_rating, r.num_votes
FROM rating r JOIN title t USING (title_id)
WHERE r.title_id IN (62533, 86933)
ORDER BY t.start_year;

\echo '--- junior_editor, mag: rating van een recente film wijzigen ---'
-- Verwacht: UPDATE 1
UPDATE rating SET num_votes = num_votes + 1, average_rating = 8.3
WHERE title_id = 62533;

\echo '--- junior_editor, oude film: 0 rijen, GEEN fout ---'
-- Verwacht: UPDATE 0
-- De policy rating_junior_recent komt er als extra voorwaarde bij, alsof
-- er stond: WHERE title_id = 86933 AND <film uit de laatste twee jaar>.
-- Die rij bestaat dus niet voor junior_editor, net zoals bij
-- WHERE title_id = -1. Het statement zelf mag hij wel (GRANT is in
-- orde), dus er is niets om te weigeren.
UPDATE rating SET num_votes = num_votes + 1, average_rating = 8.9
WHERE title_id = 86933;

-- Het plan toont de policy twee keer, als een EXISTS op title:
--   "Filter: EXISTS(...)" onder de Index Scan: de USING, op de OUDE rij.
--     Faalt die, dan wordt de rij overgeslagen (hier: UPDATE 0).
--   een SubPlan direct onder "Update on rating": de WITH CHECK, op de
--     NIEUWE rij, net voor ze weggeschreven wordt.
EXPLAIN (COSTS OFF)
UPDATE rating SET num_votes = num_votes + 1 WHERE title_id = 86933;

\echo '--- junior_editor, tegenproef GRANT: een kolom zonder kolomrecht ---'
-- Verwacht: ERROR:  permission denied for table rating
-- Dit is een GRANT-controle: die gebeurt een keer voor het hele
-- statement, nog voor er een rij gelezen wordt. Daarom WEL een fout.
UPDATE rating SET title_id = title_id WHERE title_id = 62533;

RESET ROLE;

\echo '--- resultaat van junior_editor (als imdb_owner bekeken) ---'
-- Verwacht: Inception 8.8 | 2893787 (ongewijzigd)
--           Project Hail Mary 8.3 | 612355 (gewijzigd)
--           1 auditrij, voor title_id 62533
SELECT t.primary_title, r.average_rating, r.num_votes
FROM rating r JOIN title t USING (title_id)
WHERE r.title_id IN (62533, 86933)
ORDER BY t.start_year;
SELECT title_id, old_average_rating, new_average_rating,
       old_num_votes, new_num_votes, changed_by
FROM rating_audit;

-- ---------------------------------------------------------------------
-- Default deny: een rol met GRANT maar zonder policy ziet NIETS
-- ---------------------------------------------------------------------
\echo '=== default deny: GRANT zonder policy ==='
-- Even (tot de ROLLBACK) app_read SELECT op rating geven. Er is geen
-- policy voor app_read, dus hij ziet geen enkele rij, zonder fout.
GRANT SELECT ON rating TO app_read;
SET ROLE app_read;
-- Verwacht: 0
SELECT count(*) AS zichtbare_ratings FROM rating;
RESET ROLE;
REVOKE SELECT ON rating FROM app_read;

-- ---------------------------------------------------------------------
-- De bestaande rollen werken zoals voor RLS
-- ---------------------------------------------------------------------
\echo '=== editor: oude film wijzigen, zoals voor RLS ==='
SET ROLE editor;
-- Verwacht: UPDATE 1
UPDATE rating SET num_votes = num_votes + 1 WHERE title_id = 86933;
RESET ROLE;

\echo '=== dba: oude film wijzigen, zoals voor RLS ==='
SET ROLE dba;
-- Verwacht: UPDATE 1
UPDATE rating SET num_votes = num_votes + 1 WHERE title_id = 86933;
RESET ROLE;

\echo '=== app_read: via de view nog altijd elke rating ==='
-- De view leest rating als zijn eigenaar imdb_owner, en de eigenaar van
-- de tabel slaat RLS over.
SET ROLE app_read;
-- Verwacht: 2 rijen, allebei met een rating (Inception nu 2893789)
SELECT primary_title, start_year, average_rating, num_votes
FROM v_film_detail WHERE title_id IN (62533, 86933)
ORDER BY start_year;
RESET ROLE;

ROLLBACK;

\echo '=== eindtoestand: data ongewijzigd ==='
-- Verwacht: Inception 8.8 | 2893787, Project Hail Mary 8.2 | 612354,
--           0 auditrijen
SELECT t.primary_title, r.average_rating, r.num_votes,
       (SELECT count(*) FROM rating_audit) AS auditrijen
FROM rating r JOIN title t USING (title_id)
WHERE r.title_id IN (62533, 86933)
ORDER BY t.start_year;
