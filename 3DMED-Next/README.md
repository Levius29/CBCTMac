# 3DMED Next 0.1.0 — Foundation

Progetto autonomo, macOS 14+, Swift 5.9+, SwiftUI e MetalKit. Non dipende da CBCTMac o 3DMED. Nessun servizio di rete o pacchetto remoto. **Prototipo di sviluppo: non utilizzare su pazienti o per fabbricare dispositivi.**

## Sul Mac

1. Estrai la cartella in una posizione indipendente e non sincronizzata, ad esempio `~/Developer/3DMED-Next`.
2. Apri Terminale nella cartella estratta. Installa Xcode o i Command Line Tools se mancanti.
3. Esegui:

```sh
swift test
bash Scripts/build-mac.sh
open "dist/3DMED Next.app"
```

Lo script compila, testa, crea un bundle `.app` indipendente e firma ad hoc con App Sandbox (nessuna rete). Per sviluppare, apri `Package.swift` in Xcode. L'esecuzione direttamente da Xcode/SwiftPM non usa necessariamente gli entitlement dello script: usa solo dati sintetici durante lo sviluppo.

## Verifica

`swift test`: 9 test eseguiti con esito positivo su Swift 6.2.1 Linux. I target SwiftUI/Metal sono condizionali a macOS: build nativa, sandbox e avvio grafico devono essere verificati sul Mac; non sono stati verificati in questo ambiente Linux. Nessuna modifica al progetto preesistente.

## Stato

- Core: modelli, coordinate LPS in mm, ID stabili, JSON versionato, invalidazione a cascata, export gate mesh, undo/redo transazionale.
- Imaging: confine interno del reticolo, campionamento LPS; nessun decoder DICOM o MPR ancora implementato.
- Scene3D: viewport MetalKit iniziale; non visualizza ancora volumi o mesh.
- App: schede Esame, Denti, Impianti, MUA, Barra, Dima; apertura/salvataggio JSON e undo/redo del nome caso. Le altre funzioni sono indicate come non implementate o mostrano conteggi.
- Implants, Prosthetics, Segmentation, Registration, Guide: pacchetti separati, API cliniche da implementare.

Il prossimo incremento deve implementare import DICOM locale, affini voxel-to-LPS validate su fixture sintetiche e MPR assiale/coronale/sagittale. Leggere `CONTRATTO.md` prima di ogni modifica; non cambiare tipi o regole senza dichiararlo.

## Imaging v0.2

Motore CPU per serie DICOM native Little Endian single-frame, MPR, oblique, window/level, panorex e trasversali con curva canonica e lunghezze cumulative. Consultare l'addendum in CONTRATTO.md per convenzioni, limiti e policy sui file mancanti. Test sintetici con orientamento ruotato, spaziatura anisotropa, intensità asimmetriche e verso d'arcata invertito. Nessun dato paziente.

Il codice preesistente CBCTMac (DICOMCore, VolumeKit, DentalKit) è stato consultato come riferimento architetturale; nessun sorgente legacy è stato incorporato senza collaudo nel nuovo pacchetto. Compressione ed Enhanced DICOM sono ancora da integrare.
