# Catalogo MUA locale

Fonte unica: `3DMED-Next/Dati/impianti_mua.json`. 80 REF commerciali, 66 selezionabili nel kernel di pianificazione; CS, CHC, IH e GM separati. Piattaforma, GH, lato lungo degli angolati e altezza totale solo se documentati. Le sei REF da 0.75 mm marcate 2027 (5707, 5607, 5727, 5627, 5717, 5617) restano nel catalogo ma escluse da selezione e ottimizzazione; nessuno sblocco automatico. Otto REF Neodent per soli zigomatici sono analogamente non selezionabili nel flusso attuale. Nessun serraggio emesso; la nota di discordanza CHC angolato 30/20 Ncm è conservata senza scelta.

Adapter: identità esplicita da SKU e connessione; nessuna deduzione da diametro. Indice esagonale dedotto, fase ipotetica; anteprima non misurabile. Nessun cambiamento Core/Case, nessun MUA persistito, nessuna geometria fabbricabile. La scheda MUA dell'app non è ancora collegata al kernel nel ramo di base; il presente intervento non riscrive il workspace.

Test aggiornati in CoreMUAAdapterTests.swift; collaudo macOS non eseguito.
