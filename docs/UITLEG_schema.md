# UITLEG schema (kaart 3: 01_schema.sql)

Korte vragen en antwoorden over het schema: wat er gebouwd is, waarom, en welk alternatief is afgewezen.

## Wat staat er in 01_schema.sql?

Twee soorten tabellen:

1. **Staging-tabellen** (`stg_...`): de ruwe IMDb-bestanden, ongewijzigd. Vier tabellen voor de vier bestanden, plus twee tussentabellen die de importer vult (`stg_title_subset`, `stg_principals_subset`).
2. **Tien doeltabellen**: `title`, `rating`, `rating_audit`, `genre`, `title_genre`, `person`, `profession`, `person_profession`, `role_category`, `title_principal`.

Volgorde van uitvoeren op een lege databank: 01, dan de import, dan 02 t.e.m. 06.

## Waarom staging-tabellen?

Laden en opkuisen blijven gescheiden. Eerst komen de bestanden er ongewijzigd in, daarna maakt SQL er nette tabellen van. Gaat het opkuisen fout, dan hoeven we de bestanden niet opnieuw te laden.

*Afgewezen:* rechtstreeks vanuit Python in de doeltabellen schrijven. Dan zit het opkuisen verspreid in Python-code, en elke fout betekent: alles opnieuw inlezen.

## Waarom zijn de staging-tabellen UNLOGGED?

Voor een UNLOGGED tabel schrijft PostgreSQL geen WAL (het transactielogboek dat na een crash alles herstelt). Laden gaat daardoor veel sneller. Het nadeel: na een crash is de inhoud weg. Dat geeft niet, want staging is wegwerpdata die we altijd opnieuw uit de bestanden kunnen laden.

*Afgewezen:* gewone tabellen. Die zijn trager en de crashbeveiliging heeft voor wegwerpdata geen nut. De doeltabellen zijn wel gewone tabellen: die data moet een crash overleven.

## Waarom zijn alle staging-kolommen text?

Het laden mag nooit mislukken op een raar jaartal (`20x5`) of een kapot getal. Pas bij het normaliseren zetten we om naar `smallint`, `numeric` enzovoort, met een controle ervoor.

*Afgewezen:* meteen de echte types in staging. Dan stopt COPY bij de eerste vuile rij, en heb je niets geladen.

## Waarom heten de staging-kolommen anders dan in het bestand?

Ze zijn 1-op-1 (zelfde aantal, zelfde volgorde), maar in snake_case: `primaryTitle` wordt `primary_title`. PostgreSQL zet namen zonder aanhalingstekens om naar kleine letters; met camelCase zouden we overal `"primaryTitle"` moeten typen.

## Waarom een eigen integer-sleutel en niet de IMDb-code als primary key?

Een `integer` (4 bytes) is kleiner en sneller te vergelijken dan een tekst als `tt0111161`. Dat telt bij miljoenen rijen in `title_principal` en bij elke join. De IMDb-code blijft bewaard als `imdb_tconst` / `imdb_nconst` met een **UNIQUE**-constraint, zodat dezelfde film of persoon nooit twee keer kan voorkomen.

## Waarom expliciete sequences met OWNED BY in plaats van SERIAL?

Sequences zijn een van de concepten van het vak, dus ze moeten zichtbaar zijn. `SERIAL` doet achter de schermen precies hetzelfde in drie stappen:

```sql
CREATE SEQUENCE title_id_seq;                                    -- 1
CREATE TABLE title (title_id integer PRIMARY KEY
                    DEFAULT nextval('title_id_seq'), ...);       -- 2
ALTER SEQUENCE title_id_seq OWNED BY title.title_id;             -- 3
```

`OWNED BY` koppelt de sequence aan de kolom. Daardoor:
- verdwijnt de sequence mee als de tabel verdwijnt;
- zet `TRUNCATE ... RESTART IDENTITY` de sequence terug op 1 (de importer gebruikt dat).

*Afgewezen:* `SERIAL` (verbergt de sequence) en `GENERATED ... AS IDENTITY` (de moderne SQL-standaard, maar ook daar zie je de sequence niet staan).

Zes tabellen hebben een eigen sequence: `title`, `rating_audit`, `genre`, `person`, `profession`, `role_category`.

## Waarom heeft rating geen eigen sequence?

