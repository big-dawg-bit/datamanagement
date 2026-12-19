--
-- PostgreSQL database dump
--

\restrict sV8on6ckV004GfsRdKitnAcGM2lzdKgdZYhM7z12RqnIsSB1dtiLkdxBYfwFDgA

-- Dumped from database version 17.12
-- Dumped by pg_dump version 17.12

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: pg_trgm; Type: EXTENSION; Schema: -; Owner: -
--

CREATE EXTENSION IF NOT EXISTS pg_trgm WITH SCHEMA public;


--
-- Name: EXTENSION pg_trgm; Type: COMMENT; Schema: -; Owner: 
--

COMMENT ON EXTENSION pg_trgm IS 'text similarity measurement and index searching based on trigrams';


--
-- Name: fn_rating_audit(); Type: FUNCTION; Schema: public; Owner: imdb_owner
--

CREATE FUNCTION public.fn_rating_audit() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'pg_temp'
    AS $$
BEGIN
    IF (OLD.average_rating, OLD.num_votes)
       IS DISTINCT FROM (NEW.average_rating, NEW.num_votes) THEN
        INSERT INTO public.rating_audit (title_id, operation,
                                         old_average_rating, new_average_rating,
                                         old_num_votes, new_num_votes,
                                         changed_by)
        VALUES (NEW.title_id, 'UPDATE',
                OLD.average_rating, NEW.average_rating,
                OLD.num_votes, NEW.num_votes,
                session_user);
    END IF;

    -- Bij een AFTER-trigger wordt de return-waarde genegeerd: de rij is
    -- al gewijzigd. NULL is de gewoonte.
    RETURN NULL;
END;
$$;


ALTER FUNCTION public.fn_rating_audit() OWNER TO imdb_owner;

--
-- Name: fn_rating_votes_guard(); Type: FUNCTION; Schema: public; Owner: imdb_owner
--

CREATE FUNCTION public.fn_rating_votes_guard() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF NEW.num_votes < OLD.num_votes THEN
        RAISE EXCEPTION 'num_votes mag niet dalen (title_id %: van % naar %)',
                        OLD.title_id, OLD.num_votes, NEW.num_votes
              USING ERRCODE = 'check_violation';
    END IF;

    -- BEFORE-trigger: NEW teruggeven betekent "ga door met deze rij".
    -- (NULL teruggeven zou de rij stilletjes overslaan.)
    RETURN NEW;
END;
$$;


ALTER FUNCTION public.fn_rating_votes_guard() OWNER TO imdb_owner;

--
-- Name: fn_search_sync_genre(); Type: FUNCTION; Schema: public; Owner: imdb_owner
--

CREATE FUNCTION public.fn_search_sync_genre() RETURNS trigger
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


ALTER FUNCTION public.fn_search_sync_genre() OWNER TO imdb_owner;

--
-- Name: fn_search_sync_koppel(); Type: FUNCTION; Schema: public; Owner: imdb_owner
--

CREATE FUNCTION public.fn_search_sync_koppel() RETURNS trigger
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


ALTER FUNCTION public.fn_search_sync_koppel() OWNER TO imdb_owner;

--
-- Name: fn_search_sync_person(); Type: FUNCTION; Schema: public; Owner: imdb_owner
--

CREATE FUNCTION public.fn_search_sync_person() RETURNS trigger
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


ALTER FUNCTION public.fn_search_sync_person() OWNER TO imdb_owner;

--
-- Name: fn_search_sync_title(); Type: FUNCTION; Schema: public; Owner: imdb_owner
--

CREATE FUNCTION public.fn_search_sync_title() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    PERFORM refresh_film_search(NEW.title_id);
    RETURN NULL;          -- bij een AFTER-trigger wordt dit genegeerd
END;
$$;


ALTER FUNCTION public.fn_search_sync_title() OWNER TO imdb_owner;

--
-- Name: fn_title_tconst_lock(); Type: FUNCTION; Schema: public; Owner: imdb_owner
--

CREATE FUNCTION public.fn_title_tconst_lock() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF NEW.imdb_tconst IS DISTINCT FROM OLD.imdb_tconst THEN
        RAISE EXCEPTION 'imdb_tconst mag niet wijzigen (title_id %: % -> %)',
                        OLD.title_id, OLD.imdb_tconst, NEW.imdb_tconst
              USING ERRCODE = 'check_violation';
    END IF;

    RETURN NEW;
END;
$$;


ALTER FUNCTION public.fn_title_tconst_lock() OWNER TO imdb_owner;

--
-- Name: rebuild_film_search(); Type: FUNCTION; Schema: public; Owner: imdb_owner
--

CREATE FUNCTION public.rebuild_film_search() RETURNS bigint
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


ALTER FUNCTION public.rebuild_film_search() OWNER TO imdb_owner;

--
-- Name: refresh_film_search(integer); Type: FUNCTION; Schema: public; Owner: imdb_owner
--

CREATE FUNCTION public.refresh_film_search(p_title_id integer) RETURNS void
    LANGUAGE sql
    AS $$
    DELETE FROM film_search WHERE title_id = p_title_id;
    INSERT INTO film_search (title_id, primary_title, original_title, genres, directors, actors)
    SELECT title_id, primary_title, original_title, genres, directors, actors
    FROM v_film_search_bron
    WHERE title_id = p_title_id;
$$;


ALTER FUNCTION public.refresh_film_search(p_title_id integer) OWNER TO imdb_owner;

--
-- Name: search_films(text, integer); Type: FUNCTION; Schema: public; Owner: imdb_owner
--

CREATE FUNCTION public.search_films(zoekterm text, max_aantal integer DEFAULT 20) RETURNS TABLE(title_id integer, imdb_tconst text, primary_title text, start_year smallint, genres text, directors text, actors text, rang real)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'pg_temp'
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


ALTER FUNCTION public.search_films(zoekterm text, max_aantal integer) OWNER TO imdb_owner;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: film_search; Type: TABLE; Schema: public; Owner: imdb_owner
--

CREATE TABLE public.film_search (
    title_id integer NOT NULL,
    primary_title text NOT NULL,
    original_title text NOT NULL,
    genres text,
    directors text,
    actors text,
    document tsvector GENERATED ALWAYS AS ((((setweight(to_tsvector('simple'::regconfig, ((primary_title || ' '::text) || COALESCE(NULLIF(original_title, primary_title), ''::text))), 'A'::"char") || setweight(to_tsvector('simple'::regconfig, COALESCE(actors, ''::text)), 'B'::"char")) || setweight(to_tsvector('simple'::regconfig, COALESCE(directors, ''::text)), 'B'::"char")) || setweight(to_tsvector('simple'::regconfig, COALESCE(genres, ''::text)), 'C'::"char"))) STORED
);


ALTER TABLE public.film_search OWNER TO imdb_owner;

--
-- Name: TABLE film_search; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON TABLE public.film_search IS 'Platte zoektabel: een rij per film met titel, genres, regisseurs en acteurs als tekst. Afgeleid van de relationele tabellen en door triggers gelijk gehouden.';


--
-- Name: COLUMN film_search.title_id; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.film_search.title_id IS 'De film. Primary key en foreign key naar title met ON DELETE CASCADE.';


