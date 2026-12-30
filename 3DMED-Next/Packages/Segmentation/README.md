# Segmentation — prototipo isolato

Non destinato all'uso clinico. Non ancora collegato alla scheda Denti.
Il risultato di DentalSegmentator è una proposta da verificare sulle immagini originali,
mai una certificazione anatomica. Un canale assente o interrotto nella proposta
non equivale all'assenza del canale anatomico.

## Confine e utilizzo

Il pacchetto Swift dipende solo da Core. Il worker Python è un adattatore
sperimentale opzionale, non una dipendenza SwiftPM, non incluso nel bundle e
non installato automaticamente. Per integrarlo nel prodotto occorre approvare
esplicitamente nel contratto il runtime esterno offline e la gestione delle
maschere temporanee del modello. Non modifica Imaging, Core o lo schema 1.

1. L'orchestratore dovrà ottenere da Imaging un NIfTI 3D locale .nii.gz,
   con intensità del volume, unità mm, affine NIfTI RAS corretto e geometria
   originale; nessun export DICOM/NIfTI è inventato da Segmentation.
2. Creare DentalSegmentationEngine con URL locali di un interprete Python
   fidato, Worker/dental_worker.py, cartella del modello estratto (quella che
   contiene dataset.json, plans.json e fold_0) e una cartella di lavoro locale
   privata, non sincronizzata. Non passare immagini cliniche a script o pesi
   di provenienza ignota: i checkpoint PyTorch possono eseguire codice.
3. Chiamare segment(input:caseID:volume:progress:) da un Task conservato
   dall'orchestratore. L'inferenza e la conversione sono eseguite fuori
   dal main actor; il callback riporta fasi effettive, non percentuali
   artificiali. Per la cancellazione chiamare task.cancel(). Gli aggiornamenti
   UI vanno riportati sul main actor. I file intermedi non vengono pubblicati;
   fallimenti e annullamenti eliminano la cartella del job.
4. DentalProposal.surfaces distingue cinque classi, comprese quelle mancanti
   (mesh nil). preview() fornisce geometrie temporanee LPS per Scene3D;
   nessuna mutazione automatica dello store. Il raster del modello è privato
   al processo Python; nessun indice o dimensione voxel è esposto in Swift.
5. refine(_:strokes:progress:) riceve una serie di pennellate sferiche in LPS
   mm, con aggiunta sullo sfondo o rimozione della sola classe selezionata.
   Genera una nuova maschera/mesh in una cartella separata senza modificare
   l'originale. Le pennellate vanno derivate dalle coordinate fisiche MPR.
6. Dopo controllo umano esplicito, publish(to:acknowledgedReview:) inserisce
   le mesh presenti con un solo CaseStore.edit. Per sostituire una proposta
   già pubblicata, usare replacing: con la proposta precedente: vengono
   verificati gli oggetti attesi e preservati gli UUID delle classi. Lo store
   è l'unica cronologia undo/redo delle modifiche pubblicate; non esiste
   un secondo CaseStore. Il volume e l'ID del caso devono corrispondere.
   La sostituzione del contenuto dei voxel deve creare un nuovo Volume ID.
7. discard(_:) elimina la cartella del job quando non è più necessaria;
   l'orchestratore deve gestire la durata di proposte e relative maschere
   e impedire cancellazioni concorrenti durante un job.

## Modello e licenze

- Pesi originali: Gauthier Dot, DentalSegmentator nnU-Net pretrained model
  for CBCT image segmentation, Zenodo v1, DOI 10.5281/zenodo.10829675,
  https://zenodo.org/records/10829675 — CC BY 4.0.
  Dataset112_DentalSegmentator_v100.zip (229.7 MB), MD5 pubblicato
  b71cd5230168d28a4f71b078265b76be. Verificare l'archivio prima di estrarlo
  e provisionare manualmente solo una copia fidata; il worker non verifica
  l'archivio originale né scarica nulla.
- Estensione upstream https://github.com/gaudot/SlicerDentalSegmentator —
  Apache 2.0, copyright Gauthier Dot 2024. Il worker usa direttamente
  nnU-Net, non copia né incorpora l'estensione Slicer.
