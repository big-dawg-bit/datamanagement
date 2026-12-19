-- =====================================================================
-- views.sql - voorbeeldqueries op de drie views uit 03_views.sql
--
-- Per view twee of drie queries zoals de applicatie ze zou stellen, plus
-- een controle dat de view klopt. Merk op: geen enkele query hieronder
-- bevat een JOIN. Dat is het punt van de views.
--
-- Uitvoeren:
--   python tests/psql.py -f tests/views.sql > results/views/views_output.txt
-- =====================================================================

\set ECHO queries

-- ---------------------------------------------------------------------
-- v_top_films_per_genre
-- ---------------------------------------------------------------------

\echo '=== T1: top 10 Horror ==='
SELECT rang, primary_title, start_year, average_rating, num_votes
FROM v_top_films_per_genre
WHERE genre = 'Horror' AND rang <= 10
ORDER BY rang;

\echo '=== T2: de nummer 1 van elk genre ==='
SELECT genre, primary_title, start_year, average_rating, num_votes
FROM v_top_films_per_genre
WHERE rang = 1
ORDER BY genre;

\echo '=== T3: controle stemmengrens: geen enkele film onder 25.000 stemmen (verwacht 0) ==='
SELECT count(*) AS films_onder_grens
FROM v_top_films_per_genre
WHERE num_votes < 25000;

-- ---------------------------------------------------------------------
-- v_filmografie
-- ---------------------------------------------------------------------

\echo '=== F1: filmografie van Christopher Nolan (lower() zodat de index gebruikt wordt) ==='
SELECT start_year, primary_title, role_category, job
FROM v_filmografie
WHERE lower(primary_name) = lower('Christopher Nolan')
ORDER BY start_year, primary_title, role_category;

\echo '=== F2: in hoeveel films speelt Cate Blanchett, per rolcategorie ==='
SELECT role_category, count(*) AS aantal_films
FROM v_filmografie
WHERE imdb_nconst = 'nm0000949'
GROUP BY role_category
ORDER BY aantal_films DESC;

\echo '=== F3: wie werkte mee aan Inception (zelfde view, andere richting) ==='
SELECT ordering, primary_name, role_category, characters
FROM v_filmografie
WHERE imdb_tconst = 'tt1375666'
ORDER BY ordering;

-- ---------------------------------------------------------------------
-- v_film_detail
-- ---------------------------------------------------------------------

\echo '=== D1: detailpagina van Inception ==='
\x on
SELECT *
FROM v_film_detail
WHERE imdb_tconst = 'tt1375666';
\x off

\echo '=== D2: zoekresultaat "titel begint met harry potter", met genres en cast ==='
SELECT start_year, primary_title, genres, average_rating, top_cast
FROM v_film_detail
WHERE lower(primary_title) LIKE 'harry potter%'
ORDER BY start_year;

\echo '=== D3: controle: precies een rij per film (beide tellingen gelijk), en films zonder score blijven erin ==='
SELECT (SELECT count(*) FROM title)                  AS films_in_title,
       count(*)                                       AS rijen_in_view,
       count(*) FILTER (WHERE average_rating IS NULL) AS zonder_score
FROM v_film_detail;
