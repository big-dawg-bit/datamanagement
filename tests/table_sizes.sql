-- =====================================================================
-- table_sizes.sql - grootte van elke tabel op schijf
--
-- pg_total_relation_size = tabel + indexen + TOAST (lange waarden)
-- pg_relation_size       = alleen de tabel zelf (de "heap")
-- pg_indexes_size        = alle indexen van de tabel (hier enkel PK/UNIQUE)
--
-- Uitvoeren: python tests/psql.py -f tests/table_sizes.sql
-- =====================================================================

\echo
\echo '== Doeltabellen =='
-- (aantallen rijen: zie tests/verify_import.sql)
SELECT c.relname                                         AS tabel,
       pg_size_pretty(pg_relation_size(c.oid))           AS tabel_zelf,
       pg_size_pretty(pg_indexes_size(c.oid))            AS indexen,
       pg_size_pretty(pg_total_relation_size(c.oid))     AS totaal,
       pg_total_relation_size(c.oid)                     AS totaal_bytes
FROM pg_class c
WHERE c.relkind = 'r'
  AND c.relnamespace = 'public'::regnamespace
  AND c.relname NOT LIKE 'stg\_%'
ORDER BY pg_total_relation_size(c.oid) DESC;

\echo
\echo '== Totaal doeltabellen en staging =='
SELECT CASE WHEN c.relname LIKE 'stg\_%' THEN 'staging' ELSE 'doeltabellen' END AS soort,
       pg_size_pretty(sum(pg_total_relation_size(c.oid)))  AS totaal
FROM pg_class c
WHERE c.relkind = 'r'
  AND c.relnamespace = 'public'::regnamespace
GROUP BY 1
ORDER BY 1;
