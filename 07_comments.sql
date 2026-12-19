-- =====================================================================
-- 07_comments.sql  -  beschrijvingen in de databank zelf
--
-- COMMENT ON bewaart een beschrijving bij een tabel, kolom of view in de
-- systeemcatalogus (pg_description). psql toont ze met \d+ en \dt+, en
-- tests/data_dictionary.sql maakt er de data dictionary mee.
--
-- Een beschrijving hoort bij het object: na DROP TABLE is ze weg. Draai
-- dit script dus opnieuw na 01_schema.sql, 03_views.sql (bij DROP VIEW)
-- en 06_search.sql (dat film_search opnieuw aanmaakt).
--
-- Herhaalbaar: een nieuwe COMMENT ON overschrijft de vorige.
--
-- Uitvoeren als imdb_owner, na 06_search.sql:
--   python tests/psql.py -1 -f 07_comments.sql
-- =====================================================================


-- ---------------------------------------------------------------------
-- title
-- ---------------------------------------------------------------------
COMMENT ON TABLE title IS
    'Een film. Alleen IMDb-titels van het type movie uit de gekozen subset.';
COMMENT ON COLUMN title.title_id IS
    'Eigen sleutel. PostgreSQL deelt het nummer zelf uit (identity-kolom).';
COMMENT ON COLUMN title.imdb_tconst IS
    'IMDb-code van de film (tt...). Uniek en niet te wijzigen (trigger trg_title_tconst_lock).';
COMMENT ON COLUMN title.primary_title IS
    'Titel waaronder de film het best bekend is.';
COMMENT ON COLUMN title.original_title IS
    'Titel in de oorspronkelijke taal. Vaak gelijk aan primary_title.';
COMMENT ON COLUMN title.is_adult IS
    'true = film voor volwassenen volgens IMDb.';
COMMENT ON COLUMN title.start_year IS
    'Jaar van uitbrengen. Tussen 1870 en 2100.';
COMMENT ON COLUMN title.runtime_minutes IS
    'Speelduur in minuten, groter dan 0. NULL = onbekend.';


-- ---------------------------------------------------------------------
-- rating en rating_audit
-- ---------------------------------------------------------------------
COMMENT ON TABLE rating IS
    'IMDb-score van een film. Hoogstens een rij per film; een film die niet in het ratingbestand van IMDb staat, heeft geen rij.';
COMMENT ON COLUMN rating.title_id IS
    'De film. Primary key en tegelijk foreign key naar title.';
COMMENT ON COLUMN rating.average_rating IS
    'Gemiddelde score, van 1.0 tot 10.0.';
COMMENT ON COLUMN rating.num_votes IS
    'Aantal stemmen. Kan niet dalen (trigger trg_rating_votes_guard).';

COMMENT ON TABLE rating_audit IS
    'Logboek van wijzigingen aan rating. Gevuld door de trigger trg_rating_audit, nooit door de import.';
COMMENT ON COLUMN rating_audit.rating_audit_id IS
    'Eigen sleutel. PostgreSQL deelt het nummer zelf uit (identity-kolom).';
COMMENT ON COLUMN rating_audit.title_id IS
    'De film waarvan de score gewijzigd is.';
COMMENT ON COLUMN rating_audit.operation IS
    'Soort wijziging: INSERT, UPDATE of DELETE. De trigger logt alleen UPDATE.';
COMMENT ON COLUMN rating_audit.old_average_rating IS
    'Score voor de wijziging. NULL bij INSERT.';
COMMENT ON COLUMN rating_audit.new_average_rating IS
    'Score na de wijziging. NULL bij DELETE.';
COMMENT ON COLUMN rating_audit.old_num_votes IS
    'Aantal stemmen voor de wijziging.';
COMMENT ON COLUMN rating_audit.new_num_votes IS
    'Aantal stemmen na de wijziging.';
