-- =====================================================================
-- views_pushdown.sql - bewijs dat PostgreSQL de WHERE in de view duwt
--
-- Een view is een opgeslagen query. Bij het plannen plakt PostgreSQL de
-- tekst van de view in de query van de gebruiker (de view wordt
-- "uitgevouwen") en plant hij alles samen als een query. Een WHERE op de
-- view komt zo onderaan in het plan terecht, rechtstreeks op de tabel
-- (predicate pushdown). De view wordt dus NIET eerst helemaal berekend.
--
-- P1  v_film_detail met WHERE imdb_tconst   -> filter zit in de Index Scan
-- P2  dezelfde vraag, maar met een MATERIALIZED CTE ervoor: dat dwingt
--     PostgreSQL om eerst de hele view te berekenen en pas daarna te
--     filteren. Zo zou het gaan ZONDER pushdown. Alleen als vergelijking.
-- P3  v_top_films_per_genre met WHERE genre = 'Horror' AND rang <= 10
--     -> genre gaat onder de window function door (het is de PARTITION BY-
--     kolom); rang kan dat niet, maar wordt een "Run Condition".
--
-- Uitvoeren (3 keer, uitvoer per run bewaren):
--   python tests/psql.py -f tests/views_pushdown.sql > results/views/pushdown/run_1.txt
-- =====================================================================

-- Statistieken eerst actueel maken (alleen onze tabellen: als gewone
-- gebruiker mag imdb_owner de systeemtabellen niet analyseren).
ANALYZE title, rating, genre, title_genre, person, role_category, title_principal;

\set ECHO queries

\echo '=== P1: v_film_detail, WHERE imdb_tconst (pushdown) ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT *
FROM v_film_detail
WHERE imdb_tconst = 'tt1375666';

\echo '=== P2: zelfde vraag, maar eerst de hele view berekenen (MATERIALIZED CTE, geen pushdown) ==='
EXPLAIN (ANALYZE, BUFFERS)
WITH hele_view AS MATERIALIZED (
    SELECT * FROM v_film_detail
)
SELECT *
FROM hele_view
WHERE imdb_tconst = 'tt1375666';

\echo '=== P3: v_top_films_per_genre, WHERE genre en rang (pushdown onder de window function) ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT rang, primary_title, average_rating, num_votes
FROM v_top_films_per_genre
WHERE genre = 'Horror' AND rang <= 10;
