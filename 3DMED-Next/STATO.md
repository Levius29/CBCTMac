# Stato di consolidamento — 30 dicembre 2026

Prototipo di sviluppo, non per uso clinico o fabbricazione. Base 10c96ba564ddc231654a73afa4a0414a53e663a4. I branch sorgenti restano disponibili; il merge conserva la cronologia.

| Branch sorgente | Commit incorporato |
|---|---|
| codex/next-implants-sections | `31702caccd2709ebbf1ac97be381a082f5366736` |
| codex/next-registration | `83456a931aac001ca8ce64fcbcc4eb8587bea758` |
| codex/3dmed-next-prosthetics-mua | `10e40cc7c10086c71992c336bd7893dce7307a43` |
| feature/facescan | `a4e379d827003cf9c302cddc655b00a3cf2df85a` |
| feature/guide | `5a101fd2ca8bf9ff16b2698a169ea76cba28868a` |
| feature/prosthetics-bar | `9470cb237734597c2171d8769ad2c38cea82dc5f` |
| feature/segmentation | `c6c7e873433cb846f5a814c7b45ed3a15f857bec` |
| integration/3dmed-next | `9feb0ad5a1b3aa9a5f5bef1aaed08c494d29ea68` |

## Risoluzione
- App.swift: combinati controlli facciali, viewport e persistenza asset con pannello implantare e mutation boundary condiviso. Build macOS ancora da verificare.
- Manifest Prosthetics unificato: risorse MUA, test MUA e test barra.
- Contratto aggiornato per FaceScan e per i campi opzionali schema 1 già introdotti dal relativo branch.
- Directory canonica: 3DMED-Next. La directory storica senza trattino non viene modificata né usata per la build.
- Integrazione significa qui consolidamento del sorgente, non verifica del funzionamento clinico o completamento UI.

## Gate ancora aperti
- Suite completa Swift dei singoli package e della radice; compilazione, firma, sandbox, GPU e avvio su macOS.
- Persistenza volumi e NIfTI, adattamento UI segmentazione/registrazione/FaceScan, runtime e pesi AI offline, verifica delle dipendenze e licenze.
- Selezione MUA persistente, quote e geometria reale, piattaforme protesiche; UI barra e dima, invalidazione persistente di tutti i parametri.
- Overlay sezionali impianti, scene texture, verifica delle pose e distanze; benchmark e collaudo sintetico integrato.
- I test dichiarati nei README dei moduli si riferiscono alle rispettive revisioni; nessun esito integrato è dichiarato qui.

## Verifica riproducibile
Da 3DMED-Next: `swift test`, poi `for module in Implants Prosthetics Registration Guide Segmentation FaceScan; do swift test --package-path "Packages/$module" || exit 1; done`. Su macOS: `bash Scripts/build-mac.sh`; benchmark Metal secondo Packages/Scene3D/README.md. Usare esclusivamente fixture sintetiche.

Follow-up FaceScan: picking, percorso opaco e reset draft del nuovo caso; mantenuto il pannello implantare. Collaudo nativo aperto.

## Integrazione applicativa MUA — 30 dicembre 2026
- PR #7: dati originali in Dati/impianti_mua.json incorporati. PR #9: aggiornamento cataloghi separato, in bozza in attesa di collaudo; non duplicare né sovrascrivere.
- Scheda MUA collegata al CaseStore tramite resolver commerciale dell'app, con bozze temporanee per caso, selezione REF e calcolo divergenza; cataloghi locali inclusi nello script bundle. Bozze escluse da persistenza ed export. La scheda non genera componenti reali, non abilita la barra e non visualizza ancora i glyph MUA in Scene3D.
- Test MUAAppFlowTests aggiunto; suite nativa non eseguita.

## Overlay implantare MPR
- Riutilizzato ImplantSections del branch codex/next-implants-sections nella viewport MPR condivisa di Esame e Impianti. Contorni assiali/coronali/sagittali/obliqui/trasversali; niente proiezione su panorex curvo. Evidenzia selezione; controlla identità e mesh nominale contro il catalogo locale, senza sostituire geometrie discordanti.
- Test integrato sintetico per piano fisico LPS, movimento, undo e identità assente. Test Swift e build macOS non eseguiti.
- Nessuna modifica ai cataloghi della PR #9. Barra, dima, registrazione generale e AI hanno motori già presenti ma richiedono collegamenti UI e gate propri; non dichiarati operativi.