--
-- Name: COLUMN film_search.primary_title; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.film_search.primary_title IS 'Kopie van title.primary_title.';


--
-- Name: COLUMN film_search.original_title; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.film_search.original_title IS 'Kopie van title.original_title.';


--
-- Name: COLUMN film_search.genres; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.film_search.genres IS 'Alle genres van de film in een tekst, alfabetisch. NULL = geen genres.';


--
-- Name: COLUMN film_search.directors; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.film_search.directors IS 'Alle regisseurs van de film in een tekst. NULL = geen regisseur bekend.';


--
-- Name: COLUMN film_search.actors; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.film_search.actors IS 'De eerste tien acteurs en actrices volgens ordering, in een tekst. NULL = geen acteurs bekend.';


--
-- Name: COLUMN film_search.document; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.film_search.document IS 'Doorzoekbare vorm van de tekstkolommen (tsvector, configuratie simple). Door PostgreSQL zelf berekend; titels wegen het zwaarst, dan acteurs en regisseurs, dan genres.';


--
-- Name: genre; Type: TABLE; Schema: public; Owner: imdb_owner
--

CREATE TABLE public.genre (
    genre_id integer NOT NULL,
    name text NOT NULL
);


ALTER TABLE public.genre OWNER TO imdb_owner;

--
-- Name: TABLE genre; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON TABLE public.genre IS 'Lijst van genres, zoals Drama of Horror.';


--
-- Name: COLUMN genre.genre_id; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.genre.genre_id IS 'Eigen sleutel. PostgreSQL deelt het nummer zelf uit (identity-kolom).';


--
-- Name: COLUMN genre.name; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.genre.name IS 'Naam van het genre. Uniek.';


--
-- Name: genre_genre_id_seq; Type: SEQUENCE; Schema: public; Owner: imdb_owner
--

ALTER TABLE public.genre ALTER COLUMN genre_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.genre_genre_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: person; Type: TABLE; Schema: public; Owner: imdb_owner
--

CREATE TABLE public.person (
    person_id integer NOT NULL,
    imdb_nconst text NOT NULL,
    primary_name text NOT NULL,
    birth_year smallint,
    death_year smallint
);


ALTER TABLE public.person OWNER TO imdb_owner;

--
-- Name: TABLE person; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON TABLE public.person IS 'Iemand die aan minstens een film uit de subset meewerkt.';


--
-- Name: COLUMN person.person_id; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.person.person_id IS 'Eigen sleutel. PostgreSQL deelt het nummer zelf uit (identity-kolom).';


--
-- Name: COLUMN person.imdb_nconst; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.person.imdb_nconst IS 'IMDb-code van de persoon (nm...). Uniek.';


--
-- Name: COLUMN person.primary_name; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.person.primary_name IS 'Naam waaronder de persoon het best bekend is.';


--
-- Name: COLUMN person.birth_year; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.person.birth_year IS 'Geboortejaar. NULL = onbekend.';


--
-- Name: COLUMN person.death_year; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.person.death_year IS 'Sterfjaar. NULL = onbekend of nog in leven.';


--
-- Name: person_person_id_seq; Type: SEQUENCE; Schema: public; Owner: imdb_owner
--

ALTER TABLE public.person ALTER COLUMN person_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.person_person_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: person_profession; Type: TABLE; Schema: public; Owner: imdb_owner
--

CREATE TABLE public.person_profession (
    person_id integer NOT NULL,
    profession_id integer NOT NULL
);


ALTER TABLE public.person_profession OWNER TO imdb_owner;

--
-- Name: TABLE person_profession; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON TABLE public.person_profession IS 'Koppeltabel: welke persoon heeft welk beroep (veel-op-veel).';


--
-- Name: COLUMN person_profession.person_id; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.person_profession.person_id IS 'De persoon.';


--
-- Name: COLUMN person_profession.profession_id; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.person_profession.profession_id IS 'Het beroep.';


--
-- Name: profession; Type: TABLE; Schema: public; Owner: imdb_owner
--

CREATE TABLE public.profession (
    profession_id integer NOT NULL,
    name text NOT NULL
);


ALTER TABLE public.profession OWNER TO imdb_owner;

--
-- Name: TABLE profession; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON TABLE public.profession IS 'Lijst van beroepen: wat een persoon in het algemeen doet, los van een film.';


--
-- Name: COLUMN profession.profession_id; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.profession.profession_id IS 'Eigen sleutel. PostgreSQL deelt het nummer zelf uit (identity-kolom).';


--
-- Name: COLUMN profession.name; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.profession.name IS 'Naam van het beroep, zoals actor of producer. Uniek.';


--
-- Name: profession_profession_id_seq; Type: SEQUENCE; Schema: public; Owner: imdb_owner
--

ALTER TABLE public.profession ALTER COLUMN profession_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.profession_profession_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: rating; Type: TABLE; Schema: public; Owner: imdb_owner
--

CREATE TABLE public.rating (
    title_id integer NOT NULL,
    average_rating numeric(3,1) NOT NULL,
    num_votes integer NOT NULL,
    CONSTRAINT rating_average_rating_check CHECK (((average_rating >= (1)::numeric) AND (average_rating <= (10)::numeric))),
    CONSTRAINT rating_num_votes_check CHECK ((num_votes >= 0))
);


ALTER TABLE public.rating OWNER TO imdb_owner;

--
-- Name: TABLE rating; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON TABLE public.rating IS 'IMDb-score van een film. Hoogstens een rij per film; een film die niet in het ratingbestand van IMDb staat, heeft geen rij.';


--
-- Name: COLUMN rating.title_id; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.rating.title_id IS 'De film. Primary key en tegelijk foreign key naar title.';


--
-- Name: COLUMN rating.average_rating; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.rating.average_rating IS 'Gemiddelde score, van 1.0 tot 10.0.';


--
-- Name: COLUMN rating.num_votes; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.rating.num_votes IS 'Aantal stemmen. Kan niet dalen (trigger trg_rating_votes_guard).';


--
-- Name: rating_audit; Type: TABLE; Schema: public; Owner: imdb_owner
--

CREATE TABLE public.rating_audit (
    rating_audit_id bigint NOT NULL,
    title_id integer NOT NULL,
    operation text NOT NULL,
    old_average_rating numeric(3,1),
    new_average_rating numeric(3,1),
    old_num_votes integer,
    new_num_votes integer,
    changed_by text DEFAULT SESSION_USER NOT NULL,
    changed_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT rating_audit_operation_check CHECK ((operation = ANY (ARRAY['INSERT'::text, 'UPDATE'::text, 'DELETE'::text])))
);


ALTER TABLE public.rating_audit OWNER TO imdb_owner;

--
-- Name: TABLE rating_audit; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON TABLE public.rating_audit IS 'Logboek van wijzigingen aan rating. Gevuld door de trigger trg_rating_audit, nooit door de import.';


--
-- Name: COLUMN rating_audit.rating_audit_id; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.rating_audit.rating_audit_id IS 'Eigen sleutel. PostgreSQL deelt het nummer zelf uit (identity-kolom).';


--
-- Name: COLUMN rating_audit.title_id; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.rating_audit.title_id IS 'De film waarvan de score gewijzigd is.';


