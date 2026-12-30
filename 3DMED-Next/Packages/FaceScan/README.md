# FaceScan — integrazione sperimentale 3DMED Next

Branch dedicato; riferimento: CONTRATTO.md §9. Il pacchetto dipende solo da Core; l'app collega FaceScan e Scene3D senza dipendenza diretta tra i due.

## Flusso in Esame

1. Caricare la CBCT. Scegliere le unità in mm per unità sorgente.
2. Importare la scansione facciale OBJ triangolata, con MTL e map_Kd, autorizzando la cartella contenente le risorse. Importare IOS STL (binario/ASCII) oppure OBJ triangolato.
3. Isolare i singoli strati, selezionare nel viewport almeno tre reperi non collineari per ciascun collegamento (IOS → TAC; volto → IOS). Usare superfici realmente corrispondenti, non cute rispetto a smalto. Per ICP sui campioni manuali la UI richiede almeno sei coppie per collegamento; non esegue segmentazione automatica della TAC.
4. Calcolare, ispezionare residui, sovrapposizione e convergenza; impostare le tolleranze numeriche; confermare. Non sono soglie cliniche. La transazione aggiorna entrambe le pose in LPS e registra la provenienza. Modifica di volume/scan riferito invalida la registrazione e blocca l'export; undo/redo ripristina lo snapshot.
5. Importare una proposta dentale esterna (STL/OBJ) già espressa nel frame locale originale della IOS. Il wax-up mantiene la posa della IOS anche quando si conferma una nuova registrazione. Non viene generato automaticamente e non simula deformazione dei tessuti molli.
6. Vista combinata: quattro opacità indipendenti (TAC, volto, IOS, proposta). Scene3D decodifica le texture, preserva UV per angolo e compone volume e superfici con depth peeling limitato a otto frammenti per pixel. Le superfici oltre il limite possono mancare; memoria e velocità su mesh grandi non misurate. I materiali dello stesso volto condividono l'ID di selezione. Gli strati non allineati sono isolabili ma non mostrati come allineati.
7. Salvataggio in cartella locale autorizzata: JSON + asset .faceasset (geometria, UV, immagini originali). Aprire il JSON e scegliere la cartella degli asset per ripristinare geometrie e texture. I voxel CBCT non sono persistiti da Imaging; ricaricarli e ripetere l'allineamento prima di verificare la fusione con la TAC. Non salvare in cartelle cloud/rete.

## Registrazione e compatibilità

FaceICP: KD-tree, Horn quaternion, eigensolver Jacobi, campionamento limitato, trimming, controllo distanza e sovrapposizione, criterio di convergenza. L'ICP è locale; i reperi iniziali errati o campioni simmetrici possono produrre allineamenti sbagliati. FaceRegistration.proposeRefined affina i due collegamenti e propaga la posa IOS. L'app non genera automaticamente punti di superficie: usa i campioni selezionati.

Core schema 1: scan.kind, scan.referenceScanID e case.faceAlignment opzionali. I casi precedenti vengono letti; il downgrade a vecchi eseguibili può perdere metadati. I file .faceasset sono versionati, non sovrascritti, validati su UUID e mesh; la UI salva gli asset prima del JSON. Gli asset orfani non vengono eliminati automaticamente.

## Collaudo eseguito

Swift 6.2.1 Linux x86_64: compilato il pacchetto FaceScan con Core aggiornato e tutti i 12 XCTest passati, 0 errori. Sorgenti e test ricostruiti da file GitHub verificati tramite hash dei blob. Test inclusi: registrazione e ICP sintetici, errori e degenerazione, OBJ/UV, asset round trip, opacità, import OBJ/STL, schema 1 precedente, invalidazione registrazione e gate export, posizione wax-up, undo/redo.

Il build nativo macOS, ImageIO, UI SwiftUI e shader Metal non sono eseguibili in Linux. Aggiunto alla suite FoundationTests il test sintetico testTexturedFaceAndDentalProposalShareDepth (texture, volto opaco/trasparente, proposta e osso), da eseguire su Mac con GPU. Nessuna dichiarazione di collaudo grafico o clinico.

Comandi sul Mac dalla radice della repo:

```sh
swift test --package-path 3DMED-Next/Packages/FaceScan
swift test --package-path 3DMED-Next
swift run --package-path 3DMED-Next 3DMEDNext
```

Prototipo, non per uso clinico. Nessun dato paziente in repository o test.
