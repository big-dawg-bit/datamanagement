# Data dictionary

Gemaakt uit de systeemcatalogus van de databank `imdb` met `tests/data_dictionary.sql`. De beschrijvingen komen uit `07_comments.sql`.

PK = primary key, FK = foreign key. Een tabel met een PK over twee kolommen toont PK bij beide.

## Doeltabellen

### genre

Lijst van genres, zoals Drama of Horror.

| Kolom | Type | Verplicht | Standaardwaarde | Sleutel | Beschrijving |
|---|---|---|---|---|---|
| genre_id | integer | ja | `identity (ALWAYS)` | PK | Eigen sleutel. PostgreSQL deelt het nummer zelf uit (identity-kolom). |
| name | text | ja |  | UNIQUE | Naam van het genre. Uniek. |

### person

Iemand die aan minstens een film uit de subset meewerkt.

| Kolom | Type | Verplicht | Standaardwaarde | Sleutel | Beschrijving |
|---|---|---|---|---|---|
| person_id | integer | ja | `identity (ALWAYS)` | PK | Eigen sleutel. PostgreSQL deelt het nummer zelf uit (identity-kolom). |
| imdb_nconst | text | ja |  | UNIQUE | IMDb-code van de persoon (nm...). Uniek. |
| primary_name | text | ja |  |  | Naam waaronder de persoon het best bekend is. |
| birth_year | smallint | nee |  |  | Geboortejaar. NULL = onbekend. |
| death_year | smallint | nee |  |  | Sterfjaar. NULL = onbekend of nog in leven. |

### person_profession

Koppeltabel: welke persoon heeft welk beroep (veel-op-veel).

| Kolom | Type | Verplicht | Standaardwaarde | Sleutel | Beschrijving |
|---|---|---|---|---|---|
| person_id | integer | ja |  | PK, FK naar person | De persoon. |
| profession_id | integer | ja |  | PK, FK naar profession | Het beroep. |

### profession

Lijst van beroepen: wat een persoon in het algemeen doet, los van een film.

| Kolom | Type | Verplicht | Standaardwaarde | Sleutel | Beschrijving |
|---|---|---|---|---|---|
| profession_id | integer | ja | `identity (ALWAYS)` | PK | Eigen sleutel. PostgreSQL deelt het nummer zelf uit (identity-kolom). |
| name | text | ja |  | UNIQUE | Naam van het beroep, zoals actor of producer. Uniek. |

### rating

IMDb-score van een film. Hoogstens een rij per film; een film die niet in het ratingbestand van IMDb staat, heeft geen rij.

| Kolom | Type | Verplicht | Standaardwaarde | Sleutel | Beschrijving |
|---|---|---|---|---|---|
| title_id | integer | ja |  | PK, FK naar title | De film. Primary key en tegelijk foreign key naar title. |
| average_rating | numeric(3,1) | ja |  |  | Gemiddelde score, van 1.0 tot 10.0. |
| num_votes | integer | ja |  |  | Aantal stemmen. Kan niet dalen (trigger trg_rating_votes_guard). |

### rating_audit

Logboek van wijzigingen aan rating. Gevuld door de trigger trg_rating_audit, nooit door de import.

| Kolom | Type | Verplicht | Standaardwaarde | Sleutel | Beschrijving |
|---|---|---|---|---|---|
| rating_audit_id | bigint | ja | `identity (ALWAYS)` | PK | Eigen sleutel. PostgreSQL deelt het nummer zelf uit (identity-kolom). |
| title_id | integer | ja |  | FK naar title | De film waarvan de score gewijzigd is. |
| operation | text | ja |  |  | Soort wijziging: INSERT, UPDATE of DELETE. De trigger logt alleen UPDATE. |
| old_average_rating | numeric(3,1) | nee |  |  | Score voor de wijziging. NULL bij INSERT. |
| new_average_rating | numeric(3,1) | nee |  |  | Score na de wijziging. NULL bij DELETE. |
| old_num_votes | integer | nee |  |  | Aantal stemmen voor de wijziging. |
| new_num_votes | integer | nee |  |  | Aantal stemmen na de wijziging. |
| changed_by | text | ja | `SESSION_USER` |  | Loginrol die de wijziging deed (session_user). |
| changed_at | timestamp with time zone | ja | `now()` |  | Tijdstip van de wijziging. |

### role_category

Lijst van rollen: wat een persoon in een bepaalde film doet.

