# Catalogo implantare v1

Fonte unica delle quote: `3DMED-Next/Dati/impianti_mua.json`. Il JSON bundled è la trascrizione per l'API v1; nessuna rete e nessuna modifica a Core o Case.

310 REF commerciali (228 righe sorgente, più 82 codici NeoPoros espliciti). Priorità MultiNeO CS, CHC, NiNA CS, CHC, altre linee Alpha-Bio e Neodent. Le chiavi SKU precedenti sono conservate. Le superfici preesistenti sono mantenute, NeoPoros esplicito, altre non dichiarate lasciate vuote.

A/B/C e D/H sono quote documentate, non CAD. Il nuovo campo opzionale connectionDetails separa i mm dai gradi, riporta fonte, posizioni dedotte e null non documentati. IH 90° è lo svaso, non un cono Morse. Nessuna deduzione di connessione da diametro/lunghezza.

Involucro nominale esistente abilitato solo per MultiNeO e MultiNeO NiNA (62 REF). Le altre linee sono consultabili, non inseribili: nessun modello stimato. Per DFI/SPIRAL alcune quote A superano il diametro nominale e il validatore attuale le rifiuta come involucro; A rimane disponibile in dimensions. Per estendere la geometria occorre concordare un addendum e verificare la forma, senza alterare il diametro nominale. Neodent non ha quote A/B documentate.

Test aggiornati in Tests/FoundationTests/ImplantCatalogTests.swift. Collaudo macOS non eseguito.
