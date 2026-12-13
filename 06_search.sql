-- =====================================================================
-- 06_search.sql  -  platte zoektabel film_search met synchronisatie (kaart 10)
--
-- Een rij per film met alles waarop je zoekt: titel, originele titel,
-- acteurs, regisseurs en genres, plus een tsvector met een GIN-index.
-- Een zoekopdracht kijkt zo in een tabel in plaats van in zes tabellen
-- met joins. De prijs: dezelfde data staat twee keer in de databank en
-- moet gelijk blijven. Dat doen de triggers onderaan, allemaal via EEN
-- functie: refresh_film_search(title_id).
--
-- Voorwaarde: 01 t.e.m. 05b hebben gedraaid (05_security.sql zet de
-- standaardrechten die film_search en de functies hieronder krijgen).
-- Uitvoeren als imdb_owner:  python tests/psql.py -1 -f 06_search.sql
--
-- Mag opnieuw draaien: film_search wordt gedropt en opnieuw opgebouwd,
-- de rest is CREATE OR REPLACE. Na een nieuwe 01_schema.sql is alles
-- weg (01 dropt film_search mee): draai dan de import en 02 t.e.m. 06.
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1. De bron: wat er per film in film_search hoort
-- ---------------------------------------------------------------------
-- De definitie van een zoekrij staat EEN keer, in deze view. Zowel
-- refresh_film_search (een film) als rebuild_film_search (alle films)
-- lezen hieruit, dus ze kunnen nooit een verschillend resultaat geven.
-- De view dient ook om drift op te sporen: film_search EXCEPT deze view
-- moet altijd leeg zijn (zie tests/search_sync.sql).
--
-- Per film (zoals v_film_detail van kaart 7, met scalaire subqueries,
-- zodat WHERE title_id = ... in de view geduwd wordt):
--   genres     alle genres, alfabetisch
--   directors  alle regisseurs, in IMDb-volgorde (ordering)
--   actors     de eerste 10 acteurs/actrices volgens ordering. Staat
--              iemand twee keer in een film (twee rollen), dan telt hij
--              een keer, op zijn eerste plaats.
CREATE OR REPLACE VIEW v_film_search_bron AS
SELECT t.title_id,
       t.primary_title,
       t.original_title,
       (SELECT string_agg(g.name, ', ' ORDER BY g.name)
        FROM title_genre tg
        JOIN genre g ON g.genre_id = tg.genre_id
        WHERE tg.title_id = t.title_id) AS genres,
       (SELECT string_agg(d.primary_name, ', ' ORDER BY d.eerste)
        FROM (SELECT p.primary_name, min(tp.ordering) AS eerste
              FROM title_principal tp
              JOIN person p         ON p.person_id = tp.person_id
              JOIN role_category rc ON rc.role_category_id = tp.role_category_id
              WHERE tp.title_id = t.title_id
                AND rc.name = 'director'
              GROUP BY p.person_id, p.primary_name) d) AS directors,
       (SELECT string_agg(a.primary_name, ', ' ORDER BY a.eerste)
        FROM (SELECT p.primary_name, min(tp.ordering) AS eerste
              FROM title_principal tp
              JOIN person p         ON p.person_id = tp.person_id
              JOIN role_category rc ON rc.role_category_id = tp.role_category_id
              WHERE tp.title_id = t.title_id
                AND rc.name IN ('actor', 'actress')
              GROUP BY p.person_id, p.primary_name
              ORDER BY eerste
              LIMIT 10) a) AS actors
FROM title t;


-- ---------------------------------------------------------------------
-- 2. De zoektabel
-- ---------------------------------------------------------------------
DROP TABLE IF EXISTS film_search;