COMMENT ON COLUMN rating_audit.changed_by IS
    'Loginrol die de wijziging deed (session_user).';
COMMENT ON COLUMN rating_audit.changed_at IS
    'Tijdstip van de wijziging.';


-- ---------------------------------------------------------------------
-- genre en title_genre
-- ---------------------------------------------------------------------
COMMENT ON TABLE genre IS
    'Lijst van genres, zoals Drama of Horror.';
COMMENT ON COLUMN genre.genre_id IS
    'Eigen sleutel. PostgreSQL deelt het nummer zelf uit (identity-kolom).';
COMMENT ON COLUMN genre.name IS
    'Naam van het genre. Uniek.';

COMMENT ON TABLE title_genre IS
    'Koppeltabel: welke film heeft welk genre (veel-op-veel).';
COMMENT ON COLUMN title_genre.title_id IS
    'De film.';
COMMENT ON COLUMN title_genre.genre_id IS
    'Het genre.';


-- ---------------------------------------------------------------------
-- person, profession en person_profession
-- ---------------------------------------------------------------------
COMMENT ON TABLE person IS
    'Iemand die aan minstens een film uit de subset meewerkt.';
COMMENT ON COLUMN person.person_id IS
    'Eigen sleutel. PostgreSQL deelt het nummer zelf uit (identity-kolom).';
COMMENT ON COLUMN person.imdb_nconst IS
    'IMDb-code van de persoon (nm...). Uniek.';
COMMENT ON COLUMN person.primary_name IS
    'Naam waaronder de persoon het best bekend is.';
COMMENT ON COLUMN person.birth_year IS
    'Geboortejaar. NULL = onbekend.';
COMMENT ON COLUMN person.death_year IS
    'Sterfjaar. NULL = onbekend of nog in leven.';

COMMENT ON TABLE profession IS
    'Lijst van beroepen: wat een persoon in het algemeen doet, los van een film.';
COMMENT ON COLUMN profession.profession_id IS
    'Eigen sleutel. PostgreSQL deelt het nummer zelf uit (identity-kolom).';
COMMENT ON COLUMN profession.name IS
    'Naam van het beroep, zoals actor of producer. Uniek.';

COMMENT ON TABLE person_profession IS
    'Koppeltabel: welke persoon heeft welk beroep (veel-op-veel).';
COMMENT ON COLUMN person_profession.person_id IS
    'De persoon.';
COMMENT ON COLUMN person_profession.profession_id IS
    'Het beroep.';


-- ---------------------------------------------------------------------
-- role_category en title_principal
-- ---------------------------------------------------------------------
COMMENT ON TABLE role_category IS
    'Lijst van rollen: wat een persoon in een bepaalde film doet.';
COMMENT ON COLUMN role_category.role_category_id IS
    'Eigen sleutel. PostgreSQL deelt het nummer zelf uit (identity-kolom).';
COMMENT ON COLUMN role_category.name IS
    'Naam van de rol, zoals actor, actress of director. Uniek.';

COMMENT ON TABLE title_principal IS
    'Wie werkte mee aan welke film, in welke rol. Een persoon kan meer dan een keer in dezelfde film staan.';
COMMENT ON COLUMN title_principal.title_id IS
    'De film. Samen met ordering de primary key.';
COMMENT ON COLUMN title_principal.ordering IS
    'Volgnummer van IMDb binnen de film, vanaf 1. De belangrijkste namen staan eerst.';
COMMENT ON COLUMN title_principal.person_id IS
    'De persoon.';
COMMENT ON COLUMN title_principal.role_category_id IS
    'De rol van de persoon in deze film.';
COMMENT ON COLUMN title_principal.job IS
    'Preciezere omschrijving van het werk, zoals screenplay. Vaak NULL.';
COMMENT ON COLUMN title_principal.characters IS
    'Gespeelde personages, als ruwe IMDb-tekst, bv. ["Neo"]. NULL = niet ingevuld.';


