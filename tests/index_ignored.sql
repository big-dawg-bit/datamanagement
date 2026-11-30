-- =====================================================================
-- index_ignored.sql - PostgreSQL negeert een index met opzet
--
-- DEEL 1 (hoofdvoorbeeld): title_principal, 4,9 miljoen rijen, met de
-- index idx_title_principal_person_id uit 02_indexes.sql.
--   A. person_id <= 100      1.547 rijen (0,03%)  -> planner kiest de index
--   B. person_id > 100000    ongeveer 87%         -> planner kiest Seq Scan
-- Daarna dwingen we bij B de index af en meten we of dat sneller is:
--   B2. enable_seqscan  = off  -> Bitmap Heap Scan via de index
--   B3. ook enable_bitmapscan = off -> gewone Index Scan via de index
-- Zelfde kolom, zelfde index, zelfde soort voorwaarde: alleen het aandeel
-- rijen dat overblijft verschilt.
--
-- DEEL 2 (grensgeval): title_genre (570.603 rijen) met idx_title_genre_genre_id.
--   C. genre Western (0,2%)                  -> index
--   D. de zes grootste genres (ongeveer 71%) -> planner kiest Seq Scan
--   D2. afgedwongen Bitmap Heap Scan         -> is die sneller of trager?
-- Hier liggen de geschatte kosten dicht bij elkaar. Zie UITLEG_indexes.md.
--
-- enable_seqscan / enable_bitmapscan zijn geen echte verboden: ze maken
-- dat plan alleen extreem duur in de berekening van de planner. Ze gelden
-- alleen voor deze sessie; RESET zet ze terug. Nooit gebruiken in
-- productie, alleen om plannen te vergelijken.
--
-- Uitvoeren (3 keer):
--   python tests/psql.py -f tests/index_ignored.sql > results/indexes/ignored/run_1.txt
-- =====================================================================

-- Genre-id's opzoeken op naam en in psql-variabelen zetten (\gset).
-- psql vult :western en :zes_genres in VOOR de query naar de server gaat,
-- dus de planner ziet vaste waarden en kan zijn statistieken gebruiken.
SELECT genre_id AS western FROM genre WHERE name = 'Western' \gset
SELECT string_agg(genre_id::text, ',') AS zes_genres
FROM genre
WHERE name IN ('Drama', 'Documentary', 'Comedy', 'Thriller', 'Action', 'Horror') \gset

\set ECHO queries

-- =====================================================================
-- DEEL 1
-- =====================================================================
\echo '=== A. person_id <= 100 (weinig rijen): planner kiest de index ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT title_id, ordering FROM title_principal WHERE person_id <= 100;

\echo '=== B. person_id > 100000 (87% van de tabel): planner kiest Seq Scan ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT title_id, ordering FROM title_principal WHERE person_id > 100000;

\echo '=== B2. zelfde query, Seq Scan uitgeschakeld (Bitmap Heap Scan) ==='
SET enable_seqscan = off;
EXPLAIN (ANALYZE, BUFFERS)
SELECT title_id, ordering FROM title_principal WHERE person_id > 100000;

\echo '=== B3. zelfde query, ook bitmap uitgeschakeld (Index Scan) ==='
SET enable_bitmapscan = off;
EXPLAIN (ANALYZE, BUFFERS)
SELECT title_id, ordering FROM title_principal WHERE person_id > 100000;

RESET enable_seqscan;
RESET enable_bitmapscan;

-- =====================================================================
-- DEEL 2
-- =====================================================================
\echo '=== C. genre Western (0,2%): planner kiest de index ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT title_id FROM title_genre WHERE genre_id = :western;

\echo '=== D. zes grootste genres (71%): planner kiest Seq Scan ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT title_id FROM title_genre WHERE genre_id IN (:zes_genres);

\echo '=== D2. zelfde query, Seq Scan uitgeschakeld (Bitmap Heap Scan) ==='
SET enable_seqscan = off;
EXPLAIN (ANALYZE, BUFFERS)
SELECT title_id FROM title_genre WHERE genre_id IN (:zes_genres);

RESET enable_seqscan;