## UI MUA e registrazione generale
- Anteprima MUA nella viewport unica: proxy nominali con ID di presentazione separati, non misurabili e non salvati; selezione 3D sospesa durante overlay, ricostruzione ricalcolata dal caso attivo.
- Esame: pannello ICP generale (STL/OBJ/PLY con unità dichiarata), reperi su strati isolati, maschere dentali ed esclusioni esplicite, report RMS/medio/max e conferma tramite RegistrationPreview sul CaseStore. Nessun dato entra nel caso prima della conferma; la registrazione generale non acquisisce metadati persistenti di approvazione nello schema 1. Nessuna mappa cromatica residui né selezione grafica di regioni in questa revisione.
- AI, barra e dima non ancora collegate: rispettivamente runtime/NIfTI, spalle MUA verificate e invalidazione supporto/parametri rimangono gate. Cataloghi PR #9 non toccati. UI macOS e test integrati non eseguiti.

## UI barra, dima, Denti
- Barra: collegato BarPlanning.preview con percorso ordinabile, punti LPS per campata, profili ed estensioni, frame locali espliciti da MUA reali current; stato intersezione ossea. Nessuna sostituzione con bozze MUA, nessun oggetto persistito/export.
- Dima: esposto GuideBuilder.preview, stessa costruzione e controlli del rebuild ma senza mutazione CaseStore o ricevuta STL. UI parametri espliciti, supporti/finestre/sedi, registrazione IOS confermata nella sessione; invalidazione dell'anteprima quando cambiano caso o parametri. Registrazione generale: ricevuta solo in memoria legata a volume, scan e target identici, non persistita.
- Denti: ispezione e import manuale mesh già LPS, revisione esplicita, pubblicazione atomica e rimozione via CaseStore, MPR condiviso. Non è inferenza AI: gate NIfTI/runtime e collaudo ancora aperti.
- Anteprime progettuali nel viewport Metal condiviso, ID non salvati, picking sospeso; nessun export/fabbricazione abilitato. Test Guide preview aggiunto; compilazione e test non eseguiti su macOS.

## Trasporto Imaging → Segmentation
- Scrittura NIfTI-1 Float32 RAS in .nii.gz, valori rescalati non alterati, gzip a blocchi senza dipendenze esterne, file temporaneo privato e nessuna sovrascrittura. In memoria non è duplicato l'intero volume.
- Verifica isolata del file NIfTI1Transport.swift su Swift 6.2.1 Linux: compilazione e scrittura riuscite; lettura Python gzip/struct ha verificato CRC, header, ordine campioni, affine asimmetrica e permessi; blocco sovrascrittura riuscito. Hash blob del sorgente testato: a2a2958cd133631d710a1dfeb55cb5a16f403077. Test DICOM→NIfTI aggiunto ma suite integrata non eseguita.
- Inferenza, runtime Python e pesi non attivati: ancora richiesti approvazione separata e verifica macOS/sandbox.

## UI AI offline — gate chiuso
- Predisposto OfflineAIIntegrationPanel: risorse locali, preparazione NIfTI privata, callback fasi reali, cancellazione e cleanup, anteprima per classe, pennellate LPS da cursore MPR, refine e pubblicazione esplicita tramite DentalProposal/CaseStore. UUID di presentazione distinti; maschere non persistite.
- Il gate OfflineAIRuntimeGate.approved è false sia nei controlli sia all'avvio del processo. Nessuna inferenza viene attivata dal nuovo codice. Occorre approvazione separata, verificare ambiente/pesi/lockfile/licenze, sandbox macOS e smoke test sintetico prima di abilitarlo. Nessun modello o runtime scaricato, nessun dato clinico usato.
- UI AI non compilata o eseguita sul Mac; non è una funzionalità operativa.

## Registrazione multimodale — 30 dicembre 2026
- Sostituite le ricevute in memoria: la registrazione confermata è nel caso (`Case.scanRegistrations`, contratto §11), si salva, si annulla e diventa «da rifare» quando cambia ciò su cui poggia.
- Riferimenti: TAC direttamente (senza segmentazione), dente o segmento, altra scansione registrata. Il volto si aggancia alla IOS anche con questo motore; il flusso FaceScan resta com'era.
- Pannello Esame riscritto: reperi, regione attorno ai reperi, esclusioni con un clic (al posto degli indici scritti a mano), residui per coppia, copertura, incertezza, mappa a classi, contorno sulle sezioni TAC, conferma, scarto e interruzione.
- Eseguito su Linux con Swift 6.2.4: test di radice, Registration, FaceScan, Guide, Prosthetics, Implants, Segmentation. La radice su Linux richiede la correzione a ImplantSections.swift del ramo claude/next-implant-planning (commit 8e228fa), non inclusa qui.
- Interfaccia: solo controllo dei tipi contro interfacce simulate di SwiftUI/AppKit/Metal. Non compilata su macOS, non vista girare.