-- ---------------------------------------------------------------------
-- film_search (de platte zoektabel)
-- ---------------------------------------------------------------------
COMMENT ON TABLE film_search IS
    'Platte zoektabel: een rij per film met titel, genres, regisseurs en acteurs als tekst. Afgeleid van de relationele tabellen en door triggers gelijk gehouden.';
COMMENT ON COLUMN film_search.title_id IS
    'De film. Primary key en foreign key naar title met ON DELETE CASCADE.';
COMMENT ON COLUMN film_search.primary_title IS
    'Kopie van title.primary_title.';
COMMENT ON COLUMN film_search.original_title IS
    'Kopie van title.original_title.';
COMMENT ON COLUMN film_search.genres IS
    'Alle genres van de film in een tekst, alfabetisch. NULL = geen genres.';
COMMENT ON COLUMN film_search.directors IS
    'Alle regisseurs van de film in een tekst. NULL = geen regisseur bekend.';
COMMENT ON COLUMN film_search.actors IS
    'De eerste tien acteurs en actrices volgens ordering, in een tekst. NULL = geen acteurs bekend.';
COMMENT ON COLUMN film_search.document IS
    'Doorzoekbare vorm van de tekstkolommen (tsvector, configuratie simple). Door PostgreSQL zelf berekend; titels wegen het zwaarst, dan acteurs en regisseurs, dan genres.';


-- ---------------------------------------------------------------------
-- views
-- ---------------------------------------------------------------------
COMMENT ON VIEW v_top_films_per_genre IS
    'Rangschikking per genre volgens score, alleen films met minstens 25000 stemmen.';
COMMENT ON VIEW v_filmografie IS
    'Een rij per medewerking: persoon, film en rol.';
COMMENT ON VIEW v_film_detail IS
    'Een rij per film met score, genres en de belangrijkste acteurs.';
COMMENT ON VIEW v_film_search_bron IS
    'Berekent uit de relationele tabellen hoe de rij van een film in film_search moet zijn.';


-- ---------------------------------------------------------------------
-- staging-tabellen (ruwe IMDb-bestanden, alle kolommen text)
-- ---------------------------------------------------------------------
-- In de IMDb-bestanden staat \N voor "geen waarde".
COMMENT ON TABLE stg_title_basics IS
    'Staging: title.basics.tsv.gz ongewijzigd, alle titels van IMDb.';
COMMENT ON COLUMN stg_title_basics.tconst IS
    'IMDb-code van de titel (tt...).';
COMMENT ON COLUMN stg_title_basics.title_type IS
    'IMDb-kolom titleType: soort titel, zoals movie, short of tvSeries.';
COMMENT ON COLUMN stg_title_basics.primary_title IS
    'IMDb-kolom primaryTitle.';
COMMENT ON COLUMN stg_title_basics.original_title IS
    'IMDb-kolom originalTitle.';
COMMENT ON COLUMN stg_title_basics.is_adult IS
    'IMDb-kolom isAdult: 0 of 1.';
COMMENT ON COLUMN stg_title_basics.start_year IS
    'IMDb-kolom startYear.';
COMMENT ON COLUMN stg_title_basics.end_year IS
    'IMDb-kolom endYear: alleen voor series. Niet overgenomen.';
COMMENT ON COLUMN stg_title_basics.runtime_minutes IS
    'IMDb-kolom runtimeMinutes.';
COMMENT ON COLUMN stg_title_basics.genres IS
    'Genres, gescheiden door komma''s.';

COMMENT ON TABLE stg_title_ratings IS
    'Staging: title.ratings.tsv.gz ongewijzigd.';
COMMENT ON COLUMN stg_title_ratings.tconst IS
    'IMDb-code van de titel (tt...).';
COMMENT ON COLUMN stg_title_ratings.average_rating IS
    'IMDb-kolom averageRating.';