`rating` is 1-op-1 met `title`: een film heeft hoogstens een rating. De primary key `title_id` is daarom tegelijk de foreign key naar `title`. Een extra sleutel zou niets toevoegen.

*Afgewezen:* de rating-kolommen gewoon in `title` zetten. Dat kan ook, maar dan heeft de trigger van kaart 8 (die wijzigingen aan ratings logt in `rating_audit`) een veel bredere tabel te bewaken, en hebben films zonder stemmen lege kolommen.

## Waarom bestaat rating_audit al, terwijl ze leeg blijft?

Ze hoort bij de tien tabellen van het model. Een trigger vult ze in kaart 8: wie wijzigde welke rating, wanneer, van welke oude naar welke nieuwe waarde. `changed_by` en `changed_at` vullen zichzelf via `DEFAULT current_user` en `DEFAULT now()`.

## Waarom heeft title_principal als primary key (title_id, ordering)?

Een persoon kan twee keer in dezelfde film staan: als acteur en als regisseur, of in twee rollen. Met `(title_id, person_id)` als sleutel zou de tweede rij geweigerd worden. `ordering` is het volgnummer dat IMDb per film geeft en dat is wel uniek binnen een film.

De test bewijst het: in de mini-dataset staat `nm0000003` twee keer in `tt0000001`, en beide rijen worden geladen.

## Wat is het verschil tussen profession en role_category?

- **profession**: wat iemand **in het algemeen** doet (uit `name.basics`, bv. "actor, producer"). Veel-op-veel via `person_profession`.
- **role_category**: wat iemand **in een bepaalde film** deed (uit `title.principals`, bv. "director"). Hangt aan `title_principal`.

Iemand met als beroep "actor" kan in een bepaalde film toch als "producer" vermeld staan.

## Waarom genre en profession als aparte tabel en niet als tekst 'Drama,Comedy'?

Een kommalijst in een kolom breekt de eerste normaalvorm (een waarde per cel). Je kunt er geen foreign key op leggen, geen index op een enkel genre, en "alle dramafilms" wordt een `LIKE '%Drama%'` die ook "Docudrama" zou vinden. Met een koppeltabel is het een gewone join.

## Welke constraints zijn er, en waarom?

- **NOT NULL** op alles wat een film of persoon zinvol maakt: titel, IMDb-code, naam, jaar van de film.
- **UNIQUE** op de IMDb-codes en op de namen van genre, profession en role_category.
- **CHECK**:
  - `start_year BETWEEN 1870 AND 2100`: de oudste films zijn van rond 1870-1890;
  - `runtime_minutes > 0`: NULL mag (onbekend), 0 niet;
  - `average_rating BETWEEN 1 AND 10`: de schaal van IMDb;
  - `num_votes >= 0`;
  - `ordering > 0`;
  - `operation IN ('INSERT', 'UPDATE', 'DELETE')`.
- **Foreign keys** op elke verwijzing.

Geboorte- en sterfjaar mogen NULL zijn: IMDb kent ze vaak niet.

## Waarom geen extra indexen?

Kaart 6 vergelijkt zoekopdrachten met en zonder index. Daarvoor is eerst een meting zonder index nodig (de nulmeting). Er staan dus alleen de indexen die PostgreSQL automatisch maakt voor `PRIMARY KEY` en `UNIQUE`. Opmerking: een foreign key maakt in PostgreSQL **geen** index aan; dat is een van de dingen die kaart 6 zal tonen.

## Waarom begint het script met DROP TABLE IF EXISTS ... CASCADE?

Zo kan 01 opnieuw gedraaid worden zonder fout "relation already exists". `CASCADE` ruimt ook views op die van de tabellen afhangen. Het gevolg: **01 opnieuw draaien wist alle data**, en daarna moeten de import en 02 t.e.m. 06 opnieuw. Dat staat bovenaan het script.

*Afgewezen:* `CREATE TABLE IF NOT EXISTS`. Dat lijkt veiliger, maar een gewijzigde tabeldefinitie wordt dan stilletjes genegeerd: de oude tabel blijft staan.

## Waarom ENCODING 'UTF8' bij het aanmaken van de databank?

IMDb bevat namen en titels in alle schriften (Japans, Russisch, Arabisch...). De standaardcodering op Windows (WIN1252) kan die niet opslaan. Alle vier de bestanden zijn gecontroleerd: ze bevatten geen ongeldige UTF-8.