CREATE TABLE film_search (
    -- ON DELETE CASCADE: wordt een film uit title verwijderd, dan
    -- verdwijnt zijn zoekrij vanzelf mee. Daarvoor is geen trigger nodig.
    title_id       integer PRIMARY KEY
                   REFERENCES title (title_id) ON DELETE CASCADE,
    primary_title  text    NOT NULL,
    original_title text    NOT NULL,
    genres         text,                  -- NULL = geen genres
    directors      text,                  -- NULL = geen regisseur bekend
    actors         text,                  -- NULL = geen acteurs bekend
    -- De tsvector is een GENERATED kolom: PostgreSQL berekent hem zelf
    -- uit de tekstkolommen van DEZE rij, bij elke INSERT en UPDATE. Hij
    -- kan dus nooit verschillen van de tekst ernaast.
    --
    -- 'simple': splitst in woorden en zet in kleine letters, maar zonder
    -- stamming en zonder stopwoorden. Zie UITLEG_search.md: namen en
    -- titels in veel talen mogen niet als Engelse woorden behandeld worden.
    --
    -- Gewichten (A is het zwaarst, voor ts_rank): titels A, acteurs en
    -- regisseurs B, genres C. De originele titel komt er alleen bij als
    -- hij verschilt (nullif), anders telt elk titelwoord dubbel.
    document tsvector GENERATED ALWAYS AS (
        setweight(to_tsvector('simple', primary_title || ' '
                              || coalesce(nullif(original_title, primary_title), '')), 'A')
        || setweight(to_tsvector('simple', coalesce(actors, '')), 'B')
        || setweight(to_tsvector('simple', coalesce(directors, '')), 'B')
        || setweight(to_tsvector('simple', coalesce(genres, '')), 'C')
    ) STORED
);


-- ---------------------------------------------------------------------
-- 3. De twee functies die film_search vullen
-- ---------------------------------------------------------------------

-- refresh_film_search: bouwt de rij van EEN film opnieuw op uit de bron.
-- Alle synchronisatie loopt hierlangs. Weggooien en opnieuw invoegen is
-- eenvoudiger dan uitzoeken welke kolom veranderde, en het werkt ook als
-- de film (nog) geen rij had of niet meer bestaat (dan blijft er niets).
CREATE OR REPLACE FUNCTION refresh_film_search(p_title_id integer)
RETURNS void
LANGUAGE sql
AS $$
    DELETE FROM film_search WHERE title_id = p_title_id;
    INSERT INTO film_search (title_id, primary_title, original_title, genres, directors, actors)
    SELECT title_id, primary_title, original_title, genres, directors, actors
    FROM v_film_search_bron
    WHERE title_id = p_title_id;
$$;

-- rebuild_film_search: vult de hele tabel opnieuw, met EEN INSERT ... SELECT
-- over alle films. Voor na een bulkimport, waar 391.307 keer
-- refresh_film_search veel trager zou zijn. Geeft het aantal rijen terug.
CREATE OR REPLACE FUNCTION rebuild_film_search()
RETURNS bigint
LANGUAGE plpgsql
AS $$
DECLARE
    aantal bigint;
BEGIN
    TRUNCATE film_search;
    INSERT INTO film_search (title_id, primary_title, original_title, genres, directors, actors)
    SELECT title_id, primary_title, original_title, genres, directors, actors
    FROM v_film_search_bron;
    GET DIAGNOSTICS aantal = ROW_COUNT;
    RETURN aantal;
END;
$$;

-- Eerst vullen, dan pas de index: een index in een keer bouwen over
-- gevulde data is sneller dan hem rij per rij bijwerken (kaart 6).
SELECT rebuild_film_search() AS rijen_in_film_search;

CREATE INDEX idx_film_search_document ON film_search USING gin (document);

ANALYZE film_search;


