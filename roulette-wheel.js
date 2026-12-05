const order=[0,32,15,19,4,21,2,25,17,34,6,27,13,36,11,30,8,23,10,5,24,16,33,1,20,14,31,9,22,18,29,7,28,12,35,3,26];
const reds=new Set([1,3,5,7,9,12,14,16,18,19,21,23,25,27,30,32,34,36]);
const pocketColor=n=>n===0?'green':reds.has(n)?'red':'black';
const colorName={green:'Grønn',red:'Rød',black:'Svart'};
const step=2*Math.PI/order.length;
const esc=value=>String(value??'').replace(/[&<>"']/g,char=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[char]));

export function rouletteSelectionLabel(selection){
  if(selection.startsWith('number:'))return `Tall ${selection.slice(7)}`;
  if(selection.startsWith('dozen:'))return `${selection.slice(6)}. dusin`;
  if(selection.startsWith('column:'))return `Kolonne ${selection.slice(7)}`;
  return ({red:'Rød',black:'Svart',even:'Partall',odd:'Oddetall',low:'1–18',high:'19–36'})[selection]||selection;
}

function selectionWins(selection,result){
  const reds=new Set([1,3,5,7,9,12,14,16,18,19,21,23,25,27,30,32,34,36]);
  const n=Number(result);
  if(selection.startsWith('number:'))return n===Number(selection.slice(7));
  if(selection==='red')return reds.has(n);
  if(selection==='black')return n>0&&!reds.has(n);
  if(selection==='even')return n>0&&n%2===0;
  if(selection==='odd')return n>0&&n%2===1;
  if(selection==='low')return n>=1&&n<=18;
  if(selection==='high')return n>=19&&n<=36;
  if(selection.startsWith('dozen:')){const d=Number(selection.slice(6));return n>=1+(d-1)*12&&n<=d*12;}
  if(selection.startsWith('column:'))return n>0&&n%3===Number(selection.slice(7))%3;
  return false;
}

export function renderRouletteBoard({eventKey,status,roundNumber=1,isAdmin,balance=0,ownBets=[],allBets=[],totals=[],resultNumber=null}){
  const preview=status==='draft';
  const redSet=new Set([1,3,5,7,9,12,14,16,18,19,21,23,25,27,30,32,34,36]);
  const numberCell=(number)=>`<button class="roulette-board-cell ${number===0?'roulette-green':redSet.has(number)?'roulette-red':'roulette-black'}" type="button" ${preview?'disabled':''} data-roulette-selection="number:${number}" aria-label="Tall ${number}, odds 35 til 1"><span>${number}</span><small>35:1</small><b class="roulette-chip-marker" data-roulette-marker hidden></b></button>`;
  const selectionCell=(selection,label,odds,extra='')=>`<button class="roulette-board-cell roulette-outside ${extra}" type="button" ${preview?'disabled':''} data-roulette-selection="${selection}" aria-label="${label}, odds ${odds} til 1"><span>${label}</span><small>${odds}:1</small><b class="roulette-chip-marker" data-roulette-marker hidden></b></button>`;
  const rows=[3,2,1].map(start=>Array.from({length:12},(_,i)=>start+3*i));
  const table=`<div class="roulette-board-grid"><div class="roulette-number-row roulette-zero-row">${numberCell(0)}<span class="roulette-board-blank"></span></div>${rows.map((row,index)=>`<div class="roulette-number-row">${row.map(numberCell).join('')}${selectionCell(`column:${3-index}`,`Kol. ${3-index}`,'2','roulette-column')}</div>`).join('')}<div class="roulette-dozens">${[1,2,3].map(n=>selectionCell(`dozen:${n}`,`${n===1?'1–12':n===2?'13–24':'25–36'}`,'2')).join('')}</div><div class="roulette-outside-grid">${[['low','1–18'],['even','Partall'],['red','Rød'],['black','Svart'],['odd','Oddetall'],['high','19–36']].map(([code,label])=>selectionCell(code,label,'1',code==='red'?'roulette-red':code==='black'?'roulette-black':'')).join('')}</div></div>`;
  if(preview)return `<section class="roulette-bet-panel roulette-preview"><div class="roulette-bet-heading"><div><span class="eyebrow">EUROPEISK ROULETTE · FORHÅNDSVISNING</span><h3>Spillbordet</h3></div><strong>Ikke åpnet</strong></div><p class="roulette-bet-explainer">Du kan se hvordan spillet fungerer. Når Kristian eller Daniel åpner en runde, kan du plassere så mye du vil på tall, farger og felt, begrenset av saldoen din.</p><div class="roulette-table-scroll">${table}</div><p class="competition-limit">0 er grønn. Rød eller svart gir 1:1, enkeltall gir 35:1. Ingen innsatser eller spinn er mulig før arrangørene åpner.</p></section>`;
  const settled=status==='settled'&&resultNumber!==null;
  const winningBets=settled?ownBets.filter(b=>selectionWins(b.selection,resultNumber)):[];
  const totalStake=ownBets.reduce((sum,b)=>sum+Number(b.stake),0);
  const payout=winningBets.reduce((sum,b)=>sum+Number(b.stake)*(Number(b.odds_snapshot)+1),0);
  const personal=ownBets.length?`<details class="roulette-bet-details" ${settled?'open':''}><summary>Dine innsatser · ${ownBets.length}</summary><div>${settled?ownBets.map(b=>{const won=selectionWins(b.selection,resultNumber),credit=won?Number(b.stake)*(Number(b.odds_snapshot)+1):0;return `<p class="roulette-bet-outcome ${won?'won':'lost'}"><strong>${won?'VINNER':'Ingen gevinst'}</strong> · ${esc(rouletteSelectionLabel(b.selection))} · ${Number(b.stake)} satset${won?` · ${credit} mynter utbetalt`:''}</p>`;}).join('')+`<p class="roulette-bet-total">Totalt: ${payout} mynter utbetalt · ${payout-totalStake>=0?'+':''}${payout-totalStake} mynter netto</p>`:ownBets.map(b=>`<p>${esc(rouletteSelectionLabel(b.selection))} · ${Number(b.stake)} mynter · odds ${Number(b.odds_snapshot)}:1</p>`).join('')}</div></details>`:'';
  const publicTotals=totals.length?`<details class="roulette-bet-details" open><summary>Anonyme summer per felt</summary><div>${totals.map(row=>`<p>${esc(rouletteSelectionLabel(row.selection))} · ${Number(row.total_stake)} mynter</p>`).join('')}</div></details>`:'';
  const adminView=isAdmin&&allBets.length?`<details class="roulette-bet-details"><summary>Spillernes innsatser · kun arrangører (${allBets.length})</summary><div>${allBets.map(b=>`<p>${esc(b.player_name||'Spiller')} · ${esc(rouletteSelectionLabel(b.selection))} · ${Number(b.stake)} mynter</p>`).join('')}</div></details>`:'';
  const result=settled?`<section class="roulette-result-public"><span class="eyebrow">RUNDE ${Number(roundNumber)} · RESULTAT</span><strong class="roulette-result-number ${pocketColor(Number(resultNumber))}">${colorName[pocketColor(Number(resultNumber))]} ${Number(resultNumber)}</strong><p class="roulette-result-payout">${winningBets.length?`Du vant på ${winningBets.map(b=>esc(rouletteSelectionLabel(b.selection))).join(', ')}! Du får ${payout} mynter tilbake.`:ownBets.length?'Ingen av innsatsene dine traff denne gangen.':'Runden er ferdig.'}</p></section>`:'';
  let betPanel='';
  if(status==='open'&&!isAdmin){
    betPanel=`<section class="roulette-bet-panel" data-roulette-bet-panel data-event="${esc(eventKey)}" data-balance="${Math.max(0,Number(balance))}"><div class="roulette-bet-heading"><div><span class="eyebrow">RUNDE ${Number(roundNumber)} · SPILLEBORDET</span><h3>Plasser innsatsen</h3></div><strong>Ingen fast maksgrense</strong></div><p class="roulette-bet-explainer">Velg en sjetong, og trykk på ett eller flere felt. Du kan satse opptil saldoen din. Innsatsene er private fram til bettingen stenges.</p><div class="roulette-chips" role="group" aria-label="Velg sjetong">${[1,5,10,25].map((value,i)=>`<button type="button" data-roulette-denom="${value}" aria-pressed="${i===1}">${value}</button>`).join('')}</div><div class="roulette-table-scroll">${table}</div><div class="roulette-bet-footer"><span data-roulette-total>0 mynter plassert · ${Math.max(0,Number(balance))} mynter igjen</span><div class="roulette-bet-actions"><button type="button" data-roulette-undo disabled>Angre</button><button type="button" data-roulette-clear disabled>Tøm</button><button type="button" class="primary" data-roulette-submit disabled>Bekreft innsats</button></div></div><p class="roulette-bet-notice" data-roulette-notice role="status"></p></section>${personal}`;
  }else if(status==='closed'||status==='settled')betPanel=`${result}${publicTotals}${personal}`;
  return `${betPanel}${adminView}`;
}

export function renderRouletteWheel({isAdmin,status}){
  let message='Hjulet er klart. Arrangørene starter spinnet når de er klare.';
  let buttonLabel='Spinn hjulet';
  let canSpin=isAdmin&&status==='closed';
  if(status==='draft')message=isAdmin?'Publiser roulette-betting først. Spinn blir tilgjengelig etter at bettingen er stengt.':'Roulette åpner når arrangørene gjør klart spillet.';
  else if(status==='open')message=isAdmin?'Betting er åpen. Steng betting før hjulet spinnes.':'Betting er åpen. Hjulet spinnes når arrangørene stenger bettingen.';
  else if(status==='settled')message='Roulette-runden er gjort opp.';
  else if(status==='closed'&&!isAdmin)message='Betting er stengt. Arrangørene starter hjulet når de er klare.';
  if(isAdmin&&status!=='closed')buttonLabel=status==='settled'?'Runden er gjort opp':'Spinn blir tilgjengelig når bettingen er stengt';
  return `<section class="casino-wheel-card" aria-labelledby="rouletteWheelTitle"><header class="casino-wheel-heading"><div><span class="eyebrow">EUROPEISK ROULETTE · 0–36</span><h2 id="rouletteWheelTitle">Roulette på storskjerm</h2></div><button class="casino-wheel-fullscreen" type="button" data-wheel-fullscreen>Vis i fullskjerm</button></header><div class="casino-wheel-content"><div class="casino-wheel-stage"><canvas class="casino-wheel-canvas" width="640" height="640" role="img" aria-label="Europeisk roulettehjul med 37 nummer"></canvas><span class="casino-wheel-pointer" aria-hidden="true"></span><span class="casino-wheel-hub" aria-hidden="true">M</span></div><div class="casino-wheel-controls"><p class="casino-wheel-result" data-wheel-result role="status" aria-live="polite">Hjulet er klart for spinn.</p><p class="casino-wheel-message" data-wheel-message>${message}</p>${isAdmin?`<button class="casino-wheel-spin" type="button" data-wheel-spin ${canSpin?'':'disabled'}>${buttonLabel}</button>`:''}<p class="casino-wheel-note">Vanlig europeisk roulette: 0 er grønn, og 1–36 er røde eller svarte.</p></div></div></section>`;
}

export function bindRouletteWheel({onResult=()=>{}}={}){
  const canvas=document.querySelector('.casino-wheel-canvas');
  if(!canvas)return;
  const ctx=canvas.getContext('2d');
  if(!ctx)return;
  let rotation=0,busy=false;
  const full=2*Math.PI;
  function draw(angle,ballAngle,ballRadius){
    ctx.clearRect(0,0,640,640);ctx.save();ctx.translate(320,320);
    const ring=(radius,fill,stroke,width)=>{ctx.beginPath();ctx.arc(0,0,radius,0,full);ctx.fillStyle=fill;ctx.fill();ctx.strokeStyle=stroke;ctx.lineWidth=width;ctx.stroke();};
    const rim=ctx.createLinearGradient(-240,-250,230,240);
    for(const [offset,shade] of [[0,'#f7dfaa'],[.32,'#957444'],[.52,'#e2bd7e'],[.82,'#745731'],[1,'#caa873']])rim.addColorStop(offset,shade);
    ring(311,rim,'#352918',4);ring(294,'#171e19','#f0d093',3);ring(276,'#26231a','#8f754f',2);
    const colors={red:'#a44942',black:'#272e28',green:'#378058'};
    for(const [i,n] of order.entries()){
      const a=angle+i*step-Math.PI/2;ctx.beginPath();ctx.arc(0,0,271,a-step/2,a+step/2);ctx.arc(0,0,176,a+step/2,a-step/2,true);ctx.closePath();ctx.fillStyle=colors[pocketColor(n)];ctx.fill();ctx.strokeStyle='#c7a971';ctx.lineWidth=1.5;ctx.stroke();ctx.save();ctx.rotate(a+Math.PI/2);ctx.fillStyle='#fff4d8';ctx.font='bold 22px Georgia';ctx.textAlign='center';ctx.textBaseline='middle';ctx.fillText(n,0,-232);ctx.restore();
    }
    ring(175,'#182b21','#c0a06b',4);ring(153,'#293f30','#746145',2);
    if(ballAngle!==undefined){ctx.beginPath();ctx.arc(Math.cos(ballAngle)*ballRadius,Math.sin(ballAngle)*ballRadius,9,0,full);ctx.fillStyle='#fff3d8';ctx.shadowColor='#000';ctx.shadowBlur=8;ctx.fill();}
    ctx.restore();
  }
  function randomPocket(){const value=new Uint32Array(1),limit=2**32-(2**32%37);do{crypto.getRandomValues(value);}while(value[0]>=limit);return value[0]%37;}
  function animate(outcome){const target=(full-order.indexOf(outcome)*step)%full,start=rotation,travel=5*full+(target-start+full)%full,duration=matchMedia('(prefers-reduced-motion: reduce)').matches?0:6000;return new Promise(resolve=>{const began=performance.now();function frame(now){const progress=duration?Math.min(Math.max((now-began)/duration,0),1):1,eased=1-(1-progress)**3;draw(start+travel*eased,-Math.PI/2+5*full*(1-eased),284-78*progress);if(progress<1)requestAnimationFrame(frame);else{rotation=target;resolve();}}requestAnimationFrame(frame);});}
  draw(0);
  const fullScreenButton=document.querySelector('[data-wheel-fullscreen]');
  fullScreenButton?.addEventListener('click',async()=>{const panel=document.querySelector('.casino-wheel-card');if(document.fullscreenElement)await document.exitFullscreen?.();else await panel?.requestFullscreen?.();});
  const spinButton=document.querySelector('[data-wheel-spin]');
  spinButton?.addEventListener('click',async()=>{
    if(busy||spinButton.disabled)return;
    busy=true;spinButton.disabled=true;spinButton.textContent='Hjulet spinner …';
    const outcome=randomPocket();
    const result=document.querySelector('[data-wheel-result]');
    if(result)result.textContent='Innsatsene er låst. Hjulet spinner …';
    await animate(outcome);
    const color=pocketColor(outcome),label=`${colorName[color]} ${outcome}`;
    if(result)result.textContent=`${label} · bruk dette utfallet i oppgjøret`;
    const message=document.querySelector('[data-wheel-message]');if(message)message.textContent='Spinnet er tilfeldig, med like stor sjanse for hvert av de 37 feltene.';
    spinButton.textContent='Spinnet er klart · gjør opp runden';spinButton.disabled=true;busy=false;
    onResult({number:outcome,color,label});
  });
}
