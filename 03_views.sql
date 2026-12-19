-- =====================================================================
-- 03_views.sql  -  views voor de opzoekingen die de applicatie het meest
--                  nodig heeft
--
-- Een view is een opgeslagen query: er zit geen data in. Elke keer dat
-- iemand SELECT doet op een view, voert PostgreSQL de query eronder uit
-- op de tabellen van dat moment. De applicatie (de demowebsite in Flask) leest
-- alleen uit deze views en hoeft de joins dus niet te kennen.
--
-- Bevat:
--   1. v_top_films_per_genre  beste films per genre (window function rank)
--   2. v_filmografie          per persoon de films waaraan hij meewerkte
--   3. v_film_detail          een rij per film met alles voor de detailpagina
--
-- CREATE OR REPLACE VIEW: het script kan opnieuw draaien zonder DROP, en
-- de rechten (GRANT, 05_security.sql) op de view blijven behouden. Beperking:
-- OR REPLACE mag alleen kolommen achteraan toevoegen, niet hernoemen,
-- verwijderen of van type veranderen. Dan eerst DROP VIEW (en daarna
-- 05_security.sql opnieuw, want met de view verdwijnen ook de rechten).
--
-- Bewust GEEN materialized views: een materialized view is een
-- momentopname die pas bijgewerkt wordt na REFRESH MATERIALIZED VIEW.
-- Deze views lezen altijd de actuele tabellen, en dankzij de WHERE die
-- in de view geduwd wordt (pushdown) zijn ze ook snel genoeg.
--
-- Uitvoeren: python tests/psql.py -1 -f 03_views.sql
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1. v_top_films_per_genre
-- ---------------------------------------------------------------------
-- Rangschikt per genre de films op score. Alleen films met minstens
-- 25.000 stemmen doen mee: in onze data staat een film met 1.259 stemmen
-- op 10,0. Met weinig stemmen zegt de score niets. 25.000 is de grens die
-- IMDb zelf gebruikt voor zijn Top 250.
--
-- rank() OVER (PARTITION BY genre ORDER BY ...) is een window function:
--   PARTITION BY g.name  -> tel opnieuw vanaf 1 voor elk genre
--   ORDER BY ...         -> hoogste score eerst; bij gelijke score wint
--                           de film met de meeste stemmen
-- Anders dan GROUP BY blijft elke rij bestaan; er komt alleen een kolom
-- rang bij.
--
-- rank() en niet row_number(): twee films met exact dezelfde score en
-- hetzelfde aantal stemmen krijgen dezelfde rang. row_number() zou er
-- willekeurig een voor de ander zetten.
--
-- De view bevat ALLE films boven de stemmengrens, met hun rang. De
-- applicatie kiest zelf hoeveel ze er toont: WHERE rang <= 10.
CREATE OR REPLACE VIEW v_top_films_per_genre AS
SELECT g.name            AS genre,
       rank() OVER (PARTITION BY g.name
                    ORDER BY r.average_rating DESC, r.num_votes DESC) AS rang,
       t.title_id,
       t.imdb_tconst,
       t.primary_title,
       t.start_year,
       r.average_rating,
       r.num_votes
FROM genre g
JOIN title_genre tg ON tg.genre_id = g.genre_id
JOIN title t        ON t.title_id  = tg.title_id
JOIN rating r       ON r.title_id  = t.title_id
WHERE r.num_votes >= 25000;


-- ---------------------------------------------------------------------
-- 2. v_filmografie
-- ---------------------------------------------------------------------
-- Een rij per meewerking (= per rij in title_principal). Iemand die in
-- een film zowel regisseur als schrijver is, staat er dus twee keer in,
-- met een andere rolcategorie. Dat is juist: het zijn twee rollen.
--
-- Gewone JOIN (geen LEFT JOIN): elke kolom die we joinen is NOT NULL met
-- een foreign key, dus er gaat geen rij verloren.
--
-- primary_name staat erin zodat de applicatie op naam kan zoeken. Gebruik
-- dan lower(primary_name), zodat de index uit 02_indexes.sql gebruikt
-- wordt.
CREATE OR REPLACE VIEW v_filmografie AS
SELECT p.person_id,
       p.imdb_nconst,
       p.primary_name,
       t.title_id,
       t.imdb_tconst,
       t.primary_title,
       t.start_year,
       rc.name        AS role_category,
       tp.job,
       tp.characters,
       tp.ordering
FROM person p
JOIN title_principal tp ON tp.person_id        = p.person_id
JOIN title t            ON t.title_id          = tp.title_id
JOIN role_category rc   ON rc.role_category_id = tp.role_category_id;


-- ---------------------------------------------------------------------
-- 3. v_film_detail
-- ---------------------------------------------------------------------
-- Precies een rij per film, met alles wat een detailpagina nodig heeft.
--
-- LEFT JOIN rating: niet elke film heeft een score (217.255 van de
-- 391.307). Met een gewone JOIN zouden films zonder score verdwijnen.
--
-- Genres en cast zijn veel-op-veel. Als we die gewoon joinen, krijgt een
-- film met 3 genres en 5 acteurs 3 x 5 = 15 rijen. Daarom haalt een
-- subquery in de SELECT ze per film op en plakt string_agg ze aan elkaar
-- tot een tekst. Zo blijft het een rij per film, en de subquery draait
-- alleen voor de films die de query echt teruggeeft.
--
-- Top 5 cast: acteurs (actor, actress, self) met ordering <= 5. Alleen
-- ordering <= 5 is niet genoeg: bij kleinere films staan regisseur en
-- schrijver vaak al op plaats 1 tot 5, en die horen niet bij de cast.
-- Een film kan dus minder dan 5 namen hebben (of NULL: geen cast).
CREATE OR REPLACE VIEW v_film_detail AS
SELECT t.title_id,
       t.imdb_tconst,
       t.primary_title,
       t.start_year,
       t.runtime_minutes,
       (SELECT string_agg(g.name, ', ' ORDER BY g.name)
          FROM title_genre tg
          JOIN genre g ON g.genre_id = tg.genre_id
         WHERE tg.title_id = t.title_id)                   AS genres,
       r.average_rating,
       r.num_votes,
       (SELECT string_agg(p.primary_name, ', ' ORDER BY tp.ordering)
          FROM title_principal tp
          JOIN person p         ON p.person_id         = tp.person_id
          JOIN role_category rc ON rc.role_category_id = tp.role_category_id
         WHERE tp.title_id = t.title_id
           AND tp.ordering <= 5
           AND rc.name IN ('actor', 'actress', 'self'))    AS top_cast
FROM title t
LEFT JOIN rating r ON r.title_id = t.title_id;