--
-- Name: COLUMN rating_audit.operation; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.rating_audit.operation IS 'Soort wijziging: INSERT, UPDATE of DELETE. De trigger logt alleen UPDATE.';


--
-- Name: COLUMN rating_audit.old_average_rating; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.rating_audit.old_average_rating IS 'Score voor de wijziging. NULL bij INSERT.';


--
-- Name: COLUMN rating_audit.new_average_rating; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.rating_audit.new_average_rating IS 'Score na de wijziging. NULL bij DELETE.';


--
-- Name: COLUMN rating_audit.old_num_votes; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.rating_audit.old_num_votes IS 'Aantal stemmen voor de wijziging.';


--
-- Name: COLUMN rating_audit.new_num_votes; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.rating_audit.new_num_votes IS 'Aantal stemmen na de wijziging.';


--
-- Name: COLUMN rating_audit.changed_by; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.rating_audit.changed_by IS 'Loginrol die de wijziging deed (session_user).';


--
-- Name: COLUMN rating_audit.changed_at; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.rating_audit.changed_at IS 'Tijdstip van de wijziging.';


--
-- Name: rating_audit_rating_audit_id_seq; Type: SEQUENCE; Schema: public; Owner: imdb_owner
--

ALTER TABLE public.rating_audit ALTER COLUMN rating_audit_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.rating_audit_rating_audit_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: role_category; Type: TABLE; Schema: public; Owner: imdb_owner
--

CREATE TABLE public.role_category (
    role_category_id integer NOT NULL,
    name text NOT NULL
);


ALTER TABLE public.role_category OWNER TO imdb_owner;

--
-- Name: TABLE role_category; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON TABLE public.role_category IS 'Lijst van rollen: wat een persoon in een bepaalde film doet.';


--
-- Name: COLUMN role_category.role_category_id; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.role_category.role_category_id IS 'Eigen sleutel. PostgreSQL deelt het nummer zelf uit (identity-kolom).';


--
-- Name: COLUMN role_category.name; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.role_category.name IS 'Naam van de rol, zoals actor, actress of director. Uniek.';


--
-- Name: role_category_role_category_id_seq; Type: SEQUENCE; Schema: public; Owner: imdb_owner
--

ALTER TABLE public.role_category ALTER COLUMN role_category_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.role_category_role_category_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: stg_name_basics; Type: TABLE; Schema: public; Owner: imdb_owner
--

CREATE UNLOGGED TABLE public.stg_name_basics (
    nconst text,
    primary_name text,
    birth_year text,
    death_year text,
    primary_profession text,
    known_for_titles text
);


ALTER TABLE public.stg_name_basics OWNER TO imdb_owner;

--
-- Name: TABLE stg_name_basics; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON TABLE public.stg_name_basics IS 'Staging: name.basics.tsv.gz ongewijzigd, alle personen van IMDb.';


--
-- Name: COLUMN stg_name_basics.nconst; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_name_basics.nconst IS 'IMDb-code van de persoon (nm...).';


--
-- Name: COLUMN stg_name_basics.primary_name; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_name_basics.primary_name IS 'IMDb-kolom primaryName.';


--
-- Name: COLUMN stg_name_basics.birth_year; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_name_basics.birth_year IS 'IMDb-kolom birthYear.';


--
-- Name: COLUMN stg_name_basics.death_year; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_name_basics.death_year IS 'IMDb-kolom deathYear.';


--
-- Name: COLUMN stg_name_basics.primary_profession; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_name_basics.primary_profession IS 'IMDb-kolom primaryProfession: beroepen, gescheiden door komma''s.';


--
-- Name: COLUMN stg_name_basics.known_for_titles; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_name_basics.known_for_titles IS 'IMDb-kolom knownForTitles. Niet overgenomen.';


--
-- Name: stg_principals_subset; Type: TABLE; Schema: public; Owner: imdb_owner
--

CREATE UNLOGGED TABLE public.stg_principals_subset (
    tconst text,
    ordering text,
    nconst text,
    category text,
    job text,
    characters text
);


ALTER TABLE public.stg_principals_subset OWNER TO imdb_owner;

--
-- Name: TABLE stg_principals_subset; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON TABLE public.stg_principals_subset IS 'Staging: de rijen van stg_title_principals die bij de gekozen films horen.';


--
-- Name: COLUMN stg_principals_subset.tconst; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_principals_subset.tconst IS 'IMDb-code van de titel (tt...).';


--
-- Name: COLUMN stg_principals_subset.ordering; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_principals_subset.ordering IS 'Volgnummer binnen de titel.';


--
-- Name: COLUMN stg_principals_subset.nconst; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_principals_subset.nconst IS 'IMDb-code van de persoon (nm...).';


--
-- Name: COLUMN stg_principals_subset.category; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_principals_subset.category IS 'Rol in deze titel, zoals actor of director.';


--
-- Name: COLUMN stg_principals_subset.job; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_principals_subset.job IS 'Preciezere omschrijving van het werk.';


--
-- Name: COLUMN stg_principals_subset.characters; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_principals_subset.characters IS 'Gespeelde personages, als tekst.';


--
-- Name: stg_title_basics; Type: TABLE; Schema: public; Owner: imdb_owner
--

CREATE UNLOGGED TABLE public.stg_title_basics (
    tconst text,
    title_type text,
    primary_title text,
    original_title text,
    is_adult text,
    start_year text,
    end_year text,
    runtime_minutes text,
    genres text
);


ALTER TABLE public.stg_title_basics OWNER TO imdb_owner;

--
-- Name: TABLE stg_title_basics; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON TABLE public.stg_title_basics IS 'Staging: title.basics.tsv.gz ongewijzigd, alle titels van IMDb.';


--
-- Name: COLUMN stg_title_basics.tconst; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_title_basics.tconst IS 'IMDb-code van de titel (tt...).';


--
-- Name: COLUMN stg_title_basics.title_type; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_title_basics.title_type IS 'IMDb-kolom titleType: soort titel, zoals movie, short of tvSeries.';


--
-- Name: COLUMN stg_title_basics.primary_title; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_title_basics.primary_title IS 'IMDb-kolom primaryTitle.';


--
-- Name: COLUMN stg_title_basics.original_title; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_title_basics.original_title IS 'IMDb-kolom originalTitle.';


--
-- Name: COLUMN stg_title_basics.is_adult; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_title_basics.is_adult IS 'IMDb-kolom isAdult: 0 of 1.';


--
-- Name: COLUMN stg_title_basics.start_year; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_title_basics.start_year IS 'IMDb-kolom startYear.';


--
-- Name: COLUMN stg_title_basics.end_year; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_title_basics.end_year IS 'IMDb-kolom endYear: alleen voor series. Niet overgenomen.';


--
-- Name: COLUMN stg_title_basics.runtime_minutes; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_title_basics.runtime_minutes IS 'IMDb-kolom runtimeMinutes.';


--
-- Name: COLUMN stg_title_basics.genres; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_title_basics.genres IS 'Genres, gescheiden door komma''s.';


--
-- Name: stg_title_principals; Type: TABLE; Schema: public; Owner: imdb_owner
--

