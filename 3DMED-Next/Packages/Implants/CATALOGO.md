# Catalogo implantare — sorgente unica

Fonte delle quote: `3DMED-Next/Dati/impianti_mua.json`. Le risorse SwiftPM sono generate da `node Scripts/generate-catalogs.mjs` dalla radice Next; `--check` verifica la corrispondenza. Node è solo uno strumento di sviluppo, non una dipendenza del bundle.

307 REF numeriche: MultiNeO CS/CHC prioritari, NiNA, altre linee Alpha-Bio, Neodent (codici Acqua/NeoPoros distinti quando espliciti). Tre REF ICE 1000/1001/1003 riportano l'etichetta non numerica "3.7N": conservate nei dati e nelle voci non risolte, non selezionabili. Nessuna conversione arbitraria.

140 REF possiedono A/B documentati; l'involucro nominale usa quelle quote e lunghezza nominale, non CAD né profilo reale del filetto/punta. Alcune quote coronali dichiarate superano il diametro nominale: non vengono limitate artificialmente. Neodent senza A/B non genera mesh. Le misure di connessione provengono esclusivamente da connessioni nel file sorgente; null non diventa zero, l'angolo IH è quello dello svaso, l'indicizzazione è dichiarata dedotta. Nessuna intercambiabilità CS/CHC.

Il catalogo è consultabile offline; modifiche cliniche eventuali devono passare da CaseStore. Prototipo non validato clinicamente. Test Swift da eseguire sul checkout.
