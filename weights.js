const YEARS=[2015,2016,2017,2019,2022,2023,2025,2026];
const ELIGIBLE=['Daniel','Bendik','Adrian','Magnus','Petter W','Andreas','Petter S','Edvard'];
const COLORS=['#315f49','#a35d42','#547da1','#8b6c9e','#ad8531','#39827e','#b15d77','#77884c'];
const PHOTOS={
  'Adrian':'/weight-photos/adrian.jpg','Magnus':'/weight-photos/magnus.jpg','Andreas':'/weight-photos/andreas.jpg',
  'Petter W':'/weight-photos/petter-w.jpg','Petter S':'/weight-photos/petter-s.jpg','Daniel':'/weight-photos/daniel.jpg',
  'Bendik':'/players/bendik.png','Edvard':'/players/edvard.png'
};
const e=value=>String(value??'').replace(/[&<>"']/g,char=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[char]));
const fmt=value=>Number(value).toLocaleString('nb-NO',{minimumFractionDigits:0,maximumFractionDigits:1});

function seriesFor(weights,participants=[]){
  const names=[...new Set([...participants.map(person=>person.display_name),...weights.map(row=>row.display_name)])].filter(name=>ELIGIBLE.includes(name));
  return names.map((name,index)=>({name,color:COLORS[index%COLORS.length],photo:PHOTOS[name],points:weights.filter(row=>row.display_name===name).map(row=>({year:Number(row.year),weight:Number(row.weight_kg)})).sort((a,b)=>a.year-b.year)}));
}

function renderSvg(series,label,{owner=null}={}){
  const data=series.flatMap(item=>item.points);
  const single=series.length===1,width=single?620:820,height=300,left=52,right=18,top=18,bottom=42,plotWidth=width-left-right,plotHeight=height-top-bottom;
  const values=data.map(item=>item.weight),floor=values.length?Math.floor(Math.min(...values)/10)*10:60,ceil=values.length?Math.ceil(Math.max(...values)/10)*10:130;
  const low=floor===ceil?floor-5:floor,high=floor===ceil?ceil+5:ceil,span=high-low||1;
  const x=year=>left+((year-YEARS[0])/(YEARS[YEARS.length-1]-YEARS[0]))*plotWidth;
  const y=weight=>top+((high-weight)/span)*plotHeight;
  const grid=Array.from({length:5},(_,index)=>{const value=high-(span/4)*index,yy=y(value);return `<path class="weight-gridline" d="M${left} ${yy.toFixed(1)}H${width-right}"/><text class="weight-axis-label" x="${left-8}" y="${(yy+4).toFixed(1)}" text-anchor="end">${fmt(value)}</text>`}).join('');
  const tickYears=single?YEARS.filter((year,index)=>index%2===0||year===YEARS.at(-1)):YEARS;
  const ticks=tickYears.map(year=>`<text class="weight-axis-label" x="${x(year).toFixed(1)}" y="${height-13}" text-anchor="middle">${year}</text>`).join('');
  const lines=series.map(item=>{
    const coords=item.points.map(point=>({x:x(point.year),y:y(point.weight),...point}));
    const path=coords.map((point,index)=>`${index?'L':'M'}${point.x.toFixed(1)} ${point.y.toFixed(1)}`).join(' ');
    return `${coords.length>1?`<path class="weight-series-line" d="${path}" stroke="${item.color}"/>`:''}${coords.map(point=>`<circle class="weight-series-hit" cx="${point.x.toFixed(1)}" cy="${point.y.toFixed(1)}" r="8" fill="none" stroke="transparent" stroke-width="42" vector-effect="non-scaling-stroke" pointer-events="stroke" tabindex="0" role="button" data-weight-name="${e(item.name)}" data-weight-year="${point.year}" data-weight-value="${point.weight}" data-weight-photo="${e(item.photo||'')}" aria-label="${e(item.name)} · ${point.year}: ${fmt(point.weight)} kilo. Trykk for stor visning"></circle><circle class="weight-series-point" cx="${point.x.toFixed(1)}" cy="${point.y.toFixed(1)}" r="6" fill="${item.color}" pointer-events="none"><title>${e(item.name)} · ${point.year}: ${fmt(point.weight)} kg</title></circle>`).join('')}`;
  }).join('');
  return `<div class="weight-chart-viewport"><svg class="weight-chart${single?' weight-chart-single':''}" viewBox="0 0 ${width} ${height}" data-weight-owner="${e(owner?.name||'')}" data-weight-owner-photo="${e(owner?.photo||'')}" role="img" aria-label="${e(label)}. Vekt i kilo fra 2015 til 2026. Trykk på grafen for stor visning."><text class="weight-unit-label" x="${left}" y="12">KG</text>${grid}${ticks}${lines}</svg></div>`;
}

export function renderGroupWeightChart(weights=[],participants=[]){
  const series=seriesFor(weights,participants);
  const chartAll=renderSvg(series,'Deltakernes vektutvikling');
  const initial=series.find(item=>item.points.length)||series[0];
  const legend=series.map(item=>{const latest=item.points.at(-1),avatar=item.photo?`<img src="${item.photo}" alt="Bilde av ${e(item.name)}" loading="lazy">`:`<span class="weight-legend-initial">${e(item.name[0])}</span>`;return `<div class="weight-legend-item"><button type="button" class="weight-legend-photo" data-weight-photo-open data-weight-name="${e(item.name)}" data-weight-photo="${e(item.photo||'')}" aria-label="Vis større bilde av ${e(item.name)}">${avatar}</button><button type="button" class="weight-legend-select" data-weight-select="${e(item.name)}" data-weight-photo="${e(item.photo||'')}" aria-pressed="${item.name===initial?.name}"><span class="weight-legend-swatch" style="--weight-color:${item.color}"></span><span><strong>${e(item.name)}</strong><small>${latest?`${latest.year} · ${fmt(latest.weight)} kg`:'Ingen måling ennå'}</small></span></button></div>`}).join('');
  const initialKey=initial?.name||'all',initialChart=initial?renderSvg([initial],`Vektgraf for ${initial.name}`,{owner:{name:initial.name,photo:initial.photo}}):chartAll;
  const variants=`<div class="weight-chart-variants" hidden><div data-weight-variant="all">${chartAll}<button type="button" class="weight-chart-expand" data-open-weight-chart>Se graf større ⤢</button></div>${series.map(item=>`<div data-weight-variant="${e(item.name)}">${renderSvg([item],`Vektgraf for ${item.name}`,{owner:{name:item.name,photo:item.photo}})}<button type="button" class="weight-chart-expand" data-open-weight-chart>Se graf og bilde større ⤢</button></div>`).join('')}</div>`;
  return `<p class="weight-mobile-prompt">Velg en deltaker for å se grafen tydelig. Trykk på bildet for å forstørre det.</p><button type="button" class="weight-chart-show-all" data-weight-show-all>Vis alle samlet</button><div class="weight-chart-legend">${legend}</div><div class="weight-chart-current" data-weight-current="${e(initialKey)}" data-weight-last-individual="${e(initialKey)}">${initialChart}<button type="button" class="weight-chart-expand" data-open-weight-chart>${initial?`Se graf og bildet av ${e(initial.name)} større ⤢`:'Se graf større ⤢'}</button></div>${variants}`;
}

export function selectWeightSeries(root,name='all'){
  const current=root?.querySelector('.weight-chart-current'),showAll=root?.querySelector('[data-weight-show-all]');
  if(name==='toggle')name=current?.dataset.weightCurrent==='all'?(current.dataset.weightLastIndividual||root?.querySelector('[data-weight-select]')?.dataset.weightSelect||'all'):'all';
  const variant=[...(root?.querySelectorAll('[data-weight-variant]')||[])].find(item=>item.dataset.weightVariant===name);
  if(!current||!variant)return;
  const active=variant.cloneNode(true);active.removeAttribute('data-weight-variant');
  current.innerHTML=active.innerHTML;current.dataset.weightCurrent=name;if(name!=='all')current.dataset.weightLastIndividual=name;
  const selected=[...root.querySelectorAll('[data-weight-select]')].find(button=>button.dataset.weightSelect===name);
  const title=name==='all'?'Vis graf og deltakerbilder større ⤢':`Se graf og bildet av ${name} større ⤢`;
  current.querySelector('[data-open-weight-chart]')?.replaceChildren(document.createTextNode(title));
  if(showAll)showAll.textContent=name==='all'?'Vis én deltaker':'Vis alle samlet';
  root.querySelectorAll('[data-weight-select]').forEach(button=>button.setAttribute('aria-pressed',String(button===selected)));
}

export function renderWeightOverview({weights=[],participants=[],isAdmin=false}={}){
  const eligible=participants.filter(person=>ELIGIBLE.includes(person.display_name));
  const adminForm=isAdmin?`<details class="weight-admin-entry"><summary>Registrer eller korriger vekt</summary><form id="weightEntry"><label>Deltaker<select name="player_id" required>${eligible.map(person=>`<option value="${e(person.id)}">${e(person.display_name)}</option>`).join('')}</select></label><label>År<select name="year" required>${YEARS.map(year=>`<option value="${year}" ${year===2026?'selected':''}>${year}</option>`).join('')}</select></label><label>Vekt i kilo<input name="weight_kg" type="number" min="30" max="250" step="0.1" inputmode="decimal" placeholder="f.eks. 84,8" required></label><button class="primary" type="submit">Lagre vekt</button></form><small>Hvis du legger inn samme deltaker og år på nytt, oppdateres målingen.</small></details>`:'';
  return `<article class="weight-overview-card"><div class="section-head"><div><span class="eyebrow">VEKT OVER TID</span><h2>Deltakernes vektutvikling</h2></div><span class="weight-start-tag">Fra 2015</span></div><p class="muted">Trykk på grafen eller et punkt for større visning, bilder og måleverdier.</p><div id="groupWeightChart">${renderGroupWeightChart(weights,eligible)}</div>${adminForm}</article>`;
}

export function renderMyWeightChart(weights=[],playerName=''){
  if(!ELIGIBLE.includes(playerName))return '';
  const person={display_name:playerName};
  const own=weights.filter(row=>row.year!=null&&row.weight_kg!=null).map(row=>({...row,display_name:playerName}));
  const photo=PHOTOS[playerName];
  return `<article class="weight-profile-card" id="profileWeightChart"><div class="section-head"><div><span class="eyebrow">PRIVAT VEKTGRAF</span><h2>Min vektutvikling</h2></div>${photo?`<button type="button" class="weight-profile-photo-button" data-weight-photo-open data-weight-name="${e(playerName)}" data-weight-photo="${e(photo)}" aria-label="Vis profilbildet av ${e(playerName)} større"><img class="weight-profile-photo" src="${photo}" alt="Bilde av ${e(playerName)}"></button>`:''}</div><p class="muted">Bare du kan se grafen. Trykk på grafen eller et punkt for større visning. Trykk på bildet for å forstørre det.</p>${own.length?`${renderSvg(seriesFor(own,[person]),`Vektgraf for ${playerName}`,{owner:{name:playerName,photo}})}<button type="button" class="weight-chart-expand" data-open-weight-chart>Se graf og bildet mitt større ⤢</button>`:'<p class="weight-empty">Vektmålingene vises her når arrangørene har lagt dem inn.</p>'}</article>`;
}

function weightPersonCard(name,photo,year,value){
  const avatar=photo?`<button type="button" class="weight-modal-photo-button" data-weight-photo-open data-weight-name="${e(name)}" data-weight-photo="${e(photo)}" aria-label="Vis større bilde av ${e(name)}"><img src="${e(photo)}" alt="Bilde av ${e(name)}"></button>`:`<span class="weight-modal-initial">${e(name?.[0]||'?')}</span>`;
  const measure=year&&value!=null?`<strong>${e(year)} · ${fmt(value)} kg</strong><small>Trykk på et annet punkt for å velge en annen måling.</small>`:'<small>Velg et punkt i grafen for å se år og vekt.</small>';
  return `<div class="weight-modal-person">${avatar}<span><b>${e(name||'Deltakernes vektutvikling')}</b>${measure}</span></div>`;
}

export function openWeightChartModal(chart,hit=null){
  if(!chart)return;
  document.querySelector('#weightChartDialog')?.remove();
  const owner=hit?{name:hit.dataset.weightName,photo:hit.dataset.weightPhoto,year:hit.dataset.weightYear,value:hit.dataset.weightValue}:{name:chart.dataset.weightOwner,photo:chart.dataset.weightOwnerPhoto};
  const source=chart.closest('#groupWeightChart,#profileWeightChart');
  const viewport=chart.closest('.weight-chart-viewport')?.cloneNode(true);
  const legend=source?.querySelector('.weight-chart-legend')?.cloneNode(true);
  const overlay=document.createElement('div');overlay.className='weight-chart-overlay';overlay.id='weightChartDialog';overlay.setAttribute('role','dialog');overlay.setAttribute('aria-modal','true');overlay.setAttribute('aria-label','Stor vektgraf');
  overlay.innerHTML=`<section class="weight-chart-dialog"><header><div><span class="eyebrow">MERÅKER CASINO · VEKT OVER TID</span><h2>${owner.name?`Vektgraf · ${e(owner.name)}`:'Deltakernes vektutvikling'}</h2></div><button type="button" class="weight-modal-close" data-weight-modal-close aria-label="Lukk graf">×</button></header><div class="weight-modal-selection">${weightPersonCard(owner.name,owner.photo,owner.year,owner.value)}</div><div class="weight-modal-chart"></div>${legend?'<h3>Deltakerbilder og siste måling</h3>':''}<div class="weight-modal-legend"></div><p class="weight-modal-hint">Dra sidelengs på mobil for å se alle årene. Trykk på et punkt for måleverdien.</p></section>`;
  if(viewport)overlay.querySelector('.weight-modal-chart').append(viewport);
  if(legend)overlay.querySelector('.weight-modal-legend').append(legend);
  document.body.append(overlay);document.body.classList.add('weight-modal-open');overlay.querySelector('[data-weight-modal-close]').focus();
  const close=()=>{overlay.remove();if(!document.querySelector('#weightPhotoDialog'))document.body.classList.remove('weight-modal-open');hit?.focus?.()};
  overlay.querySelector('[data-weight-modal-close]').onclick=close;
  overlay.addEventListener('click',event=>{if(event.target===overlay)close()});
}

export function updateWeightChartModal(hit){
  const dialog=hit?.closest('#weightChartDialog');
  if(!dialog)return;
  const {weightName:name,weightPhoto:photo,weightYear:year,weightValue:value}=hit.dataset;
  dialog.querySelector('.weight-modal-selection').innerHTML=weightPersonCard(name,photo,year,value);
  dialog.querySelector('.weight-chart-dialog h2').textContent=`Vektgraf · ${name}`;
}

export function openWeightPhotoModal(name,photo){
  if(!photo)return;
  document.querySelector('#weightPhotoDialog')?.remove();
  const overlay=document.createElement('div');overlay.className='weight-photo-overlay';overlay.id='weightPhotoDialog';overlay.setAttribute('role','dialog');overlay.setAttribute('aria-modal','true');overlay.setAttribute('aria-label',`Større bilde av ${name}`);
  overlay.innerHTML=`<section class="weight-photo-dialog"><button type="button" class="weight-modal-close" data-weight-photo-close aria-label="Lukk bilde">×</button><img src="${e(photo)}" alt="Større bilde av ${e(name)}"><strong>${e(name)}</strong></section>`;
  document.body.append(overlay);document.body.classList.add('weight-modal-open');overlay.querySelector('[data-weight-photo-close]').focus();
  const close=()=>{overlay.remove();if(!document.querySelector('#weightChartDialog'))document.body.classList.remove('weight-modal-open')};
  overlay.querySelector('[data-weight-photo-close]').onclick=close;overlay.addEventListener('click',event=>{if(event.target===overlay)close()});
}

export const weightYears=YEARS;
