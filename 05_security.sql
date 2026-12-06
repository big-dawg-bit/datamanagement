-- =====================================================================
-- 05_security.sql  -  rechten op de objecten (kaart 9, deel 2)
--
-- Voorwaarde: 05_roles.sql heeft gedraaid (als postgres).
-- Uitvoeren als imdb_owner:  python tests/psql.py -1 -f 05_security.sql
--
-- imdb_owner is eigenaar van de databank, het schema public (via
-- pg_database_owner) en alle objecten. Een eigenaar mag de rechten op
-- zijn eigen objecten uitdelen; daar is geen superuser voor nodig.
--
-- Least privilege: elke rol krijgt alleen wat hij nodig heeft.
--   app_read  de website: alleen SELECT op de drie views van kaart 7
--   editor    leest alle doeltabellen, wijzigt alleen
--             rating.average_rating en rating.num_votes
--   dba       alle rechten op de objecten in deze databank
--
-- Mag opnieuw draaien: GRANT en REVOKE die al gebeurd zijn, doen niets.
-- Na een DROP (bv. opnieuw 01_schema.sql of DROP VIEW) zijn de rechten
-- op dat object weg: draai dit script dan opnieuw.
-- =====================================================================

-- GRANT ... ON DATABASE vraagt een letterlijke naam. Met \gset zet psql
-- de naam van de huidige databank in de variabele :db, zodat dit script
-- ook op imdb_test werkt.
SELECT current_database() AS db \gset


-- ---------------------------------------------------------------------
-- 1. PUBLIC: de standaardrechten van "iedereen" wegnemen
-- ---------------------------------------------------------------------
-- PUBLIC is geen echte rol maar "alle rollen, ook toekomstige". Standaard
-- geeft PostgreSQL PUBLIC:
--   op de databank:  CONNECT en TEMPORARY (tijdelijke tabellen maken)
--   op schema public: USAGE (objecten erin mogen opzoeken)
--   op functies:     EXECUTE
-- Na deze REVOKEs kan een nieuwe rol niets, tot hij expliciet rechten
-- krijgt. De eigenaar (imdb_owner) houdt alles: een eigenaar heeft
-- altijd alle rechten op zijn eigen objecten.
REVOKE ALL ON DATABASE :"db" FROM PUBLIC;
REVOKE ALL ON SCHEMA public FROM PUBLIC;

-- Onze triggerfuncties. Vooral belangrijk voor fn_rating_audit: die is
-- SECURITY DEFINER (04_triggers.sql). Wie EXECUTE heeft, mag hem als
-- trigger aan een eigen tabel hangen, en dan schrijft hij met de rechten
-- van imdb_owner naar rating_audit. Een trigger die afgaat, vraagt GEEN
-- EXECUTE-recht van wie de UPDATE doet: de audit blijft dus werken.
REVOKE EXECUTE ON FUNCTION fn_rating_audit(),
                           fn_rating_votes_guard(),
                           fn_title_tconst_lock()
FROM PUBLIC;


-- ---------------------------------------------------------------------
-- 2. app_read: alleen de views
-- ---------------------------------------------------------------------
-- CONNECT: mag verbinden met de databank.
-- USAGE op het schema: mag objecten in public bij naam aanspreken. Dat
-- geeft nog geen recht op de objecten zelf.
-- SELECT op de drie views, en op GEEN ENKELE tabel. Een view draait met
-- de rechten van zijn eigenaar (imdb_owner), dus app_read kan via de view
-- lezen wat hij rechtstreeks niet mag zien.
GRANT CONNECT ON DATABASE :"db" TO app_read;
GRANT USAGE ON SCHEMA public TO app_read;
GRANT SELECT ON v_top_films_per_genre, v_filmografie, v_film_detail TO app_read;


-- ---------------------------------------------------------------------
-- 3. editor: alle doeltabellen lezen, twee kolommen wijzigen
-- ---------------------------------------------------------------------
-- SELECT op de tien doeltabellen (ook rating_audit: de editor mag zien
-- wat er gewijzigd is) en op de views. NIET op de staging-tabellen: dat
-- is ruwe importdata, de editor heeft er niets aan.
GRANT CONNECT ON DATABASE :"db" TO editor;
GRANT USAGE ON SCHEMA public TO editor;
GRANT SELECT ON title, rating, rating_audit, genre, title_genre, person,
                profession, person_profession, role_category, title_principal
