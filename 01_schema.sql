-- =====================================================================
-- 01_schema.sql  -  schema van de IMDb-filmdatabank
--
-- Bevat:
--   1. staging-tabellen: UNLOGGED, alleen text-kolommen, 1-op-1 met de
--      IMDb-bestanden (zelfde kolommen, zelfde volgorde)
--   2. de tien doeltabellen met expliciete sequences (OWNED BY),
--      primary keys, foreign keys, NOT NULL, UNIQUE en CHECK
--
-- Bewust GEEN extra indexen: alleen de indexen die PostgreSQL zelf
-- aanmaakt voor PRIMARY KEY en UNIQUE. Kaart 6 meet eerst zonder extra
-- indexen (nulmeting) en voegt ze daarna toe in 02_indexes.sql.
--
-- LET OP: dit script begint met DROP ... IF EXISTS. Opnieuw draaien wist
-- dus alle tabellen en hun data (door CASCADE ook views die erop steunen).
-- Daarna moeten de import en 02 t.e.m. 06 opnieuw.
--
-- Uitvoeren: python import_imdb.py --init   of   psql -1 -f 01_schema.sql
-- =====================================================================


-- ---------------------------------------------------------------------
-- 0. Opruimen (maakt het script herhaalbaar)
-- ---------------------------------------------------------------------
-- De sequences verdwijnen automatisch mee met hun tabel door OWNED BY.
-- film_search (06_search.sql) staat erbij: CASCADE op title zou alleen
-- haar foreign key weghalen en de tabel met oude data laten staan.
DROP TABLE IF EXISTS film_search, title_principal, role_category, person_profession,
                     profession, person, title_genre, genre, rating_audit,
                     rating, title CASCADE;

DROP TABLE IF EXISTS stg_title_basics, stg_title_ratings, stg_name_basics,
                     stg_title_principals, stg_title_subset,
                     stg_principals_subset CASCADE;


-- =====================================================================
-- 1. STAGING-TABELLEN
-- =====================================================================
-- UNLOGGED: PostgreSQL schrijft voor deze tabellen geen WAL (het
-- transactielogboek), dus laden gaat veel sneller. Nadeel: na een crash
-- is de inhoud weg. Geen probleem: staging is wegwerpdata die we altijd
-- opnieuw uit de bestanden kunnen laden.
--
-- Alles text: laden mag nooit mislukken op een raar jaartal of een kapot
-- getal. Opkuisen en omzetten naar echte types gebeurt pas bij het
-- normaliseren.
--
-- Kolomnamen: de IMDb-namen in snake_case (primaryTitle -> primary_title),
-- anders moeten we overal "aanhalingstekens" typen.

-- title.basics.tsv.gz
CREATE UNLOGGED TABLE stg_title_basics (
    tconst          text,
    title_type      text,
    primary_title   text,
    original_title  text,
    is_adult        text,
    start_year      text,
    end_year        text,
    runtime_minutes text,
    genres          text
);

-- title.ratings.tsv.gz
CREATE UNLOGGED TABLE stg_title_ratings (
    tconst         text,
    average_rating text,
    num_votes      text
);

-- name.basics.tsv.gz
CREATE UNLOGGED TABLE stg_name_basics (
    nconst             text,
    primary_name       text,
    birth_year         text,
    death_year         text,
    primary_profession text,
    known_for_titles   text
);

-- title.principals.tsv.gz
CREATE UNLOGGED TABLE stg_title_principals (
    tconst     text,
    ordering   text,
    nconst     text,
    category   text,
    job        text,
    characters text
);

-- Tussentabellen die de importer zelf vult (ook staging: UNLOGGED, text).
-- stg_title_subset: de gekozen films (titleType = 'movie' en
-- startYear >= --min-year), elke tconst maar een keer.
CREATE UNLOGGED TABLE stg_title_subset (LIKE stg_title_basics);

-- stg_principals_subset: alleen de rijen van title.principals die bij onze
-- films horen. title.principals is veruit het grootste bestand; zo moeten
-- de latere stappen niet telkens door alle rijen.
CREATE UNLOGGED TABLE stg_principals_subset (LIKE stg_title_principals);


-- =====================================================================
-- 2. DOELTABELLEN
-- =====================================================================
-- Elke tabel met een eigen sleutel krijgt een expliciete sequence:
--   1. CREATE SEQUENCE
--   2. kolom met DEFAULT nextval('...')
--   3. ALTER SEQUENCE ... OWNED BY tabel.kolom
-- Dat is precies wat SERIAL achter de schermen doet, maar zo is de
-- sequence zichtbaar. OWNED BY zorgt ervoor dat:
--   - de sequence mee verdwijnt als de tabel of kolom verdwijnt;
--   - TRUNCATE ... RESTART IDENTITY de sequence terug op 1 zet.
--
-- De IMDb-codes (tt..., nm...) bewaren we als imdb_tconst/imdb_nconst met
-- een UNIQUE-constraint: zo kan elke IMDb-code maar een keer voorkomen.


-- ---------------------------------------------------------------------
-- title: een film
-- ---------------------------------------------------------------------
CREATE SEQUENCE title_id_seq;

CREATE TABLE title (
    title_id        integer  PRIMARY KEY DEFAULT nextval('title_id_seq'),
    imdb_tconst     text     NOT NULL UNIQUE,
    primary_title   text     NOT NULL,
    original_title  text     NOT NULL,
    is_adult        boolean  NOT NULL,
    start_year      smallint NOT NULL CHECK (start_year BETWEEN 1870 AND 2100),
    runtime_minutes integer  CHECK (runtime_minutes > 0)   -- NULL = onbekend
);

