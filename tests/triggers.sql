-- =====================================================================
-- triggers.sql - test van de drie triggers uit 04_triggers.sql
--
-- Per trigger een wijziging die mag en een die geblokkeerd wordt (bij de
-- audittrigger: een die overgeslagen wordt). De verwachte uitvoer staat
-- telkens in een commentaar boven de query.
--
-- De data blijft zoals ze was: alles gebeurt in een transactie die op
-- het einde met ROLLBACK wordt teruggedraaid. Enige blijvend spoor: de
-- teller van rating_audit.rating_audit_id is verder geteld (een ROLLBACK
-- zet een teller niet terug, zie tests/sequences.sql).
--
-- Testfilm: Inception, title_id 86933, imdb_tconst tt1375666,
-- score 8.8 met 2.893.787 stemmen (export van 2026-11-29).
--
-- Uitvoeren:
--   python tests/psql.py -f tests/triggers.sql > results/triggers/triggers_output.txt 2>&1
-- =====================================================================

-- psql.py zet ON_ERROR_STOP aan. Hier verwachten we fouten, dus:
--   ON_ERROR_STOP off     na een fout gaat het script verder;
--   ON_ERROR_ROLLBACK on  psql zet voor elke query een SAVEPOINT. Bij een
--                         fout rolt hij alleen die query terug, en niet de
--                         hele transactie (anders weigert PostgreSQL elke
--                         volgende query met "current transaction is
--                         aborted").
\set ON_ERROR_STOP off
\set ON_ERROR_ROLLBACK on
\set ECHO queries

\echo '=== Begintoestand ==='
-- Verwacht: 8.8 | 2893787, tt1375666 | Inception, en 0 auditrijen.
SELECT r.average_rating, r.num_votes, t.imdb_tconst, t.primary_title
FROM rating r JOIN title t USING (title_id)
WHERE title_id = 86933;
SELECT count(*) AS auditrijen FROM rating_audit;

BEGIN;

-- ---------------------------------------------------------------------
-- trg_rating_audit (AFTER UPDATE op rating)
-- ---------------------------------------------------------------------

\echo '=== A1 audit, mag: score en stemmen veranderen -> een auditrij ==='
-- Verwacht: UPDATE 1, daarna een rij in rating_audit met
-- operation UPDATE, 8.8 -> 8.9, 2893787 -> 2893887,
-- changed_by imdb_owner en changed_at = tijdstip van deze transactie.
UPDATE rating SET average_rating = 8.9, num_votes = num_votes + 100
WHERE title_id = 86933;
SELECT title_id, operation, old_average_rating, new_average_rating,
       old_num_votes, new_num_votes, changed_by,
       changed_at = now() AS changed_at_is_now
FROM rating_audit ORDER BY rating_audit_id;

\echo '=== A2 audit, overgeslagen: UPDATE die niets verandert -> geen auditrij ==='
-- Verwacht: UPDATE 1 (de rij wordt wel "bijgewerkt"), maar het aantal
-- auditrijen blijft 1.
UPDATE rating SET average_rating = average_rating, num_votes = num_votes
WHERE title_id = 86933;
SELECT count(*) AS auditrijen FROM rating_audit;

-- ---------------------------------------------------------------------
-- trg_rating_votes_guard (BEFORE UPDATE op rating)
-- ---------------------------------------------------------------------

\echo '=== V1 stemmen, mag: aantal stemmen stijgt ==='
-- Verwacht: UPDATE 1, num_votes 2893887 -> 2893897, en een tweede
-- auditrij (de AFTER-trigger logt ook deze wijziging).
UPDATE rating SET num_votes = num_votes + 10
WHERE title_id = 86933;
SELECT num_votes FROM rating WHERE title_id = 86933;
SELECT count(*) AS auditrijen FROM rating_audit;

\echo '=== V2 stemmen, geblokkeerd: aantal stemmen daalt ==='
-- Verwacht: ERROR:  num_votes mag niet dalen (title_id 86933: van 2893897 naar 1000)
-- num_votes blijft 2893897 en er komt GEEN auditrij bij (nog altijd 2):
-- de BEFORE-trigger stopt de UPDATE, dus de AFTER-trigger draait nooit.
UPDATE rating SET num_votes = 1000
WHERE title_id = 86933;
SELECT num_votes FROM rating WHERE title_id = 86933;
SELECT count(*) AS auditrijen FROM rating_audit;

-- ---------------------------------------------------------------------
-- trg_title_tconst_lock (BEFORE UPDATE op title)
-- ---------------------------------------------------------------------

\echo '=== T1 tconst, mag: een andere kolom van title wijzigen ==='
-- Verwacht: UPDATE 1, primary_title wordt 'Inception (test)',
-- imdb_tconst blijft tt1375666.
UPDATE title SET primary_title = 'Inception (test)'
WHERE title_id = 86933;
SELECT imdb_tconst, primary_title FROM title WHERE title_id = 86933;

\echo '=== T2 tconst, geblokkeerd: imdb_tconst wijzigen ==='
-- Verwacht: ERROR:  imdb_tconst mag niet wijzigen (title_id 86933: tt1375666 -> tt9999999)
-- imdb_tconst blijft tt1375666.
UPDATE title SET imdb_tconst = 'tt9999999'
WHERE title_id = 86933;
SELECT imdb_tconst, primary_title FROM title WHERE title_id = 86933;

ROLLBACK;

\echo '=== Eindtoestand na ROLLBACK: alles terug zoals in het begin ==='
-- Verwacht: 8.8 | 2893787, tt1375666 | Inception, en 0 auditrijen.
SELECT r.average_rating, r.num_votes, t.imdb_tconst, t.primary_title
FROM rating r JOIN title t USING (title_id)
WHERE title_id = 86933;
SELECT count(*) AS auditrijen FROM rating_audit;
