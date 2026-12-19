-- =====================================================================
-- verify_import.sql - controle na de import
--   1. aantal rijen per tabel
--   2. foreign keys: wijst er iets naar een rij die niet bestaat?
--   3. drie voorbeeldfilms met genres, rating en top cast via joins
--   4. dezelfde persoon meer dan een keer in dezelfde film
--
-- Uitvoeren: python tests/psql.py -f tests/verify_import.sql
-- =====================================================================

\echo
\echo '== 1. Aantal rijen per tabel =='
SELECT 'title'             AS tabel, count(*) AS rijen FROM title
UNION ALL SELECT 'rating',            count(*) FROM rating
UNION ALL SELECT 'rating_audit',      count(*) FROM rating_audit
UNION ALL SELECT 'genre',             count(*) FROM genre
UNION ALL SELECT 'title_genre',       count(*) FROM title_genre
UNION ALL SELECT 'person',            count(*) FROM person
UNION ALL SELECT 'profession',        count(*) FROM profession
UNION ALL SELECT 'person_profession', count(*) FROM person_profession
UNION ALL SELECT 'role_category',     count(*) FROM role_category
UNION ALL SELECT 'title_principal',   count(*) FROM title_principal;

\echo
\echo '== 2a. Foreign key-constraints in de databank (convalidated = gecontroleerd) =='
-- Alleen de foreign keys van de tien doeltabellen van de import. De
-- zoektabel film_search (06_search.sql) heeft er ook een, maar die wordt door
-- tests/search_sync.sql gecontroleerd (een zoekrij per film, geen drift).
SELECT conrelid::regclass AS tabel, conname AS constraint_naam, convalidated
FROM pg_constraint
WHERE contype = 'f'
  AND conrelid::regclass::text IN ('title', 'rating', 'rating_audit', 'genre', 'title_genre',
                                   'person', 'profession', 'person_profession',
                                   'role_category', 'title_principal')
ORDER BY 1, 2;

\echo
\echo '== 2b. Verwijzingen naar ontbrekende rijen (elke rij moet 0 zijn) =='
-- LEFT JOIN + IS NULL ("anti-join"): rijen in de kindtabel zonder ouder.
-- De foreign keys hierboven zouden dit al moeten verhinderen; dit telt het na.
SELECT 'rating.title_id -> title' AS verwijzing, count(*) AS ontbrekend
FROM rating x LEFT JOIN title t ON t.title_id = x.title_id WHERE t.title_id IS NULL
UNION ALL
SELECT 'rating_audit.title_id -> title', count(*)
FROM rating_audit x LEFT JOIN title t ON t.title_id = x.title_id WHERE t.title_id IS NULL
UNION ALL
SELECT 'title_genre.title_id -> title', count(*)
FROM title_genre x LEFT JOIN title t ON t.title_id = x.title_id WHERE t.title_id IS NULL
UNION ALL
SELECT 'title_genre.genre_id -> genre', count(*)
FROM title_genre x LEFT JOIN genre g ON g.genre_id = x.genre_id WHERE g.genre_id IS NULL
UNION ALL
SELECT 'person_profession.person_id -> person', count(*)
FROM person_profession x LEFT JOIN person p ON p.person_id = x.person_id WHERE p.person_id IS NULL
UNION ALL
SELECT 'person_profession.profession_id -> profession', count(*)
FROM person_profession x LEFT JOIN profession p ON p.profession_id = x.profession_id WHERE p.profession_id IS NULL
UNION ALL
SELECT 'title_principal.title_id -> title', count(*)
FROM title_principal x LEFT JOIN title t ON t.title_id = x.title_id WHERE t.title_id IS NULL
UNION ALL
SELECT 'title_principal.person_id -> person', count(*)
FROM title_principal x LEFT JOIN person p ON p.person_id = x.person_id WHERE p.person_id IS NULL
UNION ALL
SELECT 'title_principal.role_category_id -> role_category', count(*)
FROM title_principal x LEFT JOIN role_category r ON r.role_category_id = x.role_category_id WHERE r.role_category_id IS NULL;

\echo
\echo '== 3. Drie voorbeeldfilms: de drie met de meeste stemmen =='
\x on
SELECT t.imdb_tconst,
       t.primary_title,
       t.start_year,
       t.runtime_minutes,
       r.average_rating,
       r.num_votes,
       g.genres,
       c.top_cast
FROM title t
JOIN rating r ON r.title_id = t.title_id
-- alle genres van de film in een tekst
CROSS JOIN LATERAL (
    SELECT string_agg(ge.name, ', ' ORDER BY ge.name) AS genres
    FROM title_genre tg
    JOIN genre ge ON ge.genre_id = tg.genre_id
    WHERE tg.title_id = t.title_id
) g
-- de eerste vijf acteurs/actrices volgens IMDb's ordering
CROSS JOIN LATERAL (
    SELECT string_agg(top.primary_name || coalesce(' ' || top.characters, ''), ', '
                      ORDER BY top.ordering) AS top_cast
    FROM (
        SELECT p.primary_name, tp.characters, tp.ordering
        FROM title_principal tp
        JOIN person p         ON p.person_id = tp.person_id
        JOIN role_category rc ON rc.role_category_id = tp.role_category_id
        WHERE tp.title_id = t.title_id
          AND rc.name IN ('actor', 'actress')
        ORDER BY tp.ordering
        LIMIT 5
    ) top
) c
ORDER BY r.num_votes DESC, t.title_id
LIMIT 3;
\x off

\echo
\echo '== 4. Dezelfde persoon meer dan een keer in dezelfde film =='
-- Daarom is de primary key (title_id, ordering) en niet (title_id, person_id).
SELECT count(*) AS combinaties_film_persoon_meer_dan_een_keer
FROM (
    SELECT title_id, person_id
    FROM title_principal
    GROUP BY title_id, person_id
    HAVING count(*) > 1
) dubbel;

\echo 'Voorbeeld: The Batman (tt1877830), eerste vier principals'
SELECT tp.ordering, p.imdb_nconst, p.primary_name, rc.name AS rol, tp.characters
FROM title_principal tp
JOIN title t          ON t.title_id = tp.title_id
JOIN person p         ON p.person_id = tp.person_id
JOIN role_category rc ON rc.role_category_id = tp.role_category_id
WHERE t.imdb_tconst = 'tt1877830'
  AND tp.ordering <= 4
ORDER BY tp.ordering;