COMMENT ON COLUMN stg_title_ratings.num_votes IS
    'IMDb-kolom numVotes.';

COMMENT ON TABLE stg_name_basics IS
    'Staging: name.basics.tsv.gz ongewijzigd, alle personen van IMDb.';
COMMENT ON COLUMN stg_name_basics.nconst IS
    'IMDb-code van de persoon (nm...).';
COMMENT ON COLUMN stg_name_basics.primary_name IS
    'IMDb-kolom primaryName.';
COMMENT ON COLUMN stg_name_basics.birth_year IS
    'IMDb-kolom birthYear.';
COMMENT ON COLUMN stg_name_basics.death_year IS
    'IMDb-kolom deathYear.';
COMMENT ON COLUMN stg_name_basics.primary_profession IS
    'IMDb-kolom primaryProfession: beroepen, gescheiden door komma''s.';
COMMENT ON COLUMN stg_name_basics.known_for_titles IS
    'IMDb-kolom knownForTitles. Niet overgenomen.';

COMMENT ON TABLE stg_title_principals IS
    'Staging: title.principals.tsv.gz ongewijzigd, voor alle titels van IMDb.';
COMMENT ON COLUMN stg_title_principals.tconst IS
    'IMDb-code van de titel (tt...).';
COMMENT ON COLUMN stg_title_principals.ordering IS
    'Volgnummer binnen de titel.';
COMMENT ON COLUMN stg_title_principals.nconst IS
    'IMDb-code van de persoon (nm...).';
COMMENT ON COLUMN stg_title_principals.category IS
    'Rol in deze titel, zoals actor of director.';
COMMENT ON COLUMN stg_title_principals.job IS
    'Preciezere omschrijving van het werk.';
COMMENT ON COLUMN stg_title_principals.characters IS
    'Gespeelde personages, als tekst.';

COMMENT ON TABLE stg_title_subset IS
    'Staging: de gekozen films uit stg_title_basics (type movie, vanaf het gekozen jaar), elke tconst een keer.';
COMMENT ON COLUMN stg_title_subset.tconst IS
    'IMDb-code van de titel (tt...).';
COMMENT ON COLUMN stg_title_subset.title_type IS
    'Soort titel. Hier altijd movie.';
COMMENT ON COLUMN stg_title_subset.primary_title IS
    'IMDb-kolom primaryTitle.';
COMMENT ON COLUMN stg_title_subset.original_title IS
    'IMDb-kolom originalTitle.';
COMMENT ON COLUMN stg_title_subset.is_adult IS
    'IMDb-kolom isAdult: 0 of 1.';
COMMENT ON COLUMN stg_title_subset.start_year IS
    'IMDb-kolom startYear.';
COMMENT ON COLUMN stg_title_subset.end_year IS
    'IMDb-kolom endYear. Niet overgenomen.';
COMMENT ON COLUMN stg_title_subset.runtime_minutes IS
    'IMDb-kolom runtimeMinutes.';
COMMENT ON COLUMN stg_title_subset.genres IS
    'Genres, gescheiden door komma''s.';

COMMENT ON TABLE stg_principals_subset IS
    'Staging: de rijen van stg_title_principals die bij de gekozen films horen.';
COMMENT ON COLUMN stg_principals_subset.tconst IS
    'IMDb-code van de titel (tt...).';
COMMENT ON COLUMN stg_principals_subset.ordering IS
    'Volgnummer binnen de titel.';
COMMENT ON COLUMN stg_principals_subset.nconst IS
    'IMDb-code van de persoon (nm...).';
COMMENT ON COLUMN stg_principals_subset.category IS
    'Rol in deze titel, zoals actor of director.';
COMMENT ON COLUMN stg_principals_subset.job IS
    'Preciezere omschrijving van het werk.';
COMMENT ON COLUMN stg_principals_subset.characters IS
    'Gespeelde personages, als tekst.';