CREATE UNLOGGED TABLE public.stg_title_principals (
    tconst text,
    ordering text,
    nconst text,
    category text,
    job text,
    characters text
);


ALTER TABLE public.stg_title_principals OWNER TO imdb_owner;

--
-- Name: TABLE stg_title_principals; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON TABLE public.stg_title_principals IS 'Staging: title.principals.tsv.gz ongewijzigd, voor alle titels van IMDb.';


--
-- Name: COLUMN stg_title_principals.tconst; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_title_principals.tconst IS 'IMDb-code van de titel (tt...).';


--
-- Name: COLUMN stg_title_principals.ordering; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_title_principals.ordering IS 'Volgnummer binnen de titel.';


--
-- Name: COLUMN stg_title_principals.nconst; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_title_principals.nconst IS 'IMDb-code van de persoon (nm...).';


--
-- Name: COLUMN stg_title_principals.category; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_title_principals.category IS 'Rol in deze titel, zoals actor of director.';


--
-- Name: COLUMN stg_title_principals.job; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_title_principals.job IS 'Preciezere omschrijving van het werk.';


--
-- Name: COLUMN stg_title_principals.characters; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_title_principals.characters IS 'Gespeelde personages, als tekst.';


--
-- Name: stg_title_ratings; Type: TABLE; Schema: public; Owner: imdb_owner
--

CREATE UNLOGGED TABLE public.stg_title_ratings (
    tconst text,
    average_rating text,
    num_votes text
);


ALTER TABLE public.stg_title_ratings OWNER TO imdb_owner;

--
-- Name: TABLE stg_title_ratings; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON TABLE public.stg_title_ratings IS 'Staging: title.ratings.tsv.gz ongewijzigd.';


--
-- Name: COLUMN stg_title_ratings.tconst; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_title_ratings.tconst IS 'IMDb-code van de titel (tt...).';


--
-- Name: COLUMN stg_title_ratings.average_rating; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_title_ratings.average_rating IS 'IMDb-kolom averageRating.';


--
-- Name: COLUMN stg_title_ratings.num_votes; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_title_ratings.num_votes IS 'IMDb-kolom numVotes.';


--
-- Name: stg_title_subset; Type: TABLE; Schema: public; Owner: imdb_owner
--

CREATE UNLOGGED TABLE public.stg_title_subset (
    tconst text,
    title_type text,
    primary_title text,
    original_title text,
    is_adult text,
    start_year text,
    end_year text,
    runtime_minutes text,
    genres text
);


ALTER TABLE public.stg_title_subset OWNER TO imdb_owner;

--
-- Name: TABLE stg_title_subset; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON TABLE public.stg_title_subset IS 'Staging: de gekozen films uit stg_title_basics (type movie, vanaf het gekozen jaar), elke tconst een keer.';


--
-- Name: COLUMN stg_title_subset.tconst; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_title_subset.tconst IS 'IMDb-code van de titel (tt...).';


--
-- Name: COLUMN stg_title_subset.title_type; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_title_subset.title_type IS 'Soort titel. Hier altijd movie.';


--
-- Name: COLUMN stg_title_subset.primary_title; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_title_subset.primary_title IS 'IMDb-kolom primaryTitle.';


--
-- Name: COLUMN stg_title_subset.original_title; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_title_subset.original_title IS 'IMDb-kolom originalTitle.';


--
-- Name: COLUMN stg_title_subset.is_adult; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_title_subset.is_adult IS 'IMDb-kolom isAdult: 0 of 1.';


--
-- Name: COLUMN stg_title_subset.start_year; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_title_subset.start_year IS 'IMDb-kolom startYear.';


--
-- Name: COLUMN stg_title_subset.end_year; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_title_subset.end_year IS 'IMDb-kolom endYear. Niet overgenomen.';


--
-- Name: COLUMN stg_title_subset.runtime_minutes; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_title_subset.runtime_minutes IS 'IMDb-kolom runtimeMinutes.';


--
-- Name: COLUMN stg_title_subset.genres; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.stg_title_subset.genres IS 'Genres, gescheiden door komma''s.';


--
-- Name: title; Type: TABLE; Schema: public; Owner: imdb_owner
--

CREATE TABLE public.title (
    title_id integer NOT NULL,
    imdb_tconst text NOT NULL,
    primary_title text NOT NULL,
    original_title text NOT NULL,
    is_adult boolean NOT NULL,
    start_year smallint NOT NULL,
    runtime_minutes integer,
    CONSTRAINT title_runtime_minutes_check CHECK ((runtime_minutes > 0)),
    CONSTRAINT title_start_year_check CHECK (((start_year >= 1870) AND (start_year <= 2100)))
);


ALTER TABLE public.title OWNER TO imdb_owner;

--
-- Name: TABLE title; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON TABLE public.title IS 'Een film. Alleen IMDb-titels van het type movie uit de gekozen subset.';


--
-- Name: COLUMN title.title_id; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.title.title_id IS 'Eigen sleutel. PostgreSQL deelt het nummer zelf uit (identity-kolom).';


--
-- Name: COLUMN title.imdb_tconst; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.title.imdb_tconst IS 'IMDb-code van de film (tt...). Uniek en niet te wijzigen (trigger trg_title_tconst_lock).';


--
-- Name: COLUMN title.primary_title; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.title.primary_title IS 'Titel waaronder de film het best bekend is.';


--
-- Name: COLUMN title.original_title; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.title.original_title IS 'Titel in de oorspronkelijke taal. Vaak gelijk aan primary_title.';


--
-- Name: COLUMN title.is_adult; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.title.is_adult IS 'true = film voor volwassenen volgens IMDb.';


--
-- Name: COLUMN title.start_year; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.title.start_year IS 'Jaar van uitbrengen. Tussen 1870 en 2100.';


--
-- Name: COLUMN title.runtime_minutes; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.title.runtime_minutes IS 'Speelduur in minuten, groter dan 0. NULL = onbekend.';


--
-- Name: title_genre; Type: TABLE; Schema: public; Owner: imdb_owner
--

CREATE TABLE public.title_genre (
    title_id integer NOT NULL,
    genre_id integer NOT NULL
);


ALTER TABLE public.title_genre OWNER TO imdb_owner;

--
-- Name: TABLE title_genre; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON TABLE public.title_genre IS 'Koppeltabel: welke film heeft welk genre (veel-op-veel).';


--
-- Name: COLUMN title_genre.title_id; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.title_genre.title_id IS 'De film.';


--
-- Name: COLUMN title_genre.genre_id; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.title_genre.genre_id IS 'Het genre.';


--
-- Name: title_principal; Type: TABLE; Schema: public; Owner: imdb_owner
--

CREATE TABLE public.title_principal (
    title_id integer NOT NULL,
    ordering smallint NOT NULL,
    person_id integer NOT NULL,
    role_category_id integer NOT NULL,
    job text,
    characters text,
    CONSTRAINT title_principal_ordering_check CHECK ((ordering > 0))
);


ALTER TABLE public.title_principal OWNER TO imdb_owner;

--
-- Name: TABLE title_principal; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON TABLE public.title_principal IS 'Wie werkte mee aan welke film, in welke rol. Een persoon kan meer dan een keer in dezelfde film staan.';