-- ---------------------------------------------------------------------
-- 4. Zoeken
-- ---------------------------------------------------------------------
-- websearch_to_tsquery zet gewone invoer om naar een zoekvraag, zoals een
-- zoekmachine: 'tom hanks' = beide woorden, "de baas" = deze woorden na
-- elkaar, -horror = zonder dat woord. Rare tekens geven geen fout.
-- ts_rank geeft een score: hoe vaker en hoe zwaarder (A > B > C) de
-- woorden voorkomen, hoe hoger.
--
-- Volgorde: eerst ts_rank, bij gelijke rang de film met de meeste
-- stemmen (de bekendste), films zonder rating als laatste (NULLS LAST),
-- dan de titel. Het aantal stemmen komt bij het zoeken uit rating (LEFT
-- JOIN, op de primary key) en staat NIET in film_search: zo is er geen
-- extra synchronisatie nodig als een score of het aantal stemmen
-- verandert. Zie UITLEG_search.md.
--
-- SECURITY DEFINER: app_read mag film_search niet zelf lezen (zoals hij
-- ook geen tabellen mag lezen, alleen views). Deze functie draait als
-- haar eigenaar imdb_owner, en is het enige wat app_read krijgt. De vaste
-- search_path en de volledige namen (public.film_search) voorkomen dat
-- iemand een eigen tabel met dezelfde naam laat gebruiken (zoals bij
-- fn_rating_audit, kaart 9).
CREATE OR REPLACE FUNCTION search_films(zoekterm text, max_aantal integer DEFAULT 20)
RETURNS TABLE (title_id integer, imdb_tconst text, primary_title text,
               start_year smallint, genres text, directors text, actors text,
               rang real)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
    SELECT f.title_id, t.imdb_tconst, f.primary_title, t.start_year,
           f.genres, f.directors, f.actors,
           ts_rank(f.document, q.vraag) AS rang
    FROM public.film_search f
    JOIN public.title t       ON t.title_id = f.title_id
    LEFT JOIN public.rating r ON r.title_id = f.title_id
    CROSS JOIN websearch_to_tsquery('simple', zoekterm) AS q(vraag)
    WHERE f.document @@ q.vraag
    ORDER BY rang DESC, r.num_votes DESC NULLS LAST, f.primary_title, f.title_id
    LIMIT max_aantal;
$$;


-- ---------------------------------------------------------------------
-- 5. Synchronisatie: kleine triggers, allemaal via refresh_film_search
-- ---------------------------------------------------------------------
-- Allemaal AFTER ... FOR EACH ROW: de wijziging in de bron staat er al,
-- dus de refresh leest de nieuwe toestand. Gebeurt er een fout in de
-- refresh, dan faalt het hele statement en wordt ook de wijziging in de
-- bron teruggedraaid: de twee kunnen niet uit elkaar lopen.
--
-- Niet nodig: een trigger voor DELETE op title (ON DELETE CASCADE doet
-- het) en voor INSERT op person of genre (een nieuwe persoon of een nieuw
-- genre hoort nog bij geen enkele film).
--
-- Geen SECURITY DEFINER: wie de brontabellen mag wijzigen (imdb_owner en
-- dba), mag ook film_search wijzigen en refresh_film_search uitvoeren.
-- Zie UITLEG_search.md.

-- title: nieuwe film, of een gewijzigde (originele) titel.
CREATE OR REPLACE FUNCTION fn_search_sync_title()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    PERFORM refresh_film_search(NEW.title_id);
    RETURN NULL;          -- bij een AFTER-trigger wordt dit genegeerd
END;
$$;

CREATE OR REPLACE TRIGGER trg_title_search_insert
    AFTER INSERT ON title
    FOR EACH ROW
    EXECUTE FUNCTION fn_search_sync_title();

-- UPDATE OF ... vuurt als de kolom in de SET staat; de WHEN slaat het
-- over als de waarde toch gelijk bleef.
CREATE OR REPLACE TRIGGER trg_title_search_update
    AFTER UPDATE OF primary_title, original_title ON title
    FOR EACH ROW
    WHEN (OLD.primary_title  IS DISTINCT FROM NEW.primary_title
       OR OLD.original_title IS DISTINCT FROM NEW.original_title)
    EXECUTE FUNCTION fn_search_sync_title();

