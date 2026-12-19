-- =====================================================================
-- index_sizes.sql - hoe groot is elke index op schijf?
--
-- Toont alle indexen van de tabellen waar 02_indexes.sql indexen op zet, met de
-- grootte van de tabel zelf ernaast ter vergelijking.
--   pg_relation_size(index) = grootte van de index op schijf
--   pg_relation_size(tabel) = grootte van de tabel zelf (de "heap")
-- "extra" = aangemaakt door 02_indexes.sql; "PK/UNIQUE" = bestond al.
--
-- Uitvoeren: python tests/psql.py -f tests/index_sizes.sql
-- =====================================================================

\echo
\echo '== Indexen per tabel =='
SELECT t.relname                                   AS tabel,
       i.relname                                   AS index,
       am.amname                                   AS soort,
       CASE WHEN x.indisprimary OR x.indisunique
            THEN 'PK/UNIQUE' ELSE 'extra' END       AS herkomst,
       pg_size_pretty(pg_relation_size(i.oid))     AS grootte_index,
       pg_size_pretty(pg_relation_size(t.oid))     AS grootte_tabel,
       round(100.0 * pg_relation_size(i.oid)
             / pg_relation_size(t.oid))            AS pct_van_tabel
FROM pg_index x
JOIN pg_class i  ON i.oid = x.indexrelid
JOIN pg_class t  ON t.oid = x.indrelid
JOIN pg_am am    ON am.oid = i.relam
WHERE t.relname IN ('title', 'person', 'title_principal', 'title_genre', 'person_profession')
ORDER BY t.relname, herkomst, i.relname;

\echo
\echo '== Totaal van de extra indexen =='
SELECT count(*)                                         AS aantal,
       pg_size_pretty(sum(pg_relation_size(x.indexrelid))) AS totaal
FROM pg_index x
JOIN pg_class t ON t.oid = x.indrelid
WHERE t.relname IN ('title', 'person', 'title_principal', 'title_genre', 'person_profession')
  AND NOT (x.indisprimary OR x.indisunique);
