import {renderWeightOverview} from './weights.js';
const cabinImage='https://imagedelivery.net/hR_k_33bmwvCmQSAO0WhnQ/72c9e8fc-93db-4407-e312-9da3589ae700/opengraph';
const packSections=[
 ['Klær og utendørsaktiviteter',['Varme klær til uteaktivitetene','Ullundertøy eller annet varmt innerlag','Varm jakke og gjerne vindtett yttertøy','Lue og hansker/votter','Varme, vanntette sko med godt grep','Ekstra sokker, gjerne ullsokker','Komfortable klær som tåler å bli skitne eller våte']],
 ['Badstue og bading',['Badeshorts','Håndkle x 2','Badesandaler eller slippers','Pose til vått badetøy']],
 ['Overnatting',['Sengetøy: dynetrekk og putevar','Laken: 180 × 200 cm eller 90 × 200 cm','Pysj eller klær å sove i','Tannbørste og tannkrem','Deodorant og øvrige toalettsaker','Eventuelle medisiner og personlige nødvendigheter']],
 ['Julebord og casino',['Et antrekk til fredag kveld','Et antrekk til lørdagens middag og kåring','Mobiltelefon','Mobillader eller powerbank','Godt humør og konkurranseinstinkt']],
 ['Valgfritt, men nyttig',['Vannflaske','Solide innesko eller tøfler','Ekstra skift etter uteaktivitetene','Et morsomt kostyme eller tilbehør']]
];
const planRows=[
 ['Dato','Fredag 4. desember til søndag 6. desember 2026. Kom når det passer for deg.'],
 ['Plan','Daniel og Kristian kjører opp på formiddagen, handler mat og henter drikke i Sverige før de gjør hytta klar. Vi fordeler ølhentinga på de som kan hente. Daniel og jeg henter en del av drikken.'],
 ['Henting av drikke','Dåkk som kan kjør innom Sverige for å hent ut drikke: Hent dåkkers del, og bruk toll-appen. Vi vippse for tollutlegget.'],
 ['Forberedelse','Til «Ikke lov å le»-oppgaven skal dere forberede et innslag som varer i maks tre minutter. Valgfri form og innhold. Målet er å få flest mulig til å le. For eksempel standup, videosnutt, bilder eller roast. Det er ikke lov med fysisk berøring.']
];
const escapeHtml=value=>String(value??'').replace(/[&<>"']/g,char=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[char]));

export function renderOverview({me,balance,weights=[],participants=[],isAdmin=false}){
 const key=`meraker.packlist.${me.id}`;
 let saved={};try{saved=JSON.parse(localStorage.getItem(key)||'{}')}catch{}
 const total=packSections.reduce((sum,section)=>sum+section[1].length,0);
 const checked=Object.values(saved).filter(Boolean).length;
 const packlist=packSections.map(([title,items],sectionIndex)=>`<section class="pack-group"><h3>${escapeHtml(title)}</h3><div class="pack-items">${items.map((item,itemIndex)=>{const id=`${sectionIndex}-${itemIndex}`;return `<label class="pack-item"><input type="checkbox" data-pack-item="${id}" ${saved[id]?'checked':''}><span>${escapeHtml(item)}</span></label>`}).join('')}</div></section>`).join('');
 const plan=planRows.map(([label,description])=>`<div class="overview-schedule-row"><strong>${escapeHtml(label)}</strong><span>${escapeHtml(description)}</span></div>`).join('');
 const cabin=`<article class="cabin-card"><div class="cabin-photo" role="img" aria-label="Torpberget-hytta ved Feren" style="background-image:url('${cabinImage}')"></div><div class="cabin-copy"><span class="eyebrow">HYTTA</span><h2>Torpberget ved Feren</h2><p>Åbakkveien 45, 7530 Meråker. Omtrent 25 minutter med bil fra Meråker sentrum, med bilvei helt fram.</p><div class="cabin-facts"><span>6 soverom</span><span>16 sengeplasser</span><span>Badstue</span><span>Ca. 100 m til vannet</span></div><p class="muted">Ta med sengetøy og laken. Dyner og puter finnes på hytta.</p><a href="https://www.inatur.no/hytte/63dfcb9b13a4ad50bed4a197/torpberget-drommehytte-med-fantastisk-beliggenhet-ved-feren-i-meraker">Les mer om Torpberget ↗</a></div></article>`;
 const food=`<article class="food-card"><span class="eyebrow">MAT OG FELLESSKAP</span><h2>Helgens meny</h2><div class="meal-row"><strong>Fredag</strong><span>Nachos</span></div><div class="meal-row"><strong>Lørdag</strong><span>Lasagne</span></div></article>`;
 const list=`<article class="packlist-card"><div class="section-head packlist-heading"><div><span class="eyebrow">KLAR FOR HYTTETUR</span><h2>Pakkeliste 2026</h2></div><span class="pack-count" id="packCount">${checked} / ${total}</span></div><p class="muted tiny">Huk av det du har pakket. Lista lagres på denne enheten for deg.</p>${packlist}</article>`;
 const cabinBox=`<details class="overview-disclosure cabin-disclosure"><summary><span class="overview-disclosure-icon">⌂</span><span><strong>Hytta</strong><small>Torpberget ved Feren · beliggenhet og fasiliteter</small></span><b aria-hidden="true">＋</b></summary>${cabin}</details>`;
 const weekend=`<article class="weekend-card"><span class="eyebrow">OPPLEGGET</span><h2>Meråker Casino</h2><p>En sosial helg med konkurranser, betting og utfordringer. I år bruker vi lekemynter i stedet for poeng. Noen oppgaver gjøres individuelt, andre på lag. Å vinne konkurranser kan være svært lønnsomt.</p><p class="weekend-champion">Den som sitter igjen med flest mynter når spillene avsluttes lørdag kveld, blir årets julebordkonge!</p><figure class="weekend-champion-figure"><button type="button" class="weekend-chip-link" data-go="roulette" aria-label="Åpne Roulett"><img src="/all-in-poker-chip.png" alt="" loading="lazy"></button></figure><section class="overview-schedule"><h3>Enkel kjøreplan</h3><p class="welcome-copy">Hjertelig velkommen til årets julebord!</p>${plan}</section><div class="weekend-wallet"><button class="wallet-amount balance-reveal" type="button" data-balance="${Number(balance)}" aria-expanded="false"><span>•••</span><small>mynter · trykk for å vise saldo</small></button><button class="outline-light" data-go="bank">Åpne banken →</button></div></article>`;
 return `<div class="hero home-hero"><div class="hero-copy"><span class="eyebrow">MERÅKER · VED FEREN</span><h1>Helg på Torpberget</h1><a class="hero-link" href="https://www.inatur.no/hytte/63dfcb9b13a4ad50bed4a197/torpberget-drommehytte-med-fantastisk-beliggenhet-ved-feren-i-meraker">Se hytta og kartet ↗</a></div><div class="hero-sigil">♛</div></div>${cabinBox}<div class="overview-grid"><div class="overview-main">${weekend}<div class="overview-disclosures"><details class="overview-disclosure"><summary><span class="overview-disclosure-icon">▤</span><span><strong>Helgens meny</strong><small>Nachos fredag · lasagne lørdag</small></span><b aria-hidden="true">＋</b></summary>${food}</details><details class="overview-disclosure weight-disclosure"><summary><span class="overview-disclosure-icon">↗</span><span><strong>Deltakernes vektgrafer</strong><small>Historikk og bilder fra tidligere år</small></span><b aria-hidden="true">＋</b></summary>${renderWeightOverview({weights,participants,isAdmin})}</details></div></div><div class="overview-side"><details class="overview-disclosure packlist-disclosure"><summary><span class="overview-disclosure-icon">✓</span><span><strong>Pakkeliste 2026</strong><small id="packSummaryCount">${checked} av ${total} ting pakket</small></span><b aria-hidden="true">＋</b></summary>${list}</details></div></div>`;
}

export function bindOverview({me}){
 document.querySelectorAll('[data-pack-item]').forEach(input=>input.onchange=()=>{
   const key=`meraker.packlist.${me.id}`;let saved={};try{saved=JSON.parse(localStorage.getItem(key)||'{}')}catch{}
   saved[input.dataset.packItem]=input.checked;localStorage.setItem(key,JSON.stringify(saved));
   const count=Object.values(saved).filter(Boolean).length,total=document.querySelectorAll('[data-pack-item]').length;const countEl=document.querySelector('#packCount');if(countEl)countEl.textContent=`${count} / ${total}`;const summaryCount=document.querySelector('#packSummaryCount');if(summaryCount)summaryCount.textContent=`${count} av ${total} ting pakket`;
 });
}
