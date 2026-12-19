-- =====================================================================
-- search_sync.sql - test van de synchronisatie van film_search
--
-- Per soort wijziging: film_search VOOR en NA, en of de zoekfunctie de
-- nieuwe toestand vindt. Daarna de rechten: een wijziging door dba wordt
-- ook gesynchroniseerd, en app_read mag alleen zoeken.
--
-- Testfilms:
--   Inception (2010)    title_id 86933   titel, originele titel, genre
--   Antichrist (2009)   title_id 31171   acteur toevoegen (3 acteurs)
--   Creep (2014)        title_id 178383  acteur verhuist hierheen
--   A Thin Life (2018)  title_id 27      film verwijderen (geen rating)
-- Testpersonen: Leonardo DiCaprio (person_id 126), Christopher Nolan
-- (person_id 111926). Testgenre: Game-Show (7 films).
--
-- Alles in een transactie met ROLLBACK op het einde: de data blijft zoals
-- ze was. Blijvend spoor: de teller van person.person_id loopt 1 door (de testpersoon).
--
-- Uitvoeren:
--   python tests/psql.py -f tests/search_sync.sql > results/search/search_sync_output.txt 2>&1
-- Duurt ongeveer 40 seconden, vooral door de volledige driftcontrole.
-- =====================================================================

\set ON_ERROR_STOP off
\set ON_ERROR_ROLLBACK on
\set ECHO queries

\echo '=== Begintoestand: een zoekrij per film, en geen drift ==='
-- Drift = verschil tussen film_search en wat er volgens de relationele
-- tabellen in zou moeten staan (de view v_film_search_bron). In beide
-- richtingen: rijen die te veel zijn en rijen die ontbreken.
-- Verwacht: zoekrijen = films, drift 0. (Rekent de view voor alle films
-- uit: ongeveer 35 seconden.)
SELECT (SELECT count(*) FROM film_search) AS zoekrijen,
       (SELECT count(*) FROM title)       AS films,
       (SELECT count(*) FROM (
            (SELECT title_id, primary_title, original_title, genres, directors, actors FROM film_search
             EXCEPT
             SELECT title_id, primary_title, original_title, genres, directors, actors FROM v_film_search_bron)
            UNION ALL
            (SELECT title_id, primary_title, original_title, genres, directors, actors FROM v_film_search_bron
             EXCEPT
             SELECT title_id, primary_title, original_title, genres, directors, actors FROM film_search)
        ) d) AS drift;

SELECT title_id, primary_title, original_title, genres, directors, actors
FROM film_search WHERE title_id = 86933;

-- ---------------------------------------------------------------------
-- Volgorde van search_films (alleen lezen)
-- ---------------------------------------------------------------------
\echo '=== S1 volgorde: rang, dan meeste stemmen (zonder rating laatst), dan titel ==='
-- WITH ORDINALITY nummert de rijen in de volgorde waarin de functie ze
-- teruggeeft (plaats). Per paar opeenvolgende treffers controleren we:
--   de rang mag nooit stijgen;
--   bij gelijke rang mag het aantal stemmen nooit stijgen, en na een film
--   zonder rating mag geen film met rating meer komen.
-- Verwacht: rang_stijgt 0, stemmen_fout 0, en er zijn treffers met en
-- zonder rating (anders bewijst de test niets).
WITH s AS (
    SELECT s.plaats, s.title_id, s.primary_title, s.rang, r.num_votes
    FROM search_films('nolan', 1000)
         WITH ORDINALITY AS s(title_id, imdb_tconst, primary_title, start_year,
                              genres, directors, actors, rang, plaats)
    LEFT JOIN rating r ON r.title_id = s.title_id
), paren AS (
    SELECT rang, num_votes,
           lag(rang)      OVER (ORDER BY plaats) AS vorige_rang,
           lag(num_votes) OVER (ORDER BY plaats) AS vorige_stemmen,
           plaats
    FROM s
)
SELECT count(*)                                               AS treffers,
       count(*) FILTER (WHERE num_votes IS NULL)              AS zonder_rating,
       count(*) FILTER (WHERE rang > vorige_rang)             AS rang_stijgt,
       count(*) FILTER (WHERE rang = vorige_rang
                          AND ((vorige_stemmen IS NULL AND num_votes IS NOT NULL)
                               OR vorige_stemmen < num_votes)) AS stemmen_fout