| Kolom | Type | Verplicht | Standaardwaarde | Sleutel | Beschrijving |
|---|---|---|---|---|---|
| role_category_id | integer | ja | `identity (ALWAYS)` | PK | Eigen sleutel. PostgreSQL deelt het nummer zelf uit (identity-kolom). |
| name | text | ja |  | UNIQUE | Naam van de rol, zoals actor, actress of director. Uniek. |

### title

Een film. Alleen IMDb-titels van het type movie uit de gekozen subset.

| Kolom | Type | Verplicht | Standaardwaarde | Sleutel | Beschrijving |
|---|---|---|---|---|---|
| title_id | integer | ja | `identity (ALWAYS)` | PK | Eigen sleutel. PostgreSQL deelt het nummer zelf uit (identity-kolom). |
| imdb_tconst | text | ja |  | UNIQUE | IMDb-code van de film (tt...). Uniek en niet te wijzigen (trigger trg_title_tconst_lock). |
| primary_title | text | ja |  |  | Titel waaronder de film het best bekend is. |
| original_title | text | ja |  |  | Titel in de oorspronkelijke taal. Vaak gelijk aan primary_title. |
| is_adult | boolean | ja |  |  | true = film voor volwassenen volgens IMDb. |
| start_year | smallint | ja |  |  | Jaar van uitbrengen. Tussen 1870 en 2100. |
| runtime_minutes | integer | nee |  |  | Speelduur in minuten, groter dan 0. NULL = onbekend. |

### title_genre

Koppeltabel: welke film heeft welk genre (veel-op-veel).

| Kolom | Type | Verplicht | Standaardwaarde | Sleutel | Beschrijving |
|---|---|---|---|---|---|
| title_id | integer | ja |  | PK, FK naar title | De film. |
| genre_id | integer | ja |  | PK, FK naar genre | Het genre. |

### title_principal

Wie werkte mee aan welke film, in welke rol. Een persoon kan meer dan een keer in dezelfde film staan.

| Kolom | Type | Verplicht | Standaardwaarde | Sleutel | Beschrijving |
|---|---|---|---|---|---|
| title_id | integer | ja |  | PK, FK naar title | De film. Samen met ordering de primary key. |
| ordering | smallint | ja |  | PK | Volgnummer van IMDb binnen de film, vanaf 1. De belangrijkste namen staan eerst. |
| person_id | integer | ja |  | FK naar person | De persoon. |
| role_category_id | integer | ja |  | FK naar role_category | De rol van de persoon in deze film. |
| job | text | nee |  |  | Preciezere omschrijving van het werk, zoals screenplay. Vaak NULL. |
| characters | text | nee |  |  | Gespeelde personages, als ruwe IMDb-tekst, bv. ["Neo"]. NULL = niet ingevuld. |

## Zoektabel

### film_search

Platte zoektabel: een rij per film met titel, genres, regisseurs en acteurs als tekst. Afgeleid van de relationele tabellen en door triggers gelijk gehouden.

| Kolom | Type | Verplicht | Standaardwaarde | Sleutel | Beschrijving |
|---|---|---|---|---|---|
| title_id | integer | ja |  | PK, FK naar title | De film. Primary key en foreign key naar title met ON DELETE CASCADE. |
| primary_title | text | ja |  |  | Kopie van title.primary_title. |
| original_title | text | ja |  |  | Kopie van title.original_title. |
| genres | text | nee |  |  | Alle genres van de film in een tekst, alfabetisch. NULL = geen genres. |
| directors | text | nee |  |  | Alle regisseurs van de film in een tekst. NULL = geen regisseur bekend. |
| actors | text | nee |  |  | De eerste tien acteurs en actrices volgens ordering, in een tekst. NULL = geen acteurs bekend. |
| document | tsvector | nee | `berekend (GENERATED)` |  | Doorzoekbare vorm van de tekstkolommen (tsvector, configuratie simple). Door PostgreSQL zelf berekend; titels wegen het zwaarst, dan acteurs en regisseurs, dan genres. |

## Staging-tabellen

### stg_name_basics

Staging: name.basics.tsv.gz ongewijzigd, alle personen van IMDb.

| Kolom | Type | Verplicht | Standaardwaarde | Sleutel | Beschrijving |
|---|---|---|---|---|---|
| nconst | text | nee |  |  | IMDb-code van de persoon (nm...). |
| primary_name | text | nee |  |  | IMDb-kolom primaryName. |
| birth_year | text | nee |  |  | IMDb-kolom birthYear. |
| death_year | text | nee |  |  | IMDb-kolom deathYear. |
| primary_profession | text | nee |  |  | IMDb-kolom primaryProfession: beroepen, gescheiden door komma's. |
| known_for_titles | text | nee |  |  | IMDb-kolom knownForTitles. Niet overgenomen. |