--
-- Name: COLUMN title_principal.title_id; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.title_principal.title_id IS 'De film. Samen met ordering de primary key.';


--
-- Name: COLUMN title_principal.ordering; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.title_principal.ordering IS 'Volgnummer van IMDb binnen de film, vanaf 1. De belangrijkste namen staan eerst.';


--
-- Name: COLUMN title_principal.person_id; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.title_principal.person_id IS 'De persoon.';


--
-- Name: COLUMN title_principal.role_category_id; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.title_principal.role_category_id IS 'De rol van de persoon in deze film.';


--
-- Name: COLUMN title_principal.job; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.title_principal.job IS 'Preciezere omschrijving van het werk, zoals screenplay. Vaak NULL.';


--
-- Name: COLUMN title_principal.characters; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON COLUMN public.title_principal.characters IS 'Gespeelde personages, als ruwe IMDb-tekst, bv. ["Neo"]. NULL = niet ingevuld.';


--
-- Name: title_title_id_seq; Type: SEQUENCE; Schema: public; Owner: imdb_owner
--

ALTER TABLE public.title ALTER COLUMN title_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.title_title_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: v_film_detail; Type: VIEW; Schema: public; Owner: imdb_owner
--

CREATE VIEW public.v_film_detail AS
 SELECT t.title_id,
    t.imdb_tconst,
    t.primary_title,
    t.start_year,
    t.runtime_minutes,
    ( SELECT string_agg(g.name, ', '::text ORDER BY g.name) AS string_agg
           FROM (public.title_genre tg
             JOIN public.genre g ON ((g.genre_id = tg.genre_id)))
          WHERE (tg.title_id = t.title_id)) AS genres,
    r.average_rating,
    r.num_votes,
    ( SELECT string_agg(p.primary_name, ', '::text ORDER BY tp.ordering) AS string_agg
           FROM ((public.title_principal tp
             JOIN public.person p ON ((p.person_id = tp.person_id)))
             JOIN public.role_category rc ON ((rc.role_category_id = tp.role_category_id)))
          WHERE ((tp.title_id = t.title_id) AND (tp.ordering <= 5) AND (rc.name = ANY (ARRAY['actor'::text, 'actress'::text, 'self'::text])))) AS top_cast
   FROM (public.title t
     LEFT JOIN public.rating r ON ((r.title_id = t.title_id)));


ALTER VIEW public.v_film_detail OWNER TO imdb_owner;

--
-- Name: VIEW v_film_detail; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON VIEW public.v_film_detail IS 'Een rij per film met score, genres en de belangrijkste acteurs.';


--
-- Name: v_film_search_bron; Type: VIEW; Schema: public; Owner: imdb_owner
--

CREATE VIEW public.v_film_search_bron AS
 SELECT title_id,
    primary_title,
    original_title,
    ( SELECT string_agg(g.name, ', '::text ORDER BY g.name) AS string_agg
           FROM (public.title_genre tg
             JOIN public.genre g ON ((g.genre_id = tg.genre_id)))
          WHERE (tg.title_id = t.title_id)) AS genres,
    ( SELECT string_agg(d.primary_name, ', '::text ORDER BY d.eerste) AS string_agg
           FROM ( SELECT p.primary_name,
                    min(tp.ordering) AS eerste
                   FROM ((public.title_principal tp
                     JOIN public.person p ON ((p.person_id = tp.person_id)))
                     JOIN public.role_category rc ON ((rc.role_category_id = tp.role_category_id)))
                  WHERE ((tp.title_id = t.title_id) AND (rc.name = 'director'::text))
                  GROUP BY p.person_id, p.primary_name) d) AS directors,
    ( SELECT string_agg(a.primary_name, ', '::text ORDER BY a.eerste) AS string_agg
           FROM ( SELECT p.primary_name,
                    min(tp.ordering) AS eerste
                   FROM ((public.title_principal tp
                     JOIN public.person p ON ((p.person_id = tp.person_id)))
                     JOIN public.role_category rc ON ((rc.role_category_id = tp.role_category_id)))
                  WHERE ((tp.title_id = t.title_id) AND (rc.name = ANY (ARRAY['actor'::text, 'actress'::text])))
                  GROUP BY p.person_id, p.primary_name
                  ORDER BY (min(tp.ordering))
                 LIMIT 10) a) AS actors
   FROM public.title t;


ALTER VIEW public.v_film_search_bron OWNER TO imdb_owner;

--
-- Name: VIEW v_film_search_bron; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON VIEW public.v_film_search_bron IS 'Berekent uit de relationele tabellen hoe de rij van een film in film_search moet zijn.';


--
-- Name: v_filmografie; Type: VIEW; Schema: public; Owner: imdb_owner
--

CREATE VIEW public.v_filmografie AS
 SELECT p.person_id,
    p.imdb_nconst,
    p.primary_name,
    t.title_id,
    t.imdb_tconst,
    t.primary_title,
    t.start_year,
    rc.name AS role_category,
    tp.job,
    tp.characters,
    tp.ordering
   FROM (((public.person p
     JOIN public.title_principal tp ON ((tp.person_id = p.person_id)))
     JOIN public.title t ON ((t.title_id = tp.title_id)))
     JOIN public.role_category rc ON ((rc.role_category_id = tp.role_category_id)));


ALTER VIEW public.v_filmografie OWNER TO imdb_owner;

--
-- Name: VIEW v_filmografie; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON VIEW public.v_filmografie IS 'Een rij per medewerking: persoon, film en rol.';


--
-- Name: v_top_films_per_genre; Type: VIEW; Schema: public; Owner: imdb_owner
--

CREATE VIEW public.v_top_films_per_genre AS
 SELECT g.name AS genre,
    rank() OVER (PARTITION BY g.name ORDER BY r.average_rating DESC, r.num_votes DESC) AS rang,
    t.title_id,
    t.imdb_tconst,
    t.primary_title,
    t.start_year,
    r.average_rating,
    r.num_votes
   FROM (((public.genre g
     JOIN public.title_genre tg ON ((tg.genre_id = g.genre_id)))
     JOIN public.title t ON ((t.title_id = tg.title_id)))
     JOIN public.rating r ON ((r.title_id = t.title_id)))
  WHERE (r.num_votes >= 25000);


ALTER VIEW public.v_top_films_per_genre OWNER TO imdb_owner;

--
-- Name: VIEW v_top_films_per_genre; Type: COMMENT; Schema: public; Owner: imdb_owner
--

COMMENT ON VIEW public.v_top_films_per_genre IS 'Rangschikking per genre volgens score, alleen films met minstens 25000 stemmen.';


--
-- Name: film_search film_search_pkey; Type: CONSTRAINT; Schema: public; Owner: imdb_owner
--

ALTER TABLE ONLY public.film_search
    ADD CONSTRAINT film_search_pkey PRIMARY KEY (title_id);


--
-- Name: genre genre_name_key; Type: CONSTRAINT; Schema: public; Owner: imdb_owner
--

ALTER TABLE ONLY public.genre
    ADD CONSTRAINT genre_name_key UNIQUE (name);