FROM paren;

-- Voorbeeld: de films met dezelfde rang als Inception (regisseur
-- Christopher Nolan, gewicht B). Verwacht: meeste stemmen bovenaan.
WITH s AS (
    SELECT s.plaats, s.title_id, s.primary_title, s.rang, r.num_votes
    FROM search_films('nolan', 1000)
         WITH ORDINALITY AS s(title_id, imdb_tconst, primary_title, start_year,
                              genres, directors, actors, rang, plaats)
    LEFT JOIN rating r ON r.title_id = s.title_id
)
SELECT plaats, primary_title, round(rang::numeric, 3) AS rang, num_votes
FROM s
WHERE rang = (SELECT rang FROM s WHERE title_id = 86933)
ORDER BY plaats
LIMIT 5;

BEGIN;

-- ---------------------------------------------------------------------
-- person: naam wijzigen -> elke film van die persoon
-- ---------------------------------------------------------------------
\echo '=== P1 persoon hernoemen: Leonardo DiCaprio wordt Leonardo Hernoemd ==='
-- Verwacht voor: 0 treffers op 'hernoemd'.
SELECT count(*) AS treffers_hernoemd FROM search_films('hernoemd', 1000);
SELECT title_id, primary_title, actors FROM film_search WHERE title_id = 86933;

UPDATE person SET primary_name = 'Leonardo Hernoemd' WHERE person_id = 126;

-- Verwacht na: treffers_hernoemd = verwacht (elke film waar hij in de
-- top 10 van de acteurs staat), de oude naam bij geen enkele film meer
-- in de acteurs, en in de rij van Inception staat de nieuwe naam.
-- (Zoeken op "leonardo dicaprio" vindt nog 2 documentaires: die hebben
-- zijn naam in hun TITEL. Dat is juist, dus we tellen alleen de acteurs.)
SELECT (SELECT count(*) FROM search_films('hernoemd', 1000)) AS treffers_hernoemd,
       (SELECT count(*) FROM v_film_search_bron
        WHERE title_id IN (SELECT title_id FROM title_principal WHERE person_id = 126)
          AND actors LIKE '%Leonardo Hernoemd%') AS verwacht,
       (SELECT count(*) FROM search_films('"leonardo dicaprio"', 1000)
        WHERE actors LIKE '%Leonardo DiCaprio%') AS oude_naam_bij_acteurs;
SELECT title_id, primary_title, actors FROM film_search WHERE title_id = 86933;

-- ---------------------------------------------------------------------
-- title_principal: acteur toevoegen, verhuizen, verwijderen
-- ---------------------------------------------------------------------
\echo '=== A1 acteur toevoegen aan Antichrist ==='
-- Een nieuwe persoon: INSERT op person heeft geen trigger nodig (hij
-- speelt nog nergens in).
INSERT INTO person (imdb_nconst, primary_name) VALUES ('nm9999990', 'Testacteur Zoekmans');

-- Verwacht voor: Antichrist zonder Zoekmans, 0 treffers.
SELECT title_id, primary_title, actors FROM film_search WHERE title_id = 31171;
SELECT count(*) AS treffers_zoekmans FROM search_films('zoekmans');

INSERT INTO title_principal (title_id, ordering, person_id, role_category_id)
SELECT 31171, 14, p.person_id, rc.role_category_id
FROM person p, role_category rc
WHERE p.imdb_nconst = 'nm9999990' AND rc.name = 'actor';

-- Verwacht na: Zoekmans achteraan in de acteurs van Antichrist, en de
-- zoekfunctie vindt Antichrist.
SELECT title_id, primary_title, actors FROM film_search WHERE title_id = 31171;
SELECT title_id, primary_title FROM search_films('zoekmans');

\echo '=== A2 acteur verhuist van Antichrist naar Creep (title_id wijzigt) ==='
-- Beide films moeten opnieuw opgebouwd worden: de oude verliest hem,
-- de nieuwe krijgt hem.
SELECT title_id, primary_title, actors FROM film_search WHERE title_id IN (31171, 178383) ORDER BY title_id;

