# Pushdown van een WHERE in een view (kaart 7)

Script: `tests/views_pushdown.sql`, 3 runs na `ANALYZE`. De ruwe uitvoer staat in `run_1.txt`, `run_2.txt` en `run_3.txt`. PostgreSQL 17.12, databank `imdb` (391.307 films).

## Uitvoeringstijd (Execution Time)

| Query | Run 1 | Run 2 | Run 3 | Mediaan |
|---|---:|---:|---:|---:|
| P1 `v_film_detail WHERE imdb_tconst = 'tt1375666'` | 0,504 ms | 0,364 ms | 0,402 ms | **0,402 ms** |
| P2 dezelfde vraag, eerst de hele view (MATERIALIZED CTE) | 14.589,245 ms | 15.682,464 ms | 16.758,920 ms | **15.682,464 ms** |
| P3 `v_top_films_per_genre WHERE genre = 'Horror' AND rang <= 10` | 63,847 ms | 79,328 ms | 161,945 ms | **79,328 ms** |

## Bewijs in het plan (regels uit run_2.txt)

**P1: de filter zit onderaan, in de Index Scan op de tabel `title`.**

```
->  Index Scan using title_imdb_tconst_key on title t  (... rows=1 loops=1)
      Index Cond: (imdb_tconst = 'tt1375666'::text)
```

De WHERE stond op de view, maar in het plan staat hij als `Index Cond` op de tabel `title`. PostgreSQL leest dus een film uit de unieke index. De subqueries voor genres en cast (SubPlan 1 en 2) draaien een keer (`loops=1`).

**P2: zonder pushdown wordt eerst de hele view berekend.**

```
CTE Scan on hele_view  (... rows=1 loops=1)
  Filter: (imdb_tconst = 'tt1375666'::text)
  Rows Removed by Filter: 391306
  ->  Hash Left Join  (... rows=391307 loops=1)
        ->  Seq Scan on title t  (... rows=391307 loops=1)
        SubPlan 1 ... (loops=391307)
        SubPlan 2 ... (loops=391307)
```

Alle 391.307 films worden gelezen en voor elke film draaien beide subqueries. Pas daarna gooit de filter er 391.306 weg. Dat is ongeveer 39.000 keer trager dan P1 (15.682 ms tegenover 0,402 ms).

**P3: de filter op genre gaat onder de window function door.**

```
->  WindowAgg  (... rows=10 loops=1)
      Run Condition: (rank() OVER (?) <= 10)
      ...
         ->  Seq Scan on genre g
               Filter: (name = 'Horror'::text)
```

`genre` is de `PARTITION BY`-kolom van de view. Een filter daarop verandert de rang binnen Horror niet, dus PostgreSQL mag hem eerst toepassen. Hij rangschikt alleen de Horror-films en niet alle 27 genres. `rang <= 10` kan niet naar onder: de rang bestaat pas na de window function. PostgreSQL 17 maakt er wel een `Run Condition` van: de WindowAgg stopt zodra rang 10 voorbij is.
