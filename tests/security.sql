-- =====================================================================
-- security.sql - test van de rechten uit 05_security.sql
--
-- Draait als imdb_owner (python tests/psql.py) en neemt met SET ROLE om
-- de beurt elke groepsrol aan. Dat mag dankzij 05_roles.sql: imdb_owner
-- is lid van app_read, editor en dba WITH INHERIT FALSE, SET TRUE.
-- Na SET ROLE controleert PostgreSQL elk recht tegen die rol (current_user),
-- en niet meer tegen imdb_owner. Daarom bewijst dit wat de rol zelf mag.
--
-- Per rol: een statement dat moet lukken en een dat moet mislukken met
-- "permission denied". De verwachte uitvoer staat in een commentaar.
-- Daarna: de loginrollen erven die rechten echt (has_..._privilege).
--
-- Alles gebeurt in een transactie met ROLLBACK op het einde: de data en
-- de views blijven zoals ze waren. (de teller van rating_audit loopt wel 1 door
-- door de UPDATE van editor.)
--
-- Uitvoeren:
--   python tests/psql.py -f tests/security.sql > results/security/security_output.txt 2>&1
-- =====================================================================

\set ON_ERROR_STOP off
\set ON_ERROR_ROLLBACK on
\set ECHO queries

BEGIN;

-- ---------------------------------------------------------------------
-- app_read: alleen de views
-- ---------------------------------------------------------------------
\echo '=== app_read ==='
SET ROLE app_read;
-- Verwacht: app_read | imdb_owner (session_user blijft wie ingelogd is)
SELECT current_user, session_user;

\echo '--- app_read, mag: lezen uit een view ---'
-- Verwacht: 1 rij, Inception | Adventure, Sci-Fi, Thriller | 8.8 | Leonardo DiCaprio, ...
SELECT primary_title, genres, average_rating, top_cast
FROM v_film_detail WHERE imdb_tconst = 'tt1375666';

\echo '--- app_read, geweigerd: rechtstreeks uit een tabel lezen ---'
-- Verwacht: ERROR:  permission denied for table title
SELECT primary_title FROM title WHERE imdb_tconst = 'tt1375666';

RESET ROLE;

-- ---------------------------------------------------------------------
-- Waarom mag app_read de view lezen zonder rechten op title?
-- ---------------------------------------------------------------------
\echo '=== bewijs: een view draait met de rechten van zijn eigenaar ==='
-- Verwacht: imdb_owner. De eigenaar van de view heeft wel rechten op
-- title, rating, genre, ... en PostgreSQL controleert de tabellen IN de
-- view tegen hem, niet tegen app_read.
SELECT viewname, viewowner FROM pg_views WHERE viewname = 'v_film_detail';

-- Tegenproef: met security_invoker = on (sinds PostgreSQL 15) controleert
-- PostgreSQL de tabellen in de view tegen wie de view LEEST. Dan heeft
-- app_read niets meer aan de view. (Wordt teruggedraaid door de ROLLBACK.)
ALTER VIEW v_film_detail SET (security_invoker = on);
SET ROLE app_read;
-- Verwacht: ERROR:  permission denied for table title
SELECT primary_title FROM v_film_detail WHERE imdb_tconst = 'tt1375666';
RESET ROLE;
ALTER VIEW v_film_detail RESET (security_invoker);

-- ---------------------------------------------------------------------
-- editor: tabellen lezen, twee kolommen van rating wijzigen
-- ---------------------------------------------------------------------
\echo '=== editor ==='
SET ROLE editor;

\echo '--- editor, mag: num_votes en average_rating wijzigen ---'
-- Verwacht: UPDATE 1
UPDATE rating SET num_votes = num_votes + 1, average_rating = 8.9
WHERE title_id = 86933;
-- De audittrigger schreef een rij, hoewel editor geen INSERT-recht op
-- rating_audit heeft (SECURITY DEFINER). editor mag de log wel lezen.
-- Verwacht: 1 rij: 8.8 -> 8.9, 2893787 -> 2893788, changed_by imdb_owner
-- (session_user: via SET ROLE blijft de ingelogde gebruiker imdb_owner;
-- logt editor_user zelf in, dan staat hier editor_user).
SELECT old_average_rating, new_average_rating, old_num_votes, new_num_votes, changed_by
FROM rating_audit;

\echo '--- editor, geweigerd: een andere kolom van rating wijzigen (kolomrecht) ---'
-- Verwacht: ERROR:  permission denied for table rating
UPDATE rating SET title_id = title_id WHERE title_id = 86933;

\echo '--- editor, geweigerd: zelf een auditrij schrijven ---'
-- Verwacht: ERROR:  permission denied for table rating_audit
INSERT INTO rating_audit (title_id, operation, changed_by)
VALUES (86933, 'UPDATE', 'iemand_anders');

RESET ROLE;

-- ---------------------------------------------------------------------
-- dba: alle rechten in de databank, maar geen serverbeheer
-- ---------------------------------------------------------------------
\echo '=== dba ==='
SET ROLE dba;

\echo '--- dba, mag: elke tabel wijzigen ---'
-- Verwacht: UPDATE 1 (de tconst-trigger laat een titelwijziging toe)
UPDATE title SET primary_title = 'Inception (dba-test)' WHERE title_id = 86933;

\echo '--- dba, geweigerd: een rol aanmaken (dat is serverbeheer) ---'
-- Verwacht: ERROR:  permission denied to create role
CREATE ROLE indringer;

RESET ROLE;

ROLLBACK;

-- ---------------------------------------------------------------------
-- De loginrollen erven de rechten van hun groep; PUBLIC heeft niets
-- ---------------------------------------------------------------------
\echo '=== rechten per loginrol (en PUBLIC), via erfenis ==='
-- has_..._privilege(rol, object, recht) houdt rekening met lidmaatschap.
-- Verwacht:
--   app_user    connect t, view t, title f, num_votes f, title_id f, audit f
--   editor_user connect t, view t, title t, num_votes t, title_id f, audit f
--   admin_user  connect t, view t, title t, num_votes t, title_id t, audit t
--   public      alles f
SELECT r AS rol,
       has_database_privilege(r, current_database(), 'CONNECT')  AS connect,
       has_table_privilege(r, 'v_film_detail', 'SELECT')          AS select_view,
       has_table_privilege(r, 'title', 'SELECT')                  AS select_title,
       has_column_privilege(r, 'rating', 'num_votes', 'UPDATE')   AS upd_num_votes,
       has_column_privilege(r, 'rating', 'title_id', 'UPDATE')    AS upd_title_id,
       has_table_privilege(r, 'rating_audit', 'INSERT')           AS insert_audit
FROM unnest(ARRAY['app_user', 'editor_user', 'admin_user', 'public']) AS r;

\echo '=== eindtoestand: data ongewijzigd ==='
-- Verwacht: Inception | 8.8 | 2893787 | 0 auditrijen
SELECT t.primary_title, r.average_rating, r.num_votes,
       (SELECT count(*) FROM rating_audit) AS auditrijen
FROM title t JOIN rating r USING (title_id) WHERE title_id = 86933;