UPDATE title_principal SET title_id = 178383
WHERE title_id = 31171 AND ordering = 14;

-- Verwacht na: Antichrist zonder Zoekmans, Creep met. Zoeken vindt Creep.
SELECT title_id, primary_title, actors FROM film_search WHERE title_id IN (31171, 178383) ORDER BY title_id;
SELECT title_id, primary_title FROM search_films('zoekmans');

\echo '=== A3 acteur verwijderen uit Creep ==='
DELETE FROM title_principal WHERE title_id = 178383 AND ordering = 14;

-- Verwacht na: Creep weer zonder Zoekmans, 0 treffers.
SELECT title_id, primary_title, actors FROM film_search WHERE title_id = 178383;
SELECT count(*) AS treffers_zoekmans FROM search_films('zoekmans');

-- ---------------------------------------------------------------------
-- title: titel en originele titel
-- ---------------------------------------------------------------------
\echo '=== T1 titel wijzigen: Inception wordt Inception Titeltest ==='
-- Verwacht voor: 0 treffers.
SELECT count(*) AS treffers_titeltest FROM search_films('titeltest');

UPDATE title SET primary_title = 'Inception Titeltest' WHERE title_id = 86933;

-- Verwacht na: de nieuwe titel in film_search, zoeken vindt de film.
SELECT title_id, primary_title, original_title FROM film_search WHERE title_id = 86933;
SELECT title_id, primary_title FROM search_films('titeltest');

\echo '=== T2 originele titel wijzigen: Origen (de Spaanse titel) ==='
-- Verwacht voor: Inception niet bij de treffers op 'origen'.
SELECT count(*) AS inception_bij_origen FROM search_films('origen', 1000) WHERE title_id = 86933;

UPDATE title SET original_title = 'Origen' WHERE title_id = 86933;

-- Verwacht na: original_title Origen, en Inception wel bij de treffers.
SELECT title_id, primary_title, original_title FROM film_search WHERE title_id = 86933;
SELECT count(*) AS inception_bij_origen FROM search_films('origen', 1000) WHERE title_id = 86933;

-- ---------------------------------------------------------------------
-- title_genre en genre
-- ---------------------------------------------------------------------
\echo '=== G1 genre toevoegen en weghalen: Western bij Inception ==='
SELECT title_id, genres FROM film_search WHERE title_id = 86933;

INSERT INTO title_genre (title_id, genre_id)
SELECT 86933, genre_id FROM genre WHERE name = 'Western';
-- Verwacht: Adventure, Sci-Fi, Thriller, Western
SELECT title_id, genres FROM film_search WHERE title_id = 86933;

DELETE FROM title_genre
WHERE title_id = 86933 AND genre_id = (SELECT genre_id FROM genre WHERE name = 'Western');
-- Verwacht: weer Adventure, Sci-Fi, Thriller
SELECT title_id, genres FROM film_search WHERE title_id = 86933;

\echo '=== G2 genre hernoemen: Game-Show wordt Spelshow ==='
-- Verwacht voor: 0 treffers op 'spelshow'.
SELECT count(*) AS treffers_spelshow FROM search_films('spelshow', 1000);

UPDATE genre SET name = 'Spelshow' WHERE name = 'Game-Show';

-- Verwacht na: evenveel treffers als films met dat genre.
SELECT (SELECT count(*) FROM search_films('spelshow', 1000)) AS treffers_spelshow,
       (SELECT count(*) FROM title_genre tg JOIN genre g USING (genre_id)
        WHERE g.name = 'Spelshow') AS films_met_genre;

-- ---------------------------------------------------------------------
-- title: film verwijderen
-- ---------------------------------------------------------------------
\echo '=== F1 film verwijderen: A Thin Life ==='
-- Verwacht voor: 1 zoekrij.
SELECT title_id, primary_title, genres, actors FROM film_search WHERE title_id = 27;

-- Eerst de kindrijen (hun foreign keys hebben geen CASCADE). Die
-- triggers bouwen de rij van de film telkens opnieuw op; de DELETE op
-- title neemt ze daarna met ON DELETE CASCADE mee.
DELETE FROM title_principal WHERE title_id = 27;
DELETE FROM title_genre     WHERE title_id = 27;
DELETE FROM title           WHERE title_id = 27;

