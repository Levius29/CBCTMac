# Scene3D — renderer di riferimento v0.1

Prototipo non validato clinicamente. Solo locale, nessuna dipendenza remota.
Scene3D dipende esclusivamente da Core e framework Apple. Imaging carica una texture
Metal di sola visualizzazione, normalizzata in 0...1; i quattro angoli LPS fisici
e il passo in mm permettono la conversione sul GPU senza esportare indici DICOM
nel modello clinico. La quantizzazione Float16 non modifica i campioni originali.

## Rendering

1. Rasterizzazione delle mesh solide: colore, identificatore temporaneo e profondità
   Metal normalizzata del frammento più vicino.
2. Ray marching front-to-back, passo metà del passo minimo del volume. Il raggio
   termina alla profondità della mesh, con compositing del colore residuo.
   Opacità 1 rende opaco il primo campione sopra soglia; 0 rimuove il volume.
   Tra i due estremi l'opacità è parametrizzata per 10 mm di tessuto.
3. Picking: ID mesh se la sua trasmittanza supera 0,05, altrimenti primo campione
   osseo. La posizione letta dalla GPU viene riconvertita in LPS Double.
   La soglia di visibilità per picking è una decisione UI, non clinica.

Il taglio usa un semispazio LPS applicato sia a mesh sia a volume.
Le facce delle mesh tagliate non vengono chiuse. Le viste sono ortografiche.
La soglia normalizzata (default 0,65) è regolabile, non è una soglia HU né
una segmentazione anatomica validata. Colore arancione segnala geometrie da rifare;
la selezione gialla è un'evidenziazione temporanea.
Il cursore LPS appartiene al Workspace, non a una seconda copia di CaseStore:
MPR piane attraverso il cursore; sezioni trasversali tramite stazione più vicina
sull'arcata; panorex tramite proiezione sulla curva, senza profondità univoca.
Nessuna nuova mutazione clinica o modifica allo schema JSON.

## Collaudo su macOS

Dalla radice 3DMED-Next:

```sh
swift test --filter Scene3DTests
SCENE3D_BENCHMARK=1 swift test --filter Scene3DTests/testBenchmark512Cubed
```

Le prove di rendering usano un fantoccio di osso a lastra e mesh chiuse sintetiche.
Verificano ID, colore e coordinate di profondità per impianto davanti, dentro e
dietro, opacità 1/0/0,2, taglio, ordine fra mesh ed evidenziazione. Il benchmark
carica 512³ voxel, passo 0,3 mm (texture R16Float 256 MiB), disegna 512×512,
scarta tre frame di warm-up e stampa p50/p95 GPU e wall time su venti frame.
I tempi GPU non includono l'upload. Nessun dato di paziente.

## Stato e limiti

Codice salvato sul branch, non compilato né eseguito su macOS al momento del
commit. Non dichiarare verdi le prove o prestazioni raggiunte fino al collaudo.
La pipeline è sincrona (waitUntilCompleted), con upload iniziale sul thread UI:
baseline verificabile prima di ottimizzazioni asincrone, empty-space skipping
e qualità interattiva adattiva. Non sono ancora presenti contorni delle mesh
nelle MPR, identificazione anatomica automatica o verifica su hardware reale.
