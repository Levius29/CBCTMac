# MUA — Alpha-Bio Tec., catalogo di riferimento locale

Il file impianti_mua.json ora è in `3DMED-Next/Dati/`: le 32 REF di questa trascrizione coincidono per piattaforma, altezza, angolo e connessione. Questa trascrizione autonoma contiene 32 REF Alpha Arch, separati per CS e CHC. Fonte: catalogo Alpha-Bio Tec. 2026, tabella reference number chart, https://eshop.alphabio-iberia.com/wp-content/uploads/2026/07/00-catalogo-de-productos-alphabio-tec-end.pdf#page=46; riscontro anche in https://alphaimplant.hu/wp-content/uploads/2026/10/Alpha_Bio_Tec_2026_compressed_web.pdf#page=64. Tabelle testuali recuperate, rendering PDF non disponibile: controllo visivo sul PDF ancora necessario. Nessuna quota interpolata.

- Diametro protesico 4.8: dritto, altezze 1.5/2.5/3.5/4.5/5.5; 17 e 30 gradi, altezze 1.5/2.5/3.5.
- Diametro protesico 3.5: solo dritto, altezze 1.5/2.5/3.5/4.5/5.5.
- Le quattro REF dritte da 0.75 mm sono indicate con disponibilità 2027 e non sono selezionabili in questa versione.
- Nessun valore di serraggio in catalogo o API; in particolare non risolvere arbitrariamente la discordanza CHC angolato.
- Dati nominali catalogo, non CAD. Il riferimento geometrico della direzione è la piattaforma implantare, non la posizione misurata della testa. Nessuna mesh fabbricabile.
- Il nome produttore canonico del catalogo Implants è "Alpha-Bio Tec."; l'adapter lo mappa esplicitamente alla chiave storica "Alpha-Bio" del kernel, soltanto per MultiNeO CS/CHC. Neodent non supportato da questo catalogo.

## Integrazione

Il resolver deve essere fornito dall'app, unico orchestratore: legge ImplantCatalog.entry(sku:) e passa sku/manufacturer/family/connection/diameter.mm/length.mm in CoreMUAAdapter.ImplantIdentity. Nessuna dipendenza fra pacchetti funzionali. Usa snapshot di CaseStore.value. Gli assi locali dell'impianto sono +Z apicale e +X azimutale. L'adapter calcola la direzione coronale a partire dal quaternione, conservando roll e traslazione. La configurazione di indicizzazione è esplicita nella bozza (default sei posizioni, fase zero ipotetica). Il cambio connessione rende la bozza da riselezionare; ID non risolvibili bloccano il calcolo.

Core.MUA non espone ancora SKU, connessione selezionata, indice o fase. Per rispettare la richiesta di lavorare solo in Prosthetics e il contratto, non si scrivono bozze nel CaseStore, non si marcano MUA current e non si mantiene uno store secondario. Servono un addendum compatibile del contratto, campi opzionali Core persistiti, una transazione unica di applicazione, geometria verificata e collegamento all'app. I metodi esposti sono di pianificazione non clinica.

Test del pacchetto: cd 3DMED-Next/Packages/Prosthetics && swift test. Le fixture implantari sono sintetiche; i test della tabella usano solo dati commerciali, non clinici. Test di questa revisione non eseguiti sul checkout remoto.
