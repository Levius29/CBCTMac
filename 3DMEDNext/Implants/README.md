# Implants — 3DMED Next (nucleo isolato, sperimentale)

> **Prototipo superato: non sviluppare qui.** Il pacchetto usato dall'app è
> [`3DMED-Next/Packages/Implants`](../../3DMED-Next/Packages/Implants) e il contratto è
> [`3DMED-Next/CONTRATTO.md`](../../3DMED-Next/CONTRATTO.md). Il testo che segue descrive lo stato
> iniziale di questo prototipo.

Il branch di partenza non contiene CONTRATTO.md, impianti_mua.json, Imaging o Scene3D Next.
Questo pacchetto non cambia il prodotto legacy e non dichiara di essere integrato.
Riferimento provvisorio: docs/architecture.md del legacy, Patient LPS in mm, Double.
Origine piattaforma, asse locale +z verso apice, rotazione in radianti attorno all'asse.
Il catalogo esterno non contiene SKU commerciali: in assenza del JSON originale, l'elenco
delle famiglie richieste è solo una lista di dati da acquisire, non un catalogo utilizzabile.
Ogni misura presente richiede provenienza testuale. Nessun fallback inventato.
La mesh è una semplificazione lineare fra diametri e quote documentati, non CAD del produttore.
64 lati (minimo 48), tappi piani, errore radiale dichiarato. Filetto non implementato.
La distanza triangolo-triangolo misura le mesh, non l'anatomia reale; per il nervo il chiamante
deve fornire una mesh chiusa, manifold, orientata e validata. Il controllo topologico e l'incertezza
anatomica non sono ancora implementati. Il contenimento viene segnalato separatamente dal
valore di distanza superficiale. Complessità quadratica nel caso peggiore; da profilare.
L'intersezione con piani restituisce segmenti, non un poligono ricucito.

Verifica da radice repo: cd 3DMEDNext/Implants && swift test
Test sintetici: orientamento, distanza fra superfici, contenimento, SKU, undo/redo.
Da eseguire: test Swift, CI, collegamento allo store condiviso, pannello SwiftUI, Scene3D Metal,
overlay sezioni, filetto illustrativo, test interattivi, convalida su fantocci e catalogo reale.
Non certificato per uso clinico, non usare per pianificare interventi su pazienti.