TO editor;
GRANT SELECT ON v_top_films_per_genre, v_filmografie, v_film_detail TO editor;

-- Kolomrecht: UPDATE alleen op deze twee kolommen van rating. Een UPDATE
-- die een andere kolom wijzigt (bv. title_id) geeft "permission denied".
-- Geen INSERT of DELETE: een editor past scores aan, hij maakt geen
-- ratings bij en gooit er geen weg.
-- Geen INSERT op rating_audit: de audittrigger is SECURITY DEFINER en
-- schrijft de auditrij met de rechten van imdb_owner.
GRANT UPDATE (average_rating, num_votes) ON rating TO editor;

-- De staging-tabellen expliciet afsluiten. Na een nieuwe 01_schema.sql
-- zou ALTER DEFAULT PRIVILEGES (sectie 5) editor SELECT geven op de
-- nieuwe staging-tabellen; dit zet dat terug.
REVOKE ALL ON stg_title_basics, stg_title_ratings, stg_name_basics,
              stg_title_principals, stg_title_subset, stg_principals_subset
FROM editor;


-- ---------------------------------------------------------------------
-- 4. dba: alle rechten in deze databank
-- ---------------------------------------------------------------------
-- ALL = elk recht dat bij dat soort object hoort:
--   databank: CONNECT, TEMPORARY, CREATE (schema's maken)
--   schema:   USAGE, CREATE (objecten maken)
--   tabellen en views: SELECT, INSERT, UPDATE, DELETE, TRUNCATE,
--                      REFERENCES, TRIGGER, MAINTAIN
--   sequences: USAGE, SELECT, UPDATE
--   functies:  EXECUTE
-- Wat dba NIET kan: DROP of ALTER van onze tabellen (dat mag alleen de
-- eigenaar) en niets buiten deze databank (rollen maken, databanken
-- maken). Schemawijzigingen gaan via de genummerde scripts als imdb_owner.
GRANT ALL ON DATABASE :"db" TO dba;
GRANT ALL ON SCHEMA public TO dba;
GRANT ALL ON ALL TABLES    IN SCHEMA public TO dba;
GRANT ALL ON ALL SEQUENCES IN SCHEMA public TO dba;
-- Functies: alleen onze eigen drie. NIET "ON ALL FUNCTIONS IN SCHEMA
-- public": daar staan ook de functies van pg_trgm (02_indexes.sql). Die
-- zijn eigendom van de superuser, dus imdb_owner kan er niets op geven
-- (een WARNING per functie). Ze houden hun standaard EXECUTE voor PUBLIC,
-- dus dba kan ze gewoon gebruiken.
GRANT ALL ON FUNCTION fn_rating_audit(),
                      fn_rating_votes_guard(),
                      fn_title_tconst_lock()
TO dba;


-- ---------------------------------------------------------------------
-- 5. ALTER DEFAULT PRIVILEGES: rechten voor objecten die later komen
-- ---------------------------------------------------------------------
-- GRANT ... ON ALL TABLES geldt alleen voor wat NU bestaat. ALTER DEFAULT
-- PRIVILEGES zegt: "als imdb_owner (wie dit uitvoert) later een object
-- maakt, geef dan automatisch deze rechten". Bv. de zoektabel van
-- kaart 10.
--
-- Bewust GEEN default voor app_read. ON TABLES geldt voor tabellen EN
-- views; PostgreSQL maakt daar geen onderscheid. Een default voor
-- app_read zou hem dus ook SELECT geven op elke nieuwe tabel, en dat is
-- precies wat hij niet mag. Een nieuwe view voor de applicatie krijgt
-- daarom een expliciete GRANT, in dit script.
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT ON TABLES    TO editor;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL    ON TABLES    TO dba;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL    ON SEQUENCES TO dba;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL    ON FUNCTIONS TO dba;

-- Nieuwe functies: niet meer standaard uitvoerbaar door PUBLIC.
-- Zonder IN SCHEMA: een default per schema kan alleen rechten TOEVOEGEN,
-- niet wegnemen. Een REVOKE van de standaard moet dus globaal.
ALTER DEFAULT PRIVILEGES REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
