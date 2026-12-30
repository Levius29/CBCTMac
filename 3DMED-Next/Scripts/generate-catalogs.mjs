// Developer-only generator. Run: node Scripts/generate-catalogs.mjs [--check]
import {readFileSync,writeFileSync} from "node:fs";
import {fileURLToPath} from "node:url";
import {dirname,resolve} from "node:path";
function generateCatalogs(j) {
  if(j.versione!==1||!Array.isArray(j.impianti)||!Array.isArray(j.mua))throw Error("Schema dati non supportato");
  const sources=Object.values(j.fonti).map(x=>x.url);
  const knownConnections={"AB-CS":"CS","AB-CHC":"CHC","AB-IH":"IH","ND-GM":"GM","ND-NGM":"NGM"};
  const source=(row,code)=>{const key=row.produttore==="Alpha-Bio Tec"?"AB":row.produttore==="Neodent"?"ND":null;if(!key||!row.fonte||!j.fonti[key])throw Error("Fonte assente "+code);return `${j.fonti[key].documento}; ${row.fonte}; REF ${code}; ${j.fonti[key].url}`;};
  const positive=(n,label)=>{if(typeof n!=="number"||!Number.isFinite(n)||n<=0)throw Error("Quota non valida: "+label);return n};
  const measure=(n,s,label)=>n==null?null:{mm:positive(n,label),source:s+"; "+label};
  const unresolved=[];
  const entries=j.impianti.flatMap(row=>{
    const ab=row.produttore==="Alpha-Bio Tec";
    const connection=knownConnections[row.connessione],c=j.connessioni[row.connessione];if(!connection||!c||row.stato!=="dichiarato")throw Error("Connessione/stato non supportato "+row.codice);
    // Keep literal labels such as 3.7N; never parse them as numerical measurements.
    if(typeof row.diametro_nominale_mm!=="number"||typeof row.lunghezza_nominale_mm!=="number"){unresolved.push({reference:row.codice,family:row.linea,diameterLabel:row.diametro_nominale_mm,lengthLabel:row.lunghezza_nominale_mm,source:source(row,row.codice)});return []}
    return [[row.codice,row.codice_neoporos?"Acqua":null],...(row.codice_neoporos?[[row.codice_neoporos,"NeoPoros"]]:[])].map(([code,surface])=>{
      const s=source(row,code);
      const cs=`${c.fonte}; ${j.fonti[ab?"AB":"ND"].url}`;
      const a=measure(row.diametro_testa_A_mm,s,"A"),b=measure(row.diametro_apice_B_mm,s,"B");
      const dims={};for(const [key,val] of [["A",a],["B",b],["C",measure(row.diametro_punta_C_mm,s,"C")],["D",measure(c.diametro_mm,cs,"diametro connessione")],["H",measure(c.esagono_mm,cs,"esagono")],["realLength",measure(row.lunghezza_reale_mm,s,"lunghezza reale")]])if(val!==null)dims[key]=val;
      if(a&&b&&b.mm>a.mm)throw Error("Involucro non valido "+code);
      return {sku:(ab?"ABT-":"NEO-")+code,reference:code,manufacturer:ab?"Alpha-Bio Tec.":"Neodent",family:row.linea,connection,surface,diameter:measure(positive(row.diametro_nominale_mm,code),s,"diametro nominale"),length:measure(positive(row.lunghezza_nominale_mm,code),s,"lunghezza nominale"),coronalOuterDiameter:a,apicalOuterDiameter:b,dimensions:dims,connectionGeometry:{diameterMM:c.diametro_mm??null,hexagonMM:c.esagono_mm??null,coneAngleDegrees:c.angolo_cono_gradi??null,depthMM:c.profondita_mm??null,indexPositions:c.posizioni??null,indexStatus:c.posizioni_stato??null,angleNote:c.angolo_nota??null,source:cs},source:s,geometryNote:a&&b?"Involucro nominale semplificato A/B e lunghezza nominale; non CAD, non diametro reale della punta.":"Quote A/B specifiche per REF assenti: nessuna geometria inventata."};
    });
  });
  const rank=x=>x.family==="MultiNeO"&&(x.connection==="CS"||x.connection==="CHC")?0:x.family==="MultiNeO NiNA"?1:x.manufacturer==="Alpha-Bio Tec."?2:3;
  const cmp=(a,b)=>a<b?-1:a>b?1:0;
  entries.sort((a,b)=>rank(a)-rank(b)||cmp(a.family,b.family)||cmp(a.connection,b.connection)||a.diameter.mm-b.diameter.mm||a.length.mm-b.length.mm||cmp(a.sku,b.sku));
  const items=j.mua.map(row=>{
    const ab=row.produttore==="Alpha-Bio Tec";const connection=knownConnections[row.connessione];
    if(!connection||row.stato!=="dichiarato"||!Number.isFinite(row.angolo_gradi)||row.angolo_gradi<0||row.angolo_gradi>=90)throw Error("MUA non valido "+row.codice);
    return {id:(ab?"ABT-MUA-":"NEO-MUA-")+row.codice,connection:{manufacturer:ab?"Alpha-Bio":"Neodent",interface:connection},diameterMM:positive(row.piattaforma_mm,row.codice),cuffHeightMM:positive(row.altezza_gengivale_mm,row.codice),angleDegrees:row.angolo_gradi,longSideHeightMM:row.altezza_lato_lungo_mm??null,totalHeightMM:row.altezza_totale_mm??null,selectable:!(row.nota?.includes("2027")||row.nota?.includes("zigomatic")),note:row.nota??null,source:source(row,row.codice)};
  });
  for(const [rows,key] of [[entries,"sku"],[items,"id"]])if(new Set(rows.map(x=>x[key])).size!==rows.length)throw Error("REF duplicate");
  return {implants:{schemaVersion:1,scope:"Generato da Dati/impianti_mua.json; tutte le REF dichiarate con misure nominali numeriche",sources,pending:[...j.mancanti,...unresolved.map(x=>`REF ${x.reference}: diametro ${x.diameterLabel}, etichetta non numerica; non selezionabile.`)],unresolvedEntries:unresolved,entries},mua:{schemaVersion:1,sources,pending:["Disponibilità 2027 non confermata: REF bloccate.","Componenti per zigomatici non selezionabili nel flusso standard.","Geometria CAD, fase di indicizzazione e serraggio non verificati; nessun torque esposto."],items}};
}
const root=resolve(dirname(fileURLToPath(import.meta.url)),"..");
const result=generateCatalogs(JSON.parse(readFileSync(resolve(root,"Dati/impianti_mua.json"),"utf8")));
for(const [path,value] of [["Packages/Implants/Sources/Implants/Resources/catalog.json",result.implants],["Packages/Prosthetics/Sources/Prosthetics/Resources/alpha_bio_mua_2026.json",result.mua]]){
 const dest=resolve(root,path),data=JSON.stringify(value,null,2)+"\n";
 if(process.argv.includes("--check")){if(readFileSync(dest,"utf8")!==data)throw Error("Catalogo non sincronizzato: "+path)}else writeFileSync(dest,data);
}
console.log(result.implants.entries.length+" REF impianti; "+result.mua.items.length+" REF MUA");