--
-- Name: genre genre_pkey; Type: CONSTRAINT; Schema: public; Owner: imdb_owner
--

ALTER TABLE ONLY public.genre
    ADD CONSTRAINT genre_pkey PRIMARY KEY (genre_id);


--
-- Name: person person_imdb_nconst_key; Type: CONSTRAINT; Schema: public; Owner: imdb_owner
--

ALTER TABLE ONLY public.person
    ADD CONSTRAINT person_imdb_nconst_key UNIQUE (imdb_nconst);


--
-- Name: person person_pkey; Type: CONSTRAINT; Schema: public; Owner: imdb_owner
--

ALTER TABLE ONLY public.person
    ADD CONSTRAINT person_pkey PRIMARY KEY (person_id);


--
-- Name: person_profession person_profession_pkey; Type: CONSTRAINT; Schema: public; Owner: imdb_owner
--

ALTER TABLE ONLY public.person_profession
    ADD CONSTRAINT person_profession_pkey PRIMARY KEY (person_id, profession_id);


--
-- Name: profession profession_name_key; Type: CONSTRAINT; Schema: public; Owner: imdb_owner
--

ALTER TABLE ONLY public.profession
    ADD CONSTRAINT profession_name_key UNIQUE (name);


--
-- Name: profession profession_pkey; Type: CONSTRAINT; Schema: public; Owner: imdb_owner
--

ALTER TABLE ONLY public.profession
    ADD CONSTRAINT profession_pkey PRIMARY KEY (profession_id);


--
-- Name: rating_audit rating_audit_pkey; Type: CONSTRAINT; Schema: public; Owner: imdb_owner
--

ALTER TABLE ONLY public.rating_audit
    ADD CONSTRAINT rating_audit_pkey PRIMARY KEY (rating_audit_id);


--
-- Name: rating rating_pkey; Type: CONSTRAINT; Schema: public; Owner: imdb_owner
--

ALTER TABLE ONLY public.rating
    ADD CONSTRAINT rating_pkey PRIMARY KEY (title_id);


--
-- Name: role_category role_category_name_key; Type: CONSTRAINT; Schema: public; Owner: imdb_owner
--

ALTER TABLE ONLY public.role_category
    ADD CONSTRAINT role_category_name_key UNIQUE (name);


--
-- Name: role_category role_category_pkey; Type: CONSTRAINT; Schema: public; Owner: imdb_owner
--

ALTER TABLE ONLY public.role_category
    ADD CONSTRAINT role_category_pkey PRIMARY KEY (role_category_id);


--
-- Name: title_genre title_genre_pkey; Type: CONSTRAINT; Schema: public; Owner: imdb_owner
--

ALTER TABLE ONLY public.title_genre
    ADD CONSTRAINT title_genre_pkey PRIMARY KEY (title_id, genre_id);


--
-- Name: title title_imdb_tconst_key; Type: CONSTRAINT; Schema: public; Owner: imdb_owner
--

ALTER TABLE ONLY public.title
    ADD CONSTRAINT title_imdb_tconst_key UNIQUE (imdb_tconst);


--
-- Name: title title_pkey; Type: CONSTRAINT; Schema: public; Owner: imdb_owner
--

ALTER TABLE ONLY public.title
    ADD CONSTRAINT title_pkey PRIMARY KEY (title_id);


--
-- Name: title_principal title_principal_pkey; Type: CONSTRAINT; Schema: public; Owner: imdb_owner
--

ALTER TABLE ONLY public.title_principal
    ADD CONSTRAINT title_principal_pkey PRIMARY KEY (title_id, ordering);


--
-- Name: idx_film_search_document; Type: INDEX; Schema: public; Owner: imdb_owner
--

CREATE INDEX idx_film_search_document ON public.film_search USING gin (document);


--
-- Name: idx_person_lower_primary_name; Type: INDEX; Schema: public; Owner: imdb_owner
--

CREATE INDEX idx_person_lower_primary_name ON public.person USING btree (lower(primary_name) text_pattern_ops);


--
-- Name: idx_person_profession_profession_id; Type: INDEX; Schema: public; Owner: imdb_owner
--

CREATE INDEX idx_person_profession_profession_id ON public.person_profession USING btree (profession_id);


--
-- Name: idx_title_genre_genre_id; Type: INDEX; Schema: public; Owner: imdb_owner
--

CREATE INDEX idx_title_genre_genre_id ON public.title_genre USING btree (genre_id);


--
-- Name: idx_title_lower_primary_title; Type: INDEX; Schema: public; Owner: imdb_owner
--

CREATE INDEX idx_title_lower_primary_title ON public.title USING btree (lower(primary_title) text_pattern_ops);


--
-- Name: idx_title_primary_title_trgm; Type: INDEX; Schema: public; Owner: imdb_owner
--

CREATE INDEX idx_title_primary_title_trgm ON public.title USING gin (primary_title public.gin_trgm_ops);


--
-- Name: idx_title_principal_person_id; Type: INDEX; Schema: public; Owner: imdb_owner
--

CREATE INDEX idx_title_principal_person_id ON public.title_principal USING btree (person_id);


--
-- Name: genre trg_genre_search; Type: TRIGGER; Schema: public; Owner: imdb_owner
--

CREATE TRIGGER trg_genre_search AFTER UPDATE OF name ON public.genre FOR EACH ROW WHEN ((old.name IS DISTINCT FROM new.name)) EXECUTE FUNCTION public.fn_search_sync_genre();


--
-- Name: person trg_person_search; Type: TRIGGER; Schema: public; Owner: imdb_owner
--

CREATE TRIGGER trg_person_search AFTER UPDATE OF primary_name ON public.person FOR EACH ROW WHEN ((old.primary_name IS DISTINCT FROM new.primary_name)) EXECUTE FUNCTION public.fn_search_sync_person();


--
-- Name: rating trg_rating_audit; Type: TRIGGER; Schema: public; Owner: imdb_owner
--

CREATE TRIGGER trg_rating_audit AFTER UPDATE ON public.rating FOR EACH ROW EXECUTE FUNCTION public.fn_rating_audit();


--
-- Name: rating trg_rating_votes_guard; Type: TRIGGER; Schema: public; Owner: imdb_owner
--

CREATE TRIGGER trg_rating_votes_guard BEFORE UPDATE ON public.rating FOR EACH ROW EXECUTE FUNCTION public.fn_rating_votes_guard();


--
-- Name: title_genre trg_title_genre_search; Type: TRIGGER; Schema: public; Owner: imdb_owner
--

CREATE TRIGGER trg_title_genre_search AFTER INSERT OR DELETE OR UPDATE ON public.title_genre FOR EACH ROW EXECUTE FUNCTION public.fn_search_sync_koppel();


--
-- Name: title_principal trg_title_principal_search; Type: TRIGGER; Schema: public; Owner: imdb_owner
--

CREATE TRIGGER trg_title_principal_search AFTER INSERT OR DELETE OR UPDATE ON public.title_principal FOR EACH ROW EXECUTE FUNCTION public.fn_search_sync_koppel();


--
-- Name: title trg_title_search_insert; Type: TRIGGER; Schema: public; Owner: imdb_owner
--

