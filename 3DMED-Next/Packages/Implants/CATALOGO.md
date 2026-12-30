# Catalogo implantare v1

Fonte unica delle quote: `3DMED-Next/Dati/impianti_mua.json`. Il JSON bundled è la trascrizione per l'API v1; nessuna rete e nessuna modifica a Core o Case.

310 REF commerciali (228 righe sorgente, più 82 codici NeoPoros espliciti). Priorità MultiNeO CS, CHC, NiNA CS, CHC, altre linee Alpha-Bio e Neodent. Le chiavi SKU precedenti sono conservate. Le superfici preesistenti sono mantenute, NeoPoros esplicito, altre non dichiarate lasciate vuote.

A/B/C e D/H sono quote documentate, non CAD. Il nuovo campo opzionale connectionDetails separa i mm dai gradi, riporta fonte, posizioni dedotte e null non documentati. IH 90° è lo svaso, non un cono Morse. Nessuna deduzione di connessione da diametro/lunghezza.

Involucro nominale esistente abilitato solo per MultiNeO e MultiNeO NiNA (62 REF). Le altre linee sono consultabili, non inseribili: nessun modello stimato. Per DFI/SPIRAL alcune quote A superano il diametro nominale e il validatore attuale le rifiuta come involucro; A rimane disponibile in dimensions. Per estendere la geometria occorre concordare un addendum e verificare la forma, senza alterare il diametro nominale. Neodent non ha quote A/B documentate.

## Versione dei dati e verifica

Fonti consultate il 30/12/2026: Alpha-Bio Tec Product Catalog 995-0119 R20/07.2026; Neodent Product Catalog 2026 (CALIT.2040); Neodent GM Surgical Manual 10135.

Confronto col PDF ufficiale: 143/143 REF Alpha-Bio per lunghezza e quote A, B, C, D (H: vedi sotto); tutti i codici Neodent presenti nel catalogo; lunghezza e coppia Acqua/NeoPoros ricontrollate su 38 delle 85 righe Neodent (le altre non leggibili in automatico).

Discordanze del produttore, da non risolvere a mano: esagono IH 2,45 mm nel disegno e 2,5 mm nelle tabelle d'ordine (conservato 2,45).

«Ø 3.7N» (ICE, REF 1000, 1001, 1003) è registrato come 3,7 mm, con la denominazione in geometryNote.

## Limiti

Neodent, DFI, SPIRAL, ICE e NICE non sono inseribili: manca l'involucro. Di conseguenza i MUA Neodent non hanno un impianto su cui montarsi nell'app.

Test: Tests/FoundationTests/ImplantCatalogTests.swift e CatalogIntegrityTests.swift (confronto riga per riga con la fonte). Collaudo macOS non eseguito.