### stg_principals_subset

Staging: de rijen van stg_title_principals die bij de gekozen films horen.

| Kolom | Type | Verplicht | Standaardwaarde | Sleutel | Beschrijving |
|---|---|---|---|---|---|
| tconst | text | nee |  |  | IMDb-code van de titel (tt...). |
| ordering | text | nee |  |  | Volgnummer binnen de titel. |
| nconst | text | nee |  |  | IMDb-code van de persoon (nm...). |
| category | text | nee |  |  | Rol in deze titel, zoals actor of director. |
| job | text | nee |  |  | Preciezere omschrijving van het werk. |
| characters | text | nee |  |  | Gespeelde personages, als tekst. |

### stg_title_basics

Staging: title.basics.tsv.gz ongewijzigd, alle titels van IMDb.

| Kolom | Type | Verplicht | Standaardwaarde | Sleutel | Beschrijving |
|---|---|---|---|---|---|
| tconst | text | nee |  |  | IMDb-code van de titel (tt...). |
| title_type | text | nee |  |  | IMDb-kolom titleType: soort titel, zoals movie, short of tvSeries. |
| primary_title | text | nee |  |  | IMDb-kolom primaryTitle. |
| original_title | text | nee |  |  | IMDb-kolom originalTitle. |
| is_adult | text | nee |  |  | IMDb-kolom isAdult: 0 of 1. |
| start_year | text | nee |  |  | IMDb-kolom startYear. |
| end_year | text | nee |  |  | IMDb-kolom endYear: alleen voor series. Niet overgenomen. |
| runtime_minutes | text | nee |  |  | IMDb-kolom runtimeMinutes. |
| genres | text | nee |  |  | Genres, gescheiden door komma's. |

### stg_title_principals

Staging: title.principals.tsv.gz ongewijzigd, voor alle titels van IMDb.

| Kolom | Type | Verplicht | Standaardwaarde | Sleutel | Beschrijving |
|---|---|---|---|---|---|
| tconst | text | nee |  |  | IMDb-code van de titel (tt...). |
| ordering | text | nee |  |  | Volgnummer binnen de titel. |
| nconst | text | nee |  |  | IMDb-code van de persoon (nm...). |
| category | text | nee |  |  | Rol in deze titel, zoals actor of director. |
| job | text | nee |  |  | Preciezere omschrijving van het werk. |
| characters | text | nee |  |  | Gespeelde personages, als tekst. |

### stg_title_ratings

Staging: title.ratings.tsv.gz ongewijzigd.

| Kolom | Type | Verplicht | Standaardwaarde | Sleutel | Beschrijving |
|---|---|---|---|---|---|
| tconst | text | nee |  |  | IMDb-code van de titel (tt...). |
| average_rating | text | nee |  |  | IMDb-kolom averageRating. |
| num_votes | text | nee |  |  | IMDb-kolom numVotes. |

### stg_title_subset

Staging: de gekozen films uit stg_title_basics (type movie, vanaf het gekozen jaar), elke tconst een keer.

| Kolom | Type | Verplicht | Standaardwaarde | Sleutel | Beschrijving |
|---|---|---|---|---|---|
| tconst | text | nee |  |  | IMDb-code van de titel (tt...). |
| title_type | text | nee |  |  | Soort titel. Hier altijd movie. |
| primary_title | text | nee |  |  | IMDb-kolom primaryTitle. |
| original_title | text | nee |  |  | IMDb-kolom originalTitle. |
| is_adult | text | nee |  |  | IMDb-kolom isAdult: 0 of 1. |
| start_year | text | nee |  |  | IMDb-kolom startYear. |
| end_year | text | nee |  |  | IMDb-kolom endYear. Niet overgenomen. |
| runtime_minutes | text | nee |  |  | IMDb-kolom runtimeMinutes. |
| genres | text | nee |  |  | Genres, gescheiden door komma's. |

## Views

| View | Beschrijving |
|---|---|
| v_film_detail | Een rij per film met score, genres en de belangrijkste acteurs. |
| v_film_search_bron | Berekent uit de relationele tabellen hoe de rij van een film in film_search moet zijn. |
| v_filmografie | Een rij per medewerking: persoon, film en rol. |
| v_top_films_per_genre | Rangschikking per genre volgens score, alleen films met minstens 25000 stemmen. |