ALTER SEQUENCE title_id_seq OWNED BY title.title_id;


-- ---------------------------------------------------------------------
-- rating: IMDb-score van een film (0 of 1 per film)
-- ---------------------------------------------------------------------
-- 1-op-1 met title: de primary key is tegelijk de foreign key, dus geen
-- eigen sequence nodig.
CREATE TABLE rating (
    title_id       integer      PRIMARY KEY REFERENCES title (title_id),
    average_rating numeric(3,1) NOT NULL CHECK (average_rating BETWEEN 1 AND 10),
    num_votes      integer      NOT NULL CHECK (num_votes >= 0)
);


-- ---------------------------------------------------------------------
-- rating_audit: logboek van wijzigingen aan rating
-- ---------------------------------------------------------------------
-- Blijft voorlopig leeg; een trigger vult deze tabel in kaart 8.
CREATE SEQUENCE rating_audit_id_seq;

CREATE TABLE rating_audit (
    rating_audit_id    bigint       PRIMARY KEY DEFAULT nextval('rating_audit_id_seq'),
    title_id           integer      NOT NULL REFERENCES title (title_id),
    operation          text         NOT NULL CHECK (operation IN ('INSERT', 'UPDATE', 'DELETE')),
    old_average_rating numeric(3,1),          -- NULL bij INSERT
    new_average_rating numeric(3,1),          -- NULL bij DELETE
    old_num_votes      integer,
    new_num_votes      integer,
    changed_by         text         NOT NULL DEFAULT session_user,  -- ingelogde gebruiker (kaart 9)
    changed_at         timestamptz  NOT NULL DEFAULT now()
);

ALTER SEQUENCE rating_audit_id_seq OWNED BY rating_audit.rating_audit_id;


-- ---------------------------------------------------------------------
-- genre + title_genre (veel-op-veel: een film heeft meerdere genres)
-- ---------------------------------------------------------------------
CREATE SEQUENCE genre_id_seq;

CREATE TABLE genre (
    genre_id integer PRIMARY KEY DEFAULT nextval('genre_id_seq'),
    name     text    NOT NULL UNIQUE
);

ALTER SEQUENCE genre_id_seq OWNED BY genre.genre_id;

CREATE TABLE title_genre (
    title_id integer NOT NULL REFERENCES title (title_id),
    genre_id integer NOT NULL REFERENCES genre (genre_id),
    PRIMARY KEY (title_id, genre_id)
);


-- ---------------------------------------------------------------------
-- person: iemand die in minstens een van onze films meewerkt
-- ---------------------------------------------------------------------
CREATE SEQUENCE person_id_seq;

CREATE TABLE person (
    person_id    integer  PRIMARY KEY DEFAULT nextval('person_id_seq'),
    imdb_nconst  text     NOT NULL UNIQUE,
    primary_name text     NOT NULL,
    birth_year   smallint,                    -- NULL = onbekend
    death_year   smallint                     -- NULL = onbekend of nog in leven
);

ALTER SEQUENCE person_id_seq OWNED BY person.person_id;


-- ---------------------------------------------------------------------
-- profession + person_profession: wat iemand IN HET ALGEMEEN doet
-- (veel-op-veel: iemand kan acteur en regisseur zijn)
-- ---------------------------------------------------------------------
CREATE SEQUENCE profession_id_seq;

CREATE TABLE profession (
    profession_id integer PRIMARY KEY DEFAULT nextval('profession_id_seq'),
    name          text    NOT NULL UNIQUE
);

ALTER SEQUENCE profession_id_seq OWNED BY profession.profession_id;

CREATE TABLE person_profession (
    person_id     integer NOT NULL REFERENCES person (person_id),
    profession_id integer NOT NULL REFERENCES profession (profession_id),
    PRIMARY KEY (person_id, profession_id)
);


-- ---------------------------------------------------------------------
-- role_category: de rol van iemand IN EEN BEPAALDE FILM
-- (actor, director, writer, ...)
-- ---------------------------------------------------------------------
CREATE SEQUENCE role_category_id_seq;

CREATE TABLE role_category (
    role_category_id integer PRIMARY KEY DEFAULT nextval('role_category_id_seq'),
    name             text    NOT NULL UNIQUE
);

ALTER SEQUENCE role_category_id_seq OWNED BY role_category.role_category_id;


-- ---------------------------------------------------------------------
-- title_principal: wie werkte mee aan welke film, in welke rol
-- ---------------------------------------------------------------------
-- Primary key (title_id, ordering) en NIET (title_id, person_id): een
-- persoon kan twee keer in dezelfde film staan (bv. als acteur en als
-- regisseur, of in twee rollen). ordering is IMDb's volgnummer binnen
-- de film en is wel uniek per film.
CREATE TABLE title_principal (
    title_id         integer  NOT NULL REFERENCES title (title_id),
    ordering         smallint NOT NULL CHECK (ordering > 0),
    person_id        integer  NOT NULL REFERENCES person (person_id),
    role_category_id integer  NOT NULL REFERENCES role_category (role_category_id),
    job              text,                    -- bv. 'screenplay', vaak NULL
    characters       text,                    -- ruwe IMDb-tekst, bv. ["Neo"]
    PRIMARY KEY (title_id, ordering)
);