CREATE TRIGGER trg_title_search_insert AFTER INSERT ON public.title FOR EACH ROW EXECUTE FUNCTION public.fn_search_sync_title();


--
-- Name: title trg_title_search_update; Type: TRIGGER; Schema: public; Owner: imdb_owner
--

CREATE TRIGGER trg_title_search_update AFTER UPDATE OF primary_title, original_title ON public.title FOR EACH ROW WHEN (((old.primary_title IS DISTINCT FROM new.primary_title) OR (old.original_title IS DISTINCT FROM new.original_title))) EXECUTE FUNCTION public.fn_search_sync_title();


--
-- Name: title trg_title_tconst_lock; Type: TRIGGER; Schema: public; Owner: imdb_owner
--

CREATE TRIGGER trg_title_tconst_lock BEFORE UPDATE ON public.title FOR EACH ROW EXECUTE FUNCTION public.fn_title_tconst_lock();


--
-- Name: film_search film_search_title_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: imdb_owner
--

ALTER TABLE ONLY public.film_search
    ADD CONSTRAINT film_search_title_id_fkey FOREIGN KEY (title_id) REFERENCES public.title(title_id) ON DELETE CASCADE;


--
-- Name: person_profession person_profession_person_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: imdb_owner
--

ALTER TABLE ONLY public.person_profession
    ADD CONSTRAINT person_profession_person_id_fkey FOREIGN KEY (person_id) REFERENCES public.person(person_id);


--
-- Name: person_profession person_profession_profession_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: imdb_owner
--

ALTER TABLE ONLY public.person_profession
    ADD CONSTRAINT person_profession_profession_id_fkey FOREIGN KEY (profession_id) REFERENCES public.profession(profession_id);


--
-- Name: rating_audit rating_audit_title_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: imdb_owner
--

ALTER TABLE ONLY public.rating_audit
    ADD CONSTRAINT rating_audit_title_id_fkey FOREIGN KEY (title_id) REFERENCES public.title(title_id);


--
-- Name: rating rating_title_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: imdb_owner
--

ALTER TABLE ONLY public.rating
    ADD CONSTRAINT rating_title_id_fkey FOREIGN KEY (title_id) REFERENCES public.title(title_id);


--
-- Name: title_genre title_genre_genre_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: imdb_owner
--

ALTER TABLE ONLY public.title_genre
    ADD CONSTRAINT title_genre_genre_id_fkey FOREIGN KEY (genre_id) REFERENCES public.genre(genre_id);


--
-- Name: title_genre title_genre_title_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: imdb_owner
--

ALTER TABLE ONLY public.title_genre
    ADD CONSTRAINT title_genre_title_id_fkey FOREIGN KEY (title_id) REFERENCES public.title(title_id);


--
-- Name: title_principal title_principal_person_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: imdb_owner
--

ALTER TABLE ONLY public.title_principal
    ADD CONSTRAINT title_principal_person_id_fkey FOREIGN KEY (person_id) REFERENCES public.person(person_id);


--
-- Name: title_principal title_principal_role_category_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: imdb_owner
--

ALTER TABLE ONLY public.title_principal
    ADD CONSTRAINT title_principal_role_category_id_fkey FOREIGN KEY (role_category_id) REFERENCES public.role_category(role_category_id);


--
-- Name: title_principal title_principal_title_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: imdb_owner
--

ALTER TABLE ONLY public.title_principal
    ADD CONSTRAINT title_principal_title_id_fkey FOREIGN KEY (title_id) REFERENCES public.title(title_id);


--
-- Name: rating; Type: ROW SECURITY; Schema: public; Owner: imdb_owner
--

ALTER TABLE public.rating ENABLE ROW LEVEL SECURITY;

--
-- Name: rating rating_dba_alles; Type: POLICY; Schema: public; Owner: imdb_owner
--

CREATE POLICY rating_dba_alles ON public.rating TO dba USING (true) WITH CHECK (true);


--
-- Name: rating rating_editor_wijzigen; Type: POLICY; Schema: public; Owner: imdb_owner
--

CREATE POLICY rating_editor_wijzigen ON public.rating FOR UPDATE TO editor USING (true) WITH CHECK (true);


--
-- Name: rating rating_junior_recent; Type: POLICY; Schema: public; Owner: imdb_owner
--

CREATE POLICY rating_junior_recent ON public.rating FOR UPDATE TO junior_editor USING ((EXISTS ( SELECT 1
   FROM public.title t
  WHERE ((t.title_id = rating.title_id) AND ((t.start_year)::numeric >= (EXTRACT(year FROM CURRENT_DATE) - (1)::numeric)))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM public.title t
  WHERE ((t.title_id = rating.title_id) AND ((t.start_year)::numeric >= (EXTRACT(year FROM CURRENT_DATE) - (1)::numeric))))));


--
-- Name: rating rating_lezen; Type: POLICY; Schema: public; Owner: imdb_owner
--

CREATE POLICY rating_lezen ON public.rating FOR SELECT TO editor, junior_editor USING (true);


--
-- Name: SCHEMA public; Type: ACL; Schema: -; Owner: pg_database_owner
--

REVOKE USAGE ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO app_read;
GRANT USAGE ON SCHEMA public TO editor;
GRANT ALL ON SCHEMA public TO dba;
GRANT USAGE ON SCHEMA public TO junior_editor;


--
-- Name: FUNCTION fn_rating_audit(); Type: ACL; Schema: public; Owner: imdb_owner
--

REVOKE ALL ON FUNCTION public.fn_rating_audit() FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_rating_audit() TO dba;


--
-- Name: FUNCTION fn_rating_votes_guard(); Type: ACL; Schema: public; Owner: imdb_owner
--

REVOKE ALL ON FUNCTION public.fn_rating_votes_guard() FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_rating_votes_guard() TO dba;


--
-- Name: FUNCTION fn_search_sync_genre(); Type: ACL; Schema: public; Owner: imdb_owner
--

REVOKE ALL ON FUNCTION public.fn_search_sync_genre() FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_search_sync_genre() TO dba;


--
-- Name: FUNCTION fn_search_sync_koppel(); Type: ACL; Schema: public; Owner: imdb_owner
--

REVOKE ALL ON FUNCTION public.fn_search_sync_koppel() FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_search_sync_koppel() TO dba;


--
-- Name: FUNCTION fn_search_sync_person(); Type: ACL; Schema: public; Owner: imdb_owner
--

REVOKE ALL ON FUNCTION public.fn_search_sync_person() FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_search_sync_person() TO dba;


--
-- Name: FUNCTION fn_search_sync_title(); Type: ACL; Schema: public; Owner: imdb_owner
--

REVOKE ALL ON FUNCTION public.fn_search_sync_title() FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_search_sync_title() TO dba;


--
-- Name: FUNCTION fn_title_tconst_lock(); Type: ACL; Schema: public; Owner: imdb_owner
--

REVOKE ALL ON FUNCTION public.fn_title_tconst_lock() FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_title_tconst_lock() TO dba;


--
-- Name: FUNCTION rebuild_film_search(); Type: ACL; Schema: public; Owner: imdb_owner
--

REVOKE ALL ON FUNCTION public.rebuild_film_search() FROM PUBLIC;
GRANT ALL ON FUNCTION public.rebuild_film_search() TO dba;


