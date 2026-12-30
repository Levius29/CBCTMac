# Guide — CPU research prototype

Non destinato all'uso clinico o alla fabbricazione. GuideModule.isClinicalImplementationAvailable rimane false.
Dipende solo da Core; nessuna modifica al contratto o al formato JSON.

- L'operatore deve confermare esplicitamente la registrazione IOS/volume e selezionare le facce di appoggio sulla Scan, non sulla CBCT.
- Frame LPS Double, mm. Insertion direction verso l'esterno. Inviluppo superiore direzionale e blockout laterale parametrico; spessore lungo l'asse di inserzione (non offset normale esatto).
- Ogni boccola richiede diametro della sede, altezza, offset piattaforma-faccia apicale (positivo verso coronale), diametro del passaggio fresa, parete radiale e spessore della battuta. Nessun valore del kit precompilato. Finestre cilindriche secondo direzione d'inserzione.
- Discretizzazione cubica a risoluzione esplicita, senza smoothing; campionamento conservativo limitato. La superficie a gradini non è CAD esatto, può fallire su contatti diagonali, sottosquadri complessi o geometrie sottili. Controlli di anello/battuta a campioni e manifold orientato, singola componente. Non verifica precisione clinica, intersezioni con tutta l'anatomia, ritenzione, accessibilità strumenti o tolleranze di stampa.
- Costruzione e invalidazione tramite CaseStore.edit. STL ASCII sperimentale, coordinate LPS in mm (STL non memorizza unità), solo dopo CaseStore.exportMesh e controllo della ricevuta di costruzione, stato, conferma e parametri correnti. Nessuna API pubblica di esportazione Mesh alternativa.
- Core schema 1 non ha stato registrazione o dipendenze scan/parametri. La ricevuta è solo in memoria e non è una seconda sessione. Il chiamante deve passare conferma e parametri correnti, chiamare invalidate quando la conferma o i parametri vengono ritirati/modificati; dopo riapertura richiede riconferma e ricostruzione. Core può ancora mostrare current dopo una modifica scan esterna: integrazione Core/Registration necessaria per invalidazione automatica globale e persistenza.
- Nessuna integrazione SwiftUI, nessuna abilitazione della scheda clinica.
- Test sintetici: swift test --package-path 3DMED-Next/Packages/Guide. Verifiche assi/offset nominali, controlli della sede durante la generazione, manifold, blocchi export. Da eseguire su toolchain Swift prima di integrare.