-- title_principal en title_genre: een koppelrij erbij, weg of gewijzigd.
-- Een functie voor allebei: ze hebben allebei een kolom title_id.
-- Verhuist een rij naar een andere film (title_id wijzigt), dan moeten
-- de oude EN de nieuwe film opnieuw opgebouwd worden.
CREATE OR REPLACE FUNCTION fn_search_sync_koppel()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP IN ('UPDATE', 'DELETE') THEN
        PERFORM refresh_film_search(OLD.title_id);
    END IF;
    IF TG_OP = 'INSERT' THEN
        PERFORM refresh_film_search(NEW.title_id);
    ELSIF TG_OP = 'UPDATE' AND NEW.title_id <> OLD.title_id THEN
        PERFORM refresh_film_search(NEW.title_id);
    END IF;
    RETURN NULL;
END;
$$;

CREATE OR REPLACE TRIGGER trg_title_principal_search
    AFTER INSERT OR UPDATE OR DELETE ON title_principal
    FOR EACH ROW
    EXECUTE FUNCTION fn_search_sync_koppel();

-- Ook UPDATE: wie genre_id of title_id van een koppelrij wijzigt, zou
-- anders een verouderde zoekrij achterlaten.
CREATE OR REPLACE TRIGGER trg_title_genre_search
    AFTER INSERT OR UPDATE OR DELETE ON title_genre
    FOR EACH ROW
    EXECUTE FUNCTION fn_search_sync_koppel();

-- person: een andere naam moet in elke film van die persoon komen.
-- Gebruikt de index op title_principal(person_id) van kaart 6.
CREATE OR REPLACE FUNCTION fn_search_sync_person()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    film integer;
BEGIN
    FOR film IN
        SELECT DISTINCT title_id FROM title_principal WHERE person_id = NEW.person_id
    LOOP
        PERFORM refresh_film_search(film);
    END LOOP;
    RETURN NULL;
END;
$$;

CREATE OR REPLACE TRIGGER trg_person_search
    AFTER UPDATE OF primary_name ON person
    FOR EACH ROW
    WHEN (OLD.primary_name IS DISTINCT FROM NEW.primary_name)
    EXECUTE FUNCTION fn_search_sync_person();

-- genre: een andere genrenaam moet in elke film van dat genre komen.
-- Niet gevraagd in de kaart, maar zonder deze trigger zou een hernoemd
-- genre de zoektabel stil laten verouderen.
CREATE OR REPLACE FUNCTION fn_search_sync_genre()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    film integer;
BEGIN
    FOR film IN
        SELECT title_id FROM title_genre WHERE genre_id = NEW.genre_id
    LOOP
        PERFORM refresh_film_search(film);
    END LOOP;
    RETURN NULL;
END;
$$;

CREATE OR REPLACE TRIGGER trg_genre_search
    AFTER UPDATE OF name ON genre
    FOR EACH ROW
    WHEN (OLD.name IS DISTINCT FROM NEW.name)
    EXECUTE FUNCTION fn_search_sync_genre();


-- ---------------------------------------------------------------------
-- 6. Rechten (de regels van kaart 9)
-- ---------------------------------------------------------------------
-- De standaardrechten uit 05_security.sql deden al het meeste voor wat
-- imdb_owner hier maakt: film_search en de view leesbaar voor editor,
-- alles voor dba, EXECUTE op de functies voor dba, niets voor PUBLIC.
-- Hier staat het toch voluit, zodat het script op zichzelf klopt.
REVOKE ALL ON film_search, v_film_search_bron FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION refresh_film_search(integer),
                           rebuild_film_search(),
                           search_films(text, integer),
                           fn_search_sync_title(),
                           fn_search_sync_koppel(),
                           fn_search_sync_person(),
                           fn_search_sync_genre()
    FROM PUBLIC;

-- app_read (de site): alleen zoeken, via de functie. Geen SELECT op
-- film_search zelf.
GRANT EXECUTE ON FUNCTION search_films(text, integer) TO app_read;

-- dba: alles, ook als de standaardrechten ooit anders staan.
GRANT ALL ON film_search, v_film_search_bron TO dba;
GRANT EXECUTE ON FUNCTION refresh_film_search(integer),
                          rebuild_film_search(),
                          search_films(text, integer),
                          fn_search_sync_title(),
                          fn_search_sync_koppel(),
                          fn_search_sync_person(),
                          fn_search_sync_genre()
    TO dba;