--
-- Name: FUNCTION refresh_film_search(p_title_id integer); Type: ACL; Schema: public; Owner: imdb_owner
--

REVOKE ALL ON FUNCTION public.refresh_film_search(p_title_id integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.refresh_film_search(p_title_id integer) TO dba;


--
-- Name: FUNCTION search_films(zoekterm text, max_aantal integer); Type: ACL; Schema: public; Owner: imdb_owner
--

REVOKE ALL ON FUNCTION public.search_films(zoekterm text, max_aantal integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.search_films(zoekterm text, max_aantal integer) TO dba;
GRANT ALL ON FUNCTION public.search_films(zoekterm text, max_aantal integer) TO app_read;


--
-- Name: TABLE film_search; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT SELECT ON TABLE public.film_search TO editor;
GRANT ALL ON TABLE public.film_search TO dba;


--
-- Name: TABLE genre; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT SELECT ON TABLE public.genre TO editor;
GRANT ALL ON TABLE public.genre TO dba;


--
-- Name: SEQUENCE genre_genre_id_seq; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT ALL ON SEQUENCE public.genre_genre_id_seq TO dba;


--
-- Name: TABLE person; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT SELECT ON TABLE public.person TO editor;
GRANT ALL ON TABLE public.person TO dba;


--
-- Name: SEQUENCE person_person_id_seq; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT ALL ON SEQUENCE public.person_person_id_seq TO dba;


--
-- Name: TABLE person_profession; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT SELECT ON TABLE public.person_profession TO editor;
GRANT ALL ON TABLE public.person_profession TO dba;


--
-- Name: TABLE profession; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT SELECT ON TABLE public.profession TO editor;
GRANT ALL ON TABLE public.profession TO dba;


--
-- Name: SEQUENCE profession_profession_id_seq; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT ALL ON SEQUENCE public.profession_profession_id_seq TO dba;


--
-- Name: TABLE rating; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT SELECT ON TABLE public.rating TO editor;
GRANT ALL ON TABLE public.rating TO dba;
GRANT SELECT ON TABLE public.rating TO junior_editor;


--
-- Name: COLUMN rating.average_rating; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT UPDATE(average_rating) ON TABLE public.rating TO editor;
GRANT UPDATE(average_rating) ON TABLE public.rating TO junior_editor;


--
-- Name: COLUMN rating.num_votes; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT UPDATE(num_votes) ON TABLE public.rating TO editor;
GRANT UPDATE(num_votes) ON TABLE public.rating TO junior_editor;


--
-- Name: TABLE rating_audit; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT SELECT ON TABLE public.rating_audit TO editor;
GRANT ALL ON TABLE public.rating_audit TO dba;


--
-- Name: SEQUENCE rating_audit_rating_audit_id_seq; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT ALL ON SEQUENCE public.rating_audit_rating_audit_id_seq TO dba;


--
-- Name: TABLE role_category; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT SELECT ON TABLE public.role_category TO editor;
GRANT ALL ON TABLE public.role_category TO dba;


--
-- Name: SEQUENCE role_category_role_category_id_seq; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT ALL ON SEQUENCE public.role_category_role_category_id_seq TO dba;


--
-- Name: TABLE stg_name_basics; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT ALL ON TABLE public.stg_name_basics TO dba;


--
-- Name: TABLE stg_principals_subset; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT ALL ON TABLE public.stg_principals_subset TO dba;


--
-- Name: TABLE stg_title_basics; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT ALL ON TABLE public.stg_title_basics TO dba;


--
-- Name: TABLE stg_title_principals; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT ALL ON TABLE public.stg_title_principals TO dba;


--
-- Name: TABLE stg_title_ratings; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT ALL ON TABLE public.stg_title_ratings TO dba;


--
-- Name: TABLE stg_title_subset; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT ALL ON TABLE public.stg_title_subset TO dba;


--
-- Name: TABLE title; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT SELECT ON TABLE public.title TO editor;
GRANT ALL ON TABLE public.title TO dba;
GRANT SELECT ON TABLE public.title TO junior_editor;


--
-- Name: TABLE title_genre; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT SELECT ON TABLE public.title_genre TO editor;
GRANT ALL ON TABLE public.title_genre TO dba;


--
-- Name: TABLE title_principal; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT SELECT ON TABLE public.title_principal TO editor;
GRANT ALL ON TABLE public.title_principal TO dba;


--
-- Name: SEQUENCE title_title_id_seq; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT ALL ON SEQUENCE public.title_title_id_seq TO dba;


--
-- Name: TABLE v_film_detail; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT SELECT ON TABLE public.v_film_detail TO app_read;
GRANT SELECT ON TABLE public.v_film_detail TO editor;
GRANT ALL ON TABLE public.v_film_detail TO dba;


--
-- Name: TABLE v_film_search_bron; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT SELECT ON TABLE public.v_film_search_bron TO editor;
GRANT ALL ON TABLE public.v_film_search_bron TO dba;


--
-- Name: TABLE v_filmografie; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT SELECT ON TABLE public.v_filmografie TO app_read;
GRANT SELECT ON TABLE public.v_filmografie TO editor;
GRANT ALL ON TABLE public.v_filmografie TO dba;


--
-- Name: TABLE v_top_films_per_genre; Type: ACL; Schema: public; Owner: imdb_owner
--

GRANT SELECT ON TABLE public.v_top_films_per_genre TO app_read;
GRANT SELECT ON TABLE public.v_top_films_per_genre TO editor;
GRANT ALL ON TABLE public.v_top_films_per_genre TO dba;


--
-- Name: DEFAULT PRIVILEGES FOR SEQUENCES; Type: DEFAULT ACL; Schema: public; Owner: imdb_owner
--

ALTER DEFAULT PRIVILEGES FOR ROLE imdb_owner IN SCHEMA public GRANT ALL ON SEQUENCES TO dba;


--
-- Name: DEFAULT PRIVILEGES FOR FUNCTIONS; Type: DEFAULT ACL; Schema: public; Owner: imdb_owner
--

ALTER DEFAULT PRIVILEGES FOR ROLE imdb_owner IN SCHEMA public GRANT ALL ON FUNCTIONS TO dba;


--
-- Name: DEFAULT PRIVILEGES FOR TABLES; Type: DEFAULT ACL; Schema: public; Owner: imdb_owner
--

ALTER DEFAULT PRIVILEGES FOR ROLE imdb_owner IN SCHEMA public GRANT SELECT ON TABLES TO editor;
ALTER DEFAULT PRIVILEGES FOR ROLE imdb_owner IN SCHEMA public GRANT ALL ON TABLES TO dba;


--
-- Name: DEFAULT PRIVILEGES FOR FUNCTIONS; Type: DEFAULT ACL; Schema: -; Owner: imdb_owner
--

ALTER DEFAULT PRIVILEGES FOR ROLE imdb_owner REVOKE ALL ON FUNCTIONS FROM PUBLIC;


--
-- PostgreSQL database dump complete
--

\unrestrict sV8on6ckV004GfsRdKitnAcGM2lzdKgdZYhM7z12RqnIsSB1dtiLkdxBYfwFDgA

