-- =====================================================================
-- data_dictionary.sql  -  maakt docs/data_dictionary.md uit de catalogus
--
-- Niets is met de hand getypt: elke regel komt uit de databank zelf.
--   information_schema.columns  kolomnaam, volgorde, NULL toegelaten,
--                               standaardwaarde, identity-kolom,
--                               gegenereerde kolom
--   pg_catalog                  het precieze type (format_type), de
--                               beschrijvingen van 07_comments.sql
--                               (obj_description, col_description) en de
--                               sleutels (pg_constraint)
--
-- De query geeft een kolom met regels Markdown terug. psql schrijft die
-- zonder kader of koptekst naar het bestand:
--   python tests/psql.py -f tests/data_dictionary.sql -o docs/data_dictionary.md
-- =====================================================================

\encoding UTF8
\pset format unaligned
\pset tuples_only on

WITH tabellen AS (
    -- Alle gewone tabellen in het schema public. Volgorde in het document:
    -- eerst de doeltabellen, dan de zoektabel, dan staging.
    SELECT c.oid,
           c.relname AS tabel,
           CASE WHEN c.relname LIKE 'stg\_%'     THEN 3
                WHEN c.relname = 'film_search'   THEN 2
                ELSE 1 END AS groep,
           obj_description(c.oid, 'pg_class') AS beschrijving
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relkind = 'r'
),
sleutels AS (
    -- Per kolom: zit ze in een primary key, foreign key of UNIQUE?
    SELECT con.conrelid,
           a.attname AS kolom,
           string_agg(CASE con.contype
                          WHEN 'p' THEN 'PK'
                          WHEN 'f' THEN 'FK naar ' || con.confrelid::regclass
                          WHEN 'u' THEN 'UNIQUE'
                      END, ', ' ORDER BY con.contype DESC) AS sleutel
    FROM pg_constraint con
    JOIN pg_attribute a ON a.attrelid = con.conrelid
                       AND a.attnum = ANY (con.conkey)
    WHERE con.contype IN ('p', 'f', 'u')
    GROUP BY con.conrelid, a.attname
),
kolommen AS (
    SELECT t.oid, t.tabel, t.groep,
           k.ordinal_position AS positie,
           k.column_name      AS kolom,
           format_type(a.atttypid, a.atttypmod) AS type,
           k.is_nullable = 'NO' AS verplicht,
           CASE WHEN k.is_identity = 'YES'     THEN 'identity (' || k.identity_generation || ')'
                WHEN k.is_generated = 'ALWAYS' THEN 'berekend (GENERATED)'
                ELSE k.column_default END AS standaard,
           s.sleutel,
           col_description(t.oid, k.ordinal_position) AS beschrijving
    FROM tabellen t
    JOIN information_schema.columns k ON k.table_schema = 'public'
                                     AND k.table_name = t.tabel
    JOIN pg_attribute a ON a.attrelid = t.oid
                       AND a.attname = k.column_name
    LEFT JOIN sleutels s ON s.conrelid = t.oid
                        AND s.kolom = k.column_name
),
regels AS (
    -- Kop van het document.
    SELECT 0 AS groep, '' AS tabel, 0 AS deel, 0 AS positie,
           '# Data dictionary' || E'\n\n'
           || 'Gemaakt uit de systeemcatalogus van de databank `' || current_database()
           || '` met `tests/data_dictionary.sql`. De beschrijvingen komen uit `07_comments.sql`.'
           || E'\n\n' || 'PK = primary key, FK = foreign key. Een tabel met een PK over twee kolommen '
           || 'toont PK bij beide.' AS regel
    UNION ALL
    -- Tussentitel per groep.
    SELECT g.groep, '', 0, 0,
           E'\n## ' || g.titel
    FROM (VALUES (1, 'Doeltabellen'), (2, 'Zoektabel'), (3, 'Staging-tabellen')) AS g (groep, titel)
    UNION ALL
    -- Per tabel: naam, beschrijving en de kop van de kolommentabel.
    SELECT groep, tabel, 1, 0,
           E'\n### ' || tabel || E'\n\n' || coalesce(beschrijving, '(geen beschrijving)') || E'\n\n'
           || '| Kolom | Type | Verplicht | Standaardwaarde | Sleutel | Beschrijving |' || E'\n'
           || '|---|---|---|---|---|---|'
    FROM tabellen
    UNION ALL
    -- Per kolom een rij.
    SELECT groep, tabel, 2, positie,
           '| ' || kolom
           || ' | ' || type
           || ' | ' || CASE WHEN verplicht THEN 'ja' ELSE 'nee' END
           || ' | ' || coalesce('`' || standaard || '`', '')
           || ' | ' || coalesce(sleutel, '')
           || ' | ' || coalesce(beschrijving, '(geen beschrijving)') || ' |'
    FROM kolommen
    UNION ALL
    -- De views, met hun beschrijving.
    SELECT 4, '', 0, 0,
           E'\n## Views\n\n| View | Beschrijving |\n|---|---|'
    UNION ALL
    SELECT 4, c.relname, 1, 0,
           '| ' || c.relname || ' | ' || coalesce(obj_description(c.oid, 'pg_class'), '(geen beschrijving)') || ' |'
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relkind = 'v'
)
SELECT regel
FROM regels
ORDER BY groep, tabel, deel, positie;