-- Verwacht na: 0 zoekrijen.
SELECT count(*) AS zoekrijen_a_thin_life FROM film_search WHERE title_id = 27;

-- ---------------------------------------------------------------------
-- Rechten
-- ---------------------------------------------------------------------
\echo '=== D1 dba wijzigt een naam: de trigger synchroniseert ook dan ==='
-- De triggerfuncties zijn geen SECURITY DEFINER: ze draaien als dba.
-- dba heeft EXECUTE op refresh_film_search en alle rechten op
-- film_search, dus dat lukt. Verwacht: UPDATE 1, daarna Christopher
-- Dbatest als regisseur van Inception en treffers = verwacht.
SELECT title_id, directors FROM film_search WHERE title_id = 86933;
SET ROLE dba;
UPDATE person SET primary_name = 'Christopher Dbatest' WHERE person_id = 111926;
RESET ROLE;
SELECT title_id, directors FROM film_search WHERE title_id = 86933;
SELECT (SELECT count(*) FROM search_films('dbatest', 1000)) AS treffers_dbatest,
       (SELECT count(*) FROM v_film_search_bron
        WHERE title_id IN (SELECT title_id FROM title_principal WHERE person_id = 111926)
          AND (actors LIKE '%Dbatest%' OR directors LIKE '%Dbatest%')) AS verwacht;

\echo '=== R1 app_read: zoeken mag, film_search lezen en synchroniseren niet ==='
SET ROLE app_read;
-- Verwacht: rijen (via de SECURITY DEFINER-functie).
SELECT title_id, primary_title FROM search_films('interstellar', 3);
-- Verwacht: ERROR:  permission denied for table film_search
SELECT count(*) FROM film_search;
-- Verwacht: ERROR:  permission denied for function refresh_film_search
SELECT refresh_film_search(86933);
RESET ROLE;

-- ---------------------------------------------------------------------
-- Nog in de transactie: zijn alle geraakte films in sync?
-- ---------------------------------------------------------------------
\echo '=== Controle: geen drift voor de geraakte films ==='
-- Dezelfde vergelijking als in het begin, maar alleen voor de films die
-- hierboven veranderden (snel). Verwacht: drift 0.
WITH geraakt AS (
    SELECT title_id FROM title_principal WHERE person_id IN (126, 111926)
    UNION
    SELECT title_id FROM title_genre
    WHERE genre_id = (SELECT genre_id FROM genre WHERE name = 'Spelshow')
    UNION
    SELECT unnest(ARRAY[86933, 31171, 178383, 27])
)
SELECT (SELECT count(*) FROM geraakt) AS geraakte_films,
       (SELECT count(*) FROM (
            (SELECT title_id, primary_title, original_title, genres, directors, actors
             FROM film_search WHERE title_id IN (SELECT title_id FROM geraakt)
             EXCEPT
             SELECT title_id, primary_title, original_title, genres, directors, actors
             FROM v_film_search_bron WHERE title_id IN (SELECT title_id FROM geraakt))
            UNION ALL
            (SELECT title_id, primary_title, original_title, genres, directors, actors
             FROM v_film_search_bron WHERE title_id IN (SELECT title_id FROM geraakt)
             EXCEPT
             SELECT title_id, primary_title, original_title, genres, directors, actors
             FROM film_search WHERE title_id IN (SELECT title_id FROM geraakt))
        ) d) AS drift;

ROLLBACK;

\echo '=== Eindtoestand na ROLLBACK: alles terug zoals in het begin ==='
-- Verwacht: zoekrijen = films (A Thin Life is terug), Inception zoals in
-- de begintoestand, 0 treffers op de testnamen.
SELECT (SELECT count(*) FROM film_search) AS zoekrijen,
       (SELECT count(*) FROM title)       AS films;
SELECT title_id, primary_title, original_title, genres, directors, actors
FROM film_search WHERE title_id = 86933;
-- "or" tussen de woorden: een film die een van de woorden bevat, telt.
SELECT count(*) AS treffers_testnamen
FROM search_films('hernoemd or zoekmans or titeltest or spelshow or dbatest', 1000);