- nnU-Net https://github.com/MIC-DKFZ/nnUNet — Apache 2.0.
  Versione di riferimento 2.2.1 (modello v1, fold 0, checkpoint_final.pth).
  Il runtime deve essere predisposto fuori dall'app: nnunetv2, PyTorch,
  NumPy, nibabel, scikit-image e dipendenze transitive. Non è stato
  preparato o verificato un lockfile Apple Silicon: prima di distribuire
  fissare le versioni compatibili, verificare tutte le licenze, riprodurre
  l'ambiente e includere gli avvisi di attribuzione. Nessun peso è nel repo.
- Citazioni: Dot et al., Journal of Dentistry 2024, DOI
  10.1016/j.jdent.2024.105130; Isensee et al., Nature Methods 2021, DOI
  10.1038/s41592-020-01008-z.
- CPU come riferimento; la documentazione SlicerDentalSegmentator non
  garantisce accelerazione GPU su Apple Silicon. Non c'è una stima
  affidabile di memoria o durata senza benchmark.

## Geometria e limitazioni

Classi native: 1 cranio superiore (incluso mascellare), 2 mandibola,
3 denti superiori, 4 denti inferiori, 5 canale mandibolare.
Non si deduce una numerazione FDI o una lateralità del singolo canale.
Core conserva solo le categorie bone/tooth/nerve, non le cinque sottoclassi,
lo stato di revisione o il collegamento alla maschera. Dopo il salvataggio
e la riapertura dello schema 1 restano mesh e ID, non l'editing raster
né la provenienza completa. Questo richiede una decisione Core/asset
prima dell'integrazione, senza estendere unilateralmente lo schema.

La conversione delle superfici usa marching cubes, coordinate RAS->LPS
e affine completo, rifiuta discrepanze geometriche oltre 0.001 mm ai
vertici del dominio e label inattese. Il padding chiude le superfici
che toccano il bordo del volume: tali superfici non rappresentano
necessariamente anatomia. Non applica smoothing o correzioni automatiche.
L'output JSON di mesh dense può richiedere molta memoria.

Non esistono ancora overlay raster MPR, UI Denti operativa, esportazione
NIfTI da Imaging, persistenza delle maschere, invalidazione delle distanze
implantari legate a segmentazioni, né validazione clinica del canale.
Core non può bloccare genericamente l'export di una segmentazione inserita
nello store sulla base di uno stato di revisione persistente. Non
considerare l'acknowledgement equivalente a validazione clinica.
Il worker non effettua richieste di rete; l'isolamento effettivo del
runtime nel bundle sandbox macOS non è ancora verificato. Nessun
percorso di dati clinici viene riportato nei log del worker. Il cleanup
non costituisce cancellazione sicura dei dati dal disco.

## Test

Dal package: swift test.
Dal percorso Worker: python -m unittest test_dental_worker.
I test Swift usano un worker shell sintetico, non pesi o dati reali.
I test Python verificano geometria affine asimmetrica, pennello,
classe mancante e coordinate fisiche delle mesh.
Prima di abilitare la scheda: eseguire i test sul Mac, smoke test con
pesi originali e volume sintetico, verifica annullamento dei figli,
orientamento MPR/3D e benchmark RAM/tempo su volume grande. I test
sintetici non dimostrano l'accuratezza clinica. Nessun dato clinico
nel repository o nelle fixture.

### Esito verifica di sviluppo

- Compilazione Swift 6.2.1 su Linux x86_64 (modalità pacchetto Swift 5.9):
  3 test XCTest superati, 0 fallimenti, incluso annullamento di un processo
  sintetico, modifica della mesh con identità invariata e undo/redo CaseStore.
- Python: py_compile superato; 2 test geometrici con NumPy/scikit-image
  superati (pennello anisotropo e coordinate mesh in mm). Il terzo test
  NIfTI richiede nibabel, non disponibile nell'ambiente di verifica.
- I file sorgente e test usati nella verifica Linux sono copie dei blob
  GitHub, con hash Git corrispondenti; non un checkout dell'intera app.
- Inferenza reale, macOS ARM64, sandbox e benchmark RAM/tempo non eseguiti.
  Non dichiarare questo prototipo pronto per il merge o per l'uso clinico.
