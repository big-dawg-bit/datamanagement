-- =====================================================================
-- 05_roles.sql  -  de rollen en gebruikers (kaart 9, deel 1; junior_editor: kaart 9b)
--
-- UITVOEREN ALS postgres (superuser), NIET als imdb_owner:
--   psql -X -v ON_ERROR_STOP=1 -h localhost -p 5432 -U postgres -d imdb -f 05_roles.sql
--
-- Waarom apart en als postgres? Rollen bestaan niet per databank maar
-- voor de hele PostgreSQL-server (de "cluster"). Een rol aanmaken vraagt
-- daarom het recht CREATEROLE of superuser. imdb_owner krijgt dat bewust
-- NIET: de eigenaar van de data hoeft geen gebruikers te kunnen beheren
-- (least privilege). Daarna deelt 05_security.sql, als imdb_owner, de
-- rechten op de objecten uit.
--
-- Mag twee keer draaien: CREATE ROLE kent geen IF NOT EXISTS, dus een
-- DO-blok controleert eerst in pg_roles of de rol al bestaat. Een GRANT
-- die al bestaat, geeft alleen een NOTICE.
--
-- Wachtwoorden staan NIET in dit bestand. Zet ze daarna zelf, ook als
-- postgres (psql vraagt het wachtwoord twee keer, het komt niet in je
-- shell-geschiedenis):
--   psql -X -h localhost -U postgres -d imdb -c "\password app_user"
--   psql -X -h localhost -U postgres -d imdb -c "\password editor_user"
--   psql -X -h localhost -U postgres -d imdb -c "\password admin_user"
--   psql -X -h localhost -U postgres -d imdb -c "\password junior_user"
-- Zolang een gebruiker geen wachtwoord heeft, kan hij niet inloggen
-- (met scram-sha-256 in pg_hba.conf).
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1. Groepsrollen (NOLOGIN) en gebruikers (LOGIN)
-- ---------------------------------------------------------------------
-- Groepsrol: draagt de rechten, maar niemand logt ermee in.
-- Gebruiker: logt in, maar krijgt zelf geen rechten; hij erft ze van
-- de groepsrol waarvan hij lid is (INHERIT, de standaard).
-- Zo geef je rechten een keer aan de groep, en een nieuwe collega is
-- gewoon een nieuw lid.
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'app_read') THEN
        CREATE ROLE app_read NOLOGIN;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'editor') THEN
        CREATE ROLE editor NOLOGIN;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'dba') THEN
        CREATE ROLE dba NOLOGIN;
    END IF;
    -- kaart 9b: een editor die alleen recente films mag wijzigen
    -- (row-level security, zie 05b_rls.sql)
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'junior_editor') THEN
        CREATE ROLE junior_editor NOLOGIN;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'app_user') THEN
        CREATE ROLE app_user LOGIN INHERIT;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'editor_user') THEN
        CREATE ROLE editor_user LOGIN INHERIT;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'admin_user') THEN
        CREATE ROLE admin_user LOGIN INHERIT;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'junior_user') THEN
        CREATE ROLE junior_user LOGIN INHERIT;
    END IF;
END
$$;

-- Geen SUPERUSER, CREATEDB of CREATEROLE: dat is de standaard bij
-- CREATE ROLE. Ook admin_user is geen superuser: dba krijgt volle
-- rechten op DEZE databank, niet op de hele server.


-- ---------------------------------------------------------------------
-- 2. Lidmaatschappen: gebruiker -> groepsrol
-- ---------------------------------------------------------------------
GRANT app_read TO app_user;
GRANT editor   TO editor_user;
GRANT dba      TO admin_user;
GRANT junior_editor TO junior_user;


-- ---------------------------------------------------------------------
-- 3. imdb_owner mag de groepsrollen aannemen voor de tests
-- ---------------------------------------------------------------------
-- tests/security.sql draait als imdb_owner (via tests/psql.py, zonder
-- extra wachtwoorden) en doet SET ROLE app_read / editor / dba;
-- tests/rls.sql doet SET ROLE junior_editor.
-- Daarvoor moet imdb_owner lid zijn van die rollen:
--   SET TRUE      hij mag SET ROLE doen naar die rol;
--   INHERIT FALSE hij krijgt hun rechten NIET automatisch. Pas na
--                 SET ROLE heeft hij de rechten van die rol, en dan
--                 alleen die (en niet meer die van eigenaar).
-- Geen ADMIN OPTION: imdb_owner kan zelf niemand lid maken.
GRANT app_read, editor, dba, junior_editor TO imdb_owner WITH INHERIT FALSE, SET TRUE;
