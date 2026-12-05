import {renderRouletteWheel,renderRouletteBoard,bindRouletteWheel,rouletteSelectionLabel} from './roulette-wheel.js';
const escapeHtml=value=>String(value??'').replace(/[&<>"']/g,char=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[char]));
const coins=value=>Number(value||0).toLocaleString('nb-NO');
const odd=value=>value==null?'—':Number(value).toLocaleString('nb-NO',{minimumFractionDigits:0,maximumFractionDigits:2});
const outcomeText=(event,outcome)=>event.kind==='roulette'&&String(outcome?.label||'').toLocaleLowerCase('nb-NO')==='hvit'?'Rød':String(outcome?.label||'');
const manualCompetitionOpen=new Map();
let topStakeRefreshTimer=null;
const increasedStakeFeedback=new Set();

async function readRpc(supa,name,args={}){
  const {data,error}=await supa.rpc(name,args);
  if(error)throw new Error(error.message);
  return data;
}

async function readRows(supa,table,columns='*'){
  const {data,error}=await supa.from(table).select(columns);
  if(error)throw new Error(error.message);
  return data||[];
}

function statusLabel(event){
  if(event.status==='open')return event.kind==='bank'||event.kind==='duel'?'Publisert':'Betting åpen';
  if(event.status==='closed')return 'Betting stengt';
  if(event.status==='settled')return 'Oppgjort';
  return 'Kommer';
}

function teamLabel(label,members,roster){
  const ids=members.filter(member=>member.team_label===label).map(member=>String(member.player_id));
  const names=roster.filter(player=>ids.includes(String(player.id))).map(player=>player.display_name);
  return names.length?`${label} · ${names.join(', ')}`:label;
}

function topStakeCopy(summary,limit=20){
  const amount=Number(summary?.max_stake||0),count=Number(summary?.player_count||0);
  if(amount<=0)return 'Ingen har satset ennå.';
  if(amount>=limit)return count>1?`Flere spillere står på maks: ${coins(amount)} mynter.`:`Høyeste innsats hittil: ${coins(amount)} mynter (maks).`;
  return count>1?`Flere deler toppinnsatsen på ${coins(amount)} mynter.`:`Høyeste innsats hittil: ${coins(amount)} mynter.`;
}
function personalStakeCopy(amount){
  if(amount<1||amount>=15)return '';
  const lines=['Svak innsats det her …','Jaja, bli itj rik av det her akkurat …','Kanskje æ skulla tatt mæ litt sammen og betta meir?','Er det bare gutter i 30-åra her? Litt mer trøkk!'];
  return lines[Math.floor(Math.random()*lines.length)];
}

export async function renderBetting({supa,me,roster,contestRoster=roster,kind='standard'}){
  const [events,outcomes,teams,bets,totals,results]=await Promise.all([
    readRpc(supa,'list_competitions'),
    readRows(supa,'competition_outcomes'),
    readRows(supa,'competition_team_members'),
    readRows(supa,'competition_bets'),
    readRpc(supa,'public_competition_bet_totals'),
    readRows(supa,'competition_results')
  ]);
  const isAdmin=me.role==='admin';
  const shownEvents=events.filter(event=>kind==='roulette'?event.kind==='roulette':event.kind!=='roulette');
  const topStakeRows=!isAdmin&&kind==='standard'?await Promise.all(shownEvents.filter(event=>event.status==='open').map(async event=>[event.event_key,await readRpc(supa,'public_competition_top_stake',{p_event_key:event.event_key}).catch(()=>null)])):[];
  const topStakeByEvent=new Map(topStakeRows.map(([key,value])=>[key,Array.isArray(value)?value[0]:value]));
  let rouletteBets=[],rouletteTotals=[],rouletteResults=[];
  if(kind==='roulette'){
    [rouletteBets,rouletteResults]=await Promise.all([readRows(supa,'roulette_bets'),readRows(supa,'roulette_results')]);
    rouletteTotals=(await Promise.all(shownEvents.map(event=>readRpc(supa,'public_roulette_bet_totals',{p_event_key:event.event_key,p_round_number:event.roulette_round_number||1})))).flat();
  }
  let standings=[];
  let balance=null;
  if(isAdmin)standings=await readRpc(supa,'revealed_rankings');
  else balance=await readRpc(supa,'player_balance',{p_id:me.id});
  const byEvent=key=>outcomes.filter(item=>item.event_key===key).sort((a,b)=>a.sort_order-b.sort_order);
  const resultsByEvent=key=>results.filter(item=>item.event_key===key).sort((a,b)=>a.placement-b.placement);
  const ownOrAdminBets=key=>bets.filter(item=>item.event_key===key);
  const eventCard=(event,eventIndex)=>{
    const published=event.status!=='draft';
    const storedOutcomes=byEvent(event.event_key);
    const eventOutcomes=event.kind==='individual'&&event.status!=='settled'
      ?storedOutcomes.filter(outcome=>contestRoster.some(player=>player.display_name===outcome.label))
      :storedOutcomes;
    const eventTeams=teams.filter(item=>item.event_key===event.event_key);
    const eventBets=event.kind==='roulette'?rouletteBets.filter(item=>item.event_key===event.event_key&&Number(item.round_number||1)===Number(event.roulette_round_number||1)):ownOrAdminBets(event.event_key);
    const eventTotals=event.kind==='roulette'?rouletteTotals.filter(item=>item.event_key===event.event_key):totals.filter(item=>item.event_key===event.event_key);
    const used=eventBets.filter(item=>String(item.player_id)===String(me.id)).reduce((sum,item)=>sum+Number(item.stake),0);
    const stakeLimit=event.kind==='roulette'?25:Math.min(1000,Number(event.max_stake||20));
    const topStakeHint=event.status==='open'&&!isAdmin&&event.kind!=='roulette'&&topStakeByEvent.has(event.event_key)&&topStakeByEvent.get(event.event_key)?`<p class="competition-top-stake" data-top-stake-event="${escapeHtml(event.event_key)}" data-top-stake-limit="${stakeLimit}">${escapeHtml(topStakeCopy(topStakeByEvent.get(event.event_key),stakeLimit))}</p>`:'';
    const personalStakeHint=event.status==='open'&&!isAdmin&&event.kind!=='roulette'&&used>0&&used<15?`<p class="competition-stake-nudge">${escapeHtml(personalStakeCopy(used))}</p>`:'';
    const increasedStakeHint=event.status==='open'&&!isAdmin&&event.kind!=='roulette'&&increasedStakeFeedback.delete(event.event_key)?`<p class="competition-stake-success">${['Nå ble det bedre!','Flink gutt!','Der ja, nå snakker vi!','Sånn skal det låte!','Pængan må ut!','No begynne det å ligne nåkka!'][Math.floor(Math.random()*6)]}</p>`:'';
    const awardRows=[['1. plass',event.first_place_coins],['2. plass',event.second_place_coins],['3. plass',event.third_place_coins]].filter(([,amount])=>Number(amount)>0);
    const awardSummary=awardRows.length&&event.kind!=='roulette'?`<section class="competition-awards" aria-label="Premier"><h3>Premie for plassering</h3><div>${awardRows.map(([place,amount])=>`<div class="competition-award-item"><span>${place}</span><strong>${coins(amount)} <small>mynter</small></strong></div>`).join('')}</div></section>`:'';
    const competitionResults=resultsByEvent(event.event_key);
    const resultSummary=event.status==='settled'&&competitionResults.length?`<section class="competition-results" aria-label="Konkurranseresultat"><h3>Resultat i konkurransen</h3>${competitionResults.map(result=>{const outcome=eventOutcomes.find(item=>String(item.id)===String(result.outcome_id));const label=outcome?(event.kind==='team'?teamLabel(outcome.label,eventTeams,contestRoster):outcome.label):'Ukjent';const prize=Number(result.placement)===1?Number(event.first_place_coins||0):Number(result.placement)===2?Number(event.second_place_coins||0):Number(event.third_place_coins||0);return `<div class="competition-result-row place-${Number(result.placement)}"><span class="competition-result-place">${Number(result.placement)}. plass</span><strong>${escapeHtml(label)}</strong>${prize>0?`<b>${coins(prize)} <small>mynter</small></b>`:'<span class="competition-no-prize">Ingen premie</span>'}</div>`}).join('')}</section>`:'';
    const statusGroup=`<span class="competition-state ${event.status==='open'?'open':''}">${escapeHtml(statusLabel(event))}</span>`;
    const kindLabel=event.kind==='team'?'Lagøvelse':event.kind==='individual'?'Individuell':event.kind==='roulette'?'Sideaktivitet':event.kind==='duel'?'Dueller':'Bank';
    const disclosureTitle=`<summary class="competition-disclosure-summary"><span class="competition-number">${String(event.sort_order).padStart(2,'0')}</span><span class="competition-title-copy"><strong>${escapeHtml(event.title)}</strong><small>${escapeHtml(kindLabel)}</small></span>${statusGroup}<span class="competition-disclosure-chevron" aria-hidden="true">⌄</span></summary>`;
    const laterStarted=shownEvents.slice(eventIndex+1).some(next=>next.status!=='draft');
    const isExpanded=manualCompetitionOpen.has(event.event_key)?manualCompetitionOpen.get(event.event_key):!laterStarted;
    const refreshButton=`<div class="competition-refresh-row"><button type="button" class="competition-refresh refresh-view-button" data-refresh-view aria-label="Oppdater ${escapeHtml(event.title)} og saldoer" title="Oppdater betting"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M20 7v5h-5M4 17v-5h5"/><path d="M5.6 9a7 7 0 0 1 11.8-2L20 12M4 12l2.6 5a7 7 0 0 0 11.8-2"/></svg></button></div>`;
    let content='';
    if(event.kind!=='roulette'&&isAdmin){
      content+=`<p class="competition-description">${escapeHtml(event.description||'Oppgavetekst mangler – legg den inn før betting åpnes.')}</p>`;
    }else if(event.kind!=='roulette'&&published){
      content+=`<p class="competition-description">${escapeHtml(event.description)}</p>`;
    }else if(event.kind!=='roulette'){
      content+='<p class="competition-locked">🔒 Oppgaveteksten vises når arrangørene åpner betting.</p>';
    }
    if(published&&eventOutcomes.length&&event.kind!=='roulette'){
      content+='<div class="competition-odds">'+eventOutcomes.map(outcome=>{
        const shown=event.kind==='roulette'?outcomeText(event,outcome):event.kind==='team'?teamLabel(outcome.label,eventTeams,contestRoster):outcome.label;
        const total=eventTotals.find(item=>item.outcome_id===outcome.id);
        return `<div class="competition-odd"><span>${escapeHtml(shown)}${event.status==='closed'||event.status==='settled'?`<small>${coins(total?.total_stake)} mynter totalt satset på ${escapeHtml(shown)}</small>`:''}</span><b>${odd(outcome.odds)}</b></div>`;
      }).join('')+'</div>';
    }
    if(!isAdmin&&event.status==='open'&&eventOutcomes.length&&event.kind!=='roulette'){
      const openOutcomes=eventOutcomes.filter(outcome=>outcome.odds!==null);
      const ownBets=eventBets.filter(item=>String(item.player_id)===String(me.id));
      const remainingStake=Math.max(0,Math.min(stakeLimit-used,Number(balance||0)));
      content+=`${topStakeHint}${personalStakeHint}${increasedStakeHint}<form class="bet-form" data-event="${escapeHtml(event.event_key)}" data-used="${used}"><label>Velg utfall<select name="outcome" required><option value="">Velg</option>${openOutcomes.map(outcome=>`<option value="${outcome.id}">${escapeHtml(event.kind==='roulette'?outcomeText(event,outcome):event.kind==='team'?teamLabel(outcome.label,eventTeams,contestRoster):outcome.label)} · ${odd(outcome.odds)}</option>`).join('')}</select></label><label>Innsats · ${remainingStake} mynter igjen<input name="stake" type="number" min="1" max="${remainingStake}" step="1" required ${remainingStake<1?'disabled':''}></label><button class="primary" type="submit" ${remainingStake<1?'disabled':''}>Sett bet</button></form><p class="competition-limit">Maks ${stakeLimit} mynter totalt per oppgave. Bare du og administratorene ser dine bets.</p>${ownBets.length?`<div class="own-bets"><strong>Dine bets</strong>${ownBets.map(item=>{const outcome=eventOutcomes.find(row=>row.id===item.outcome_id);const label=outcome?(event.kind==='roulette'?outcomeText(event,outcome):event.kind==='team'?teamLabel(outcome.label,eventTeams,contestRoster):outcome.label):'Ukjent utfall';return `<span>${escapeHtml(label)} · ${coins(item.stake)} mynter · odds ${odd(item.odds_snapshot)}</span>`;}).join('')}</div>`:''}`;
    }
    if(event.kind==='roulette'){
      const ownRouletteBets=eventBets.filter(item=>String(item.player_id)===String(me.id));
      const adminRouletteBets=eventBets.map(item=>({...item,player_name:roster.find(player=>String(player.id)===String(item.player_id))?.display_name||'Spiller'}));
      const rouletteResult=rouletteResults.find(item=>item.event_key===event.event_key&&Number(item.round_number||1)===Number(event.roulette_round_number||1));
      content+=renderRouletteBoard({eventKey:event.event_key,status:event.status,roundNumber:event.roulette_round_number||1,isAdmin,balance,ownBets:ownRouletteBets,allBets:adminRouletteBets,totals:eventTotals,resultNumber:rouletteResult?.result_number??null});
    }
    if(isAdmin){
      const locked=event.status!=='draft'?'disabled':'';
      content+=`<details class="competition-admin-edit"><summary>Rediger oppgave, odds og premier</summary><form class="competition-config" data-event="${escapeHtml(event.event_key)}"><label>Oppgavetekst<textarea name="description" rows="3" ${locked}>${escapeHtml(event.description)}</textarea></label><div class="competition-prizes"><label>1. plass<input name="first" type="number" min="0" step="1" value="${Number(event.first_place_coins||0)}" ${locked}></label><label>2. plass<input name="second" type="number" min="0" step="1" value="${Number(event.second_place_coins||0)}" ${locked}></label><label>3. plass<input name="third" type="number" min="0" step="1" value="${Number(event.third_place_coins||0)}" ${locked}></label></div>${eventOutcomes.length&&event.kind!=='roulette'?`<div class="competition-prize-list">${eventOutcomes.map(outcome=>`<label>${escapeHtml(outcomeText(event,outcome))} · odds<input class="odds-input" type="number" min="1.01" step="0.01" data-outcome-label="${escapeHtml(outcome.label)}" value="${outcome.odds??''}" placeholder="Odds" ${locked}></label>`).join('')}</div>`:''}<button class="primary" type="submit" ${locked}>Lagre oppgave</button></form></details>`;
      if(event.kind!=='roulette'&&event.status!=='settled')content+=`<form class="competition-max-stake-form" data-event="${escapeHtml(event.event_key)}"><label>Maks innsats per deltaker · mynter<input name="max_stake" type="number" min="1" max="1000" step="1" value="${stakeLimit}" required></label><button type="submit" class="subtle">Lagre maksinnsats</button></form>`;
      if(event.kind==='individual'){
        const admins=contestRoster.filter(player=>player.role==='admin');
        if(admins.length)content+=`<details class="competition-admin-edit"><summary>Ta med arrangører som individuelle utfall</summary><form class="admin-contestants" data-event="${escapeHtml(event.event_key)}">${admins.map(player=>`<label class="admin-contestant-choice"><input type="checkbox" name="admins" value="${player.id}" data-admin-name="${escapeHtml(player.display_name)}" ${eventOutcomes.some(outcome=>outcome.label===player.display_name)?'checked':''} ${locked}><span>${escapeHtml(player.display_name)} <small>· kan velges som utøver, men får ikke konkurransepremie</small></span></label>`).join('')}<p class="muted">Når dere er med, kan spillerne også bette på dere. Standardodds settes til 2,00 og kan endres i oddslisten ovenfor.</p><button class="primary" type="submit" ${locked}>Lagre arrangørvalg</button></form></details>`;
      }
      if(event.kind==='team'){
        content+=`<details class="competition-admin-edit"><summary>Sett sammen lagene</summary><form class="team-config" data-event="${escapeHtml(event.event_key)}"><div class="competition-prize-list">${contestRoster.map(player=>{const current=eventTeams.find(member=>String(member.player_id)===String(player.id));return `<label>${escapeHtml(player.display_name)}${player.role==='admin'?' · arrangør (valgfritt)':''}<select name="${escapeHtml(player.id)}" ${locked}><option value="">Deltar ikke</option><option value="Lag 1" ${current?.team_label==='Lag 1'?'selected':''}>Lag 1</option><option value="Lag 2" ${current?.team_label==='Lag 2'?'selected':''}>Lag 2</option><option value="Lag 3" ${current?.team_label==='Lag 3'?'selected':''}>Lag 3</option></select></label>`;}).join('')}</div><p class="muted">Velg lag for dem som deltar, og «Deltar ikke» for resten. Minst én spiller må være med på hvert lag.</p><button class="primary" type="submit" ${locked}>Lagre lag</button></form></details>`;
      }
      if(event.kind==='individual'||event.kind==='team'||event.kind==='roulette'){
        content+=`<div class="competition-admin-actions">${event.status==='draft'?`<button class="primary" type="button" data-open-event="${escapeHtml(event.event_key)}">${event.kind==='roulette'?'Åpne roulette':'Åpne for betting'}</button>${event.kind!=='roulette'?'<small>Fyll inn og lagre odds for alle utfall før åpning.</small>':''}`:event.status==='open'?`<button class="subtle" type="button" data-close-event="${escapeHtml(event.event_key)}">Steng betting</button>`:event.status==='closed'?`<button class="subtle" type="button" data-reopen-event="${escapeHtml(event.event_key)}" data-can-reset="${event.kind==='individual'||event.kind==='team'}">Åpne betting igjen</button><small>Eksisterende innsatser beholdes. Dere kan også nullstille til utkast først.</small>`:''}</div>`;
        if((event.kind==='individual'||event.kind==='team')&&['open','closed','settled'].includes(event.status))content+=`<div class="competition-admin-actions"><button class="${event.status==='settled'?'danger':'subtle'}" type="button" data-reset-event="${escapeHtml(event.event_key)}" data-settled="${event.status==='settled'}">${event.status==='open'?'Steng og nullstill':event.status==='settled'?'Tilbakestill oppgjøret':'Nullstill til utkast'}</button><small>Fjerner konkurransens innsatser, gevinster og premier fra saldo, graf og historikk.</small></div>`;
        if(event.kind==='roulette'&&event.status==='settled')content+=`<div class="competition-admin-actions"><button class="primary" type="button" data-next-roulette-round="${escapeHtml(event.event_key)}">Start neste runde</button></div>`;
        if(event.status==='closed'&&event.kind==='roulette'){content+=`<form class="roulette-result-form" data-event="${escapeHtml(event.event_key)}"><h3>Registrer hjulresultatet</h3><label>Resultat fra hjulet<input name="result_number" type="number" min="0" max="36" step="1" inputmode="numeric" required readonly placeholder="Spinn hjulet først"></label><button class="primary">Gjør opp roulette</button></form>`;}else if(event.status==='closed'){
          content+=`<form class="settle-form" data-event="${escapeHtml(event.event_key)}"><h3>Registrer resultat og gjør opp</h3>${[1,2,3].map(place=>`<label>${place}. plass<select name="place${place}"><option value="">Ikke registrert</option>${eventOutcomes.map(outcome=>`<option value="${outcome.id}">${escapeHtml(event.kind==='roulette'?outcomeText(event,outcome):event.kind==='team'?teamLabel(outcome.label,eventTeams,contestRoster):outcome.label)}</option>`).join('')}</select></label>`).join('')}<button class="primary" type="submit">Bokfør premier og betting</button></form>`;
        }
      }else{
        content+=`<div class="competition-admin-actions">${event.status==='draft'?`<button class="primary" type="button" data-open-event="${escapeHtml(event.event_key)}">Publiser til spillerne</button>`:event.status==='open'?`<button class="subtle" type="button" data-close-event="${escapeHtml(event.event_key)}">Lukk aktiviteten</button>`:''}</div>`;
      }
      if(eventBets.length&&event.kind!=='roulette'){
        content+=`<details class="competition-admin-edit"><summary>Alle bets · ${eventBets.length}</summary><div class="table-wrap"><table><thead><tr><th>Spiller</th><th>Valg</th><th>Innsats</th><th>Odds</th></tr></thead><tbody>${eventBets.map(item=>{const player=roster.find(row=>String(row.id)===String(item.player_id));const outcome=eventOutcomes.find(row=>row.id===item.outcome_id);return `<tr><td>${escapeHtml(player?.display_name||'Spiller')}</td><td>${escapeHtml(outcome?outcomeText(event,outcome):'Ukjent')}</td><td>${coins(item.stake)}</td><td>${odd(item.odds_snapshot)}</td></tr>`;}).join('')}</tbody></table></div></details>`;
      }
    }
    return `<details class="competition-disclosure" data-competition-disclosure="${escapeHtml(event.event_key)}" ${isExpanded?'open':''}>${disclosureTitle}<article class="competition-card" data-kind="${escapeHtml(event.kind)}">${refreshButton}${awardSummary}${resultSummary}<div class="competition-body">${content}</div></article></details>`;
  };
  const balanceBlock=isAdmin?'':`<button type="button" class="balance-reveal betting-balance" data-balance="${Number(balance)}" aria-expanded="false"><span>DIN SALDO · TRYKK FOR Å VISE</span><strong>•••</strong><small>mynter</small></button>`;
  const rouletteEvent=shownEvents.find(event=>event.kind==='roulette');
  const wheelBlock=kind==='roulette'?renderRouletteWheel({isAdmin,status:rouletteEvent?.status||'draft'}):'';
  const adminSummary=isAdmin?`<section class="admin-betting-overview"><article><h2>Saldo og stilling · kun administratorer</h2><div class="table-wrap"><table><thead><tr><th>Plass</th><th>Deltaker</th><th>Saldo</th></tr></thead><tbody>${standings.map(row=>`<tr><td>${row.place}</td><td>${escapeHtml(row.display_name)}</td><td>${coins(row.balance)} mynter</td></tr>`).join('')}</tbody></table></div></article></section>`:'';
  const freeBetForm=isAdmin&&kind==='standard'?`<article class="freebet-create"><h2>Legg til Free betting</h2><p>Opprett så mange ekstra spill som dere trenger. Oddsen kan fylles inn før publisering.</p><form id="freeBetCreate"><label>Overskrift<input name="title" maxlength="100" required></label><label>Oppgavetekst<textarea name="description" rows="3" required></textarea></label><label>Type<select name="kind"><option value="individual">Individuell</option><option value="team">Lag</option></select></label><button class="primary">Opprett Free betting</button></form></article>`:'';
  return `${wheelBlock}<div class="page-heading betting-heading"><div><span class="eyebrow">SPILLEROMMET</span><h1>${kind==='roulette'?'Roulett':'Helgens oppgaver'}</h1><p>${kind==='roulette'?'Plasser innsatsen på roulettebordet når arrangørene åpner en runde.':'Velg oppgave og se maksinnsatsen før du better.'}</p></div>${balanceBlock}</div><div class="betting-privacy hint"><strong>${isAdmin?'Arrangørvisning':'Spillervisning'}:</strong> ${isAdmin?'Du og Daniel kan se saldoer og alle bets.':'Du ser bare din egen saldo og dine egne bets.'} Etter stenging vises samlet innsats per utfall.</div><div class="competition-list">${shownEvents.map(eventCard).join('')}</div>${freeBetForm}${adminSummary}`;
}

export function bindBetting({supa,me,refresh,notify,kind='standard'}){
  if(topStakeRefreshTimer){clearInterval(topStakeRefreshTimer);topStakeRefreshTimer=null;}
  if(kind==='standard')topStakeRefreshTimer=setInterval(async()=>{
    const nodes=[...document.querySelectorAll('[data-top-stake-event]')];
    if(!nodes.length){clearInterval(topStakeRefreshTimer);topStakeRefreshTimer=null;return;}
    await Promise.all(nodes.map(async node=>{try{const result=await readRpc(supa,'public_competition_top_stake',{p_event_key:node.dataset.topStakeEvent});node.textContent=topStakeCopy(Array.isArray(result)?result[0]:result,Number(node.dataset.topStakeLimit||20))}catch(_){}}));
  },5000);
  document.querySelectorAll('[data-competition-disclosure]').forEach(details=>details.addEventListener('toggle',()=>manualCompetitionOpen.set(details.dataset.competitionDisclosure,details.open)));
  if(kind==='roulette')bindRouletteWheel({onResult:({number})=>{const input=document.querySelector('.roulette-result-form input[name=result_number]');if(input){input.value=String(number);input.dispatchEvent(new Event('input',{bubbles:true}));input.dispatchEvent(new Event('change',{bubbles:true}));}}});
  const run=async(action,button=null)=>{const original=button?.textContent;if(button){button.disabled=true;button.textContent='Jobber …';}try{await action();await refresh();notify('Oppdatert.');}catch(error){const message=/column .*competition_event_key.* does not exist|Could not find the .*competition_event_key/i.test(error.message)?'Kjør SQL-oppdateringen for konkurransehistorikk i Supabase før du nullstiller: migrations/2026-11-27-competition-ledger-reset.sql.':error.message;notify(message,true);if(button){button.disabled=false;button.textContent=original;}}};
  document.querySelectorAll('[data-roulette-bet-panel]').forEach(panel=>{
    let denomination=5,placements=[];
    const fields=[...panel.querySelectorAll('[data-roulette-selection]')],chips=[...panel.querySelectorAll('[data-roulette-denom]')],totalEl=panel.querySelector('[data-roulette-total]'),submit=panel.querySelector('[data-roulette-submit]'),undo=panel.querySelector('[data-roulette-undo]'),clear=panel.querySelector('[data-roulette-clear]'),notice=panel.querySelector('[data-roulette-notice]');
    const cap=Math.max(0,Number(panel.dataset.balance));
    const total=()=>placements.reduce((sum,item)=>sum+item.stake,0);
    const update=()=>{const sum=total(),bySelection=new Map();for(const item of placements)bySelection.set(item.selection,(bySelection.get(item.selection)||0)+item.stake);for(const field of fields){const amount=bySelection.get(field.dataset.rouletteSelection)||0,marker=field.querySelector('[data-roulette-marker]');field.classList.toggle('roulette-has-chip',amount>0);if(marker){marker.hidden=!amount;marker.textContent=amount;}}if(totalEl)totalEl.textContent=`${sum} mynter plassert · ${Math.max(0,cap-sum)} mynter igjen`;if(submit){submit.disabled=sum===0;submit.textContent=sum?`Bekreft innsats · ${sum} mynter`:'Bekreft innsats';}if(undo)undo.disabled=!placements.length;if(clear)clear.disabled=!placements.length;};
    chips.forEach(chip=>chip.addEventListener('click',()=>{denomination=Number(chip.dataset.rouletteDenom);chips.forEach(other=>other.setAttribute('aria-pressed',String(other===chip)));}));
    fields.forEach(field=>field.addEventListener('click',()=>{if(total()+denomination>cap){if(notice)notice.textContent=`Du har ${Math.max(0,cap-total())} mynter igjen på saldoen.`;return;}placements.push({selection:field.dataset.rouletteSelection,stake:denomination});if(notice)notice.textContent='';update();}));
    undo?.addEventListener('click',()=>{placements.pop();update();});clear?.addEventListener('click',()=>{placements=[];update();});
    submit?.addEventListener('click',()=>run(async()=>{const {error}=await supa.rpc('place_roulette_bets',{p_event_key:panel.dataset.event,p_bets:placements});if(error)throw error;}));
    update();
  });
  document.querySelectorAll('.balance-reveal').forEach(button=>button.addEventListener('click',()=>{
    const show=button.getAttribute('aria-expanded')!=='true';
    button.setAttribute('aria-expanded',String(show));
    button.querySelector('span').textContent=show?'DIN SALDO · TRYKK FOR Å SKJULE':'DIN SALDO · TRYKK FOR Å VISE';
    button.querySelector('strong').textContent=show?coins(button.dataset.balance):'•••';
  }));
  const freeBetForm=document.querySelector('#freeBetCreate');if(freeBetForm)freeBetForm.onsubmit=event=>{event.preventDefault();const data=new FormData(freeBetForm);run(()=>supa.rpc('admin_create_free_bet',{p_title:data.get('title'),p_description:data.get('description'),p_kind:data.get('kind')}).then(({error})=>{if(error)throw error;}));};
  document.querySelectorAll('.bet-form').forEach(form=>form.addEventListener('submit',event=>{
    event.preventDefault();
    const data=new FormData(form);
    const hadPriorStake=Number(form.dataset.used||0)>0;
    run(async()=>{const {error}=await supa.rpc('place_competition_bet',{p_event_key:form.dataset.event,p_outcome_id:data.get('outcome'),p_stake:Number(data.get('stake'))});if(error)throw error;if(hadPriorStake)increasedStakeFeedback.add(form.dataset.event);});
  }));
  document.querySelectorAll('.competition-config').forEach(form=>form.addEventListener('submit',event=>{
    event.preventDefault();
    const data=new FormData(form);
    run(async()=>{
      const {error}=await supa.rpc('admin_update_competition_details',{p_event_key:form.dataset.event,p_description:data.get('description'),p_first:Number(data.get('first')),p_second:Number(data.get('second')),p_third:Number(data.get('third'))});
      if(error)throw error;
      const outcomes=[...form.querySelectorAll('.odds-input')].map(input=>({label:input.dataset.outcomeLabel,odds:input.value===''?null:Number(input.value)}));
      if(outcomes.length){const result=await supa.rpc('admin_set_competition_odds',{p_event_key:form.dataset.event,p_outcomes:outcomes});if(result.error)throw result.error;}
    });
  }));
  document.querySelectorAll('.competition-max-stake-form').forEach(form=>form.addEventListener('submit',event=>{
    event.preventDefault();
    const data=new FormData(form);
    run(()=>supa.rpc('admin_set_competition_max_stake',{p_event_key:form.dataset.event,p_max_stake:Number(data.get('max_stake'))}).then(({error})=>{if(error)throw error;}));
  }));
  document.querySelectorAll('.admin-contestants').forEach(form=>form.addEventListener('submit',event=>{
    event.preventDefault();
    const p_admin_ids=[...form.querySelectorAll('input[name="admins"]:checked')].map(input=>input.value);
    run(()=>supa.rpc('admin_set_competition_admins',{p_event_key:form.dataset.event,p_admin_ids}).then(({error})=>{if(error)throw error;}));
  }));
  document.querySelectorAll('.team-config').forEach(form=>form.addEventListener('submit',event=>{
    event.preventDefault();
    const assignments=[...new FormData(form).entries()].filter(([,team])=>team).map(([player,team])=>({player_id:player,team_label:team}));
    run(async()=>{const {error}=await supa.rpc('admin_set_competition_teams',{p_event_key:form.dataset.event,p_assignments:assignments});if(error)throw error;});
  }));
  document.querySelectorAll('[data-open-event]').forEach(button=>button.addEventListener('click',()=>{
    const card=button.closest('.competition-card'),config=card?.querySelector('.competition-config'),maxStakeForm=card?.querySelector('.competition-max-stake-form'),odds=[...(card?.querySelectorAll('.odds-input')||[])],adminForm=card?.querySelector('.admin-contestants'),chosenAdmins=new Set([...(adminForm?.querySelectorAll('input[name="admins"]:checked')||[])].map(field=>field.dataset.adminName)),adminNames=new Set([...(adminForm?.querySelectorAll('input[name="admins"]')||[])].map(field=>field.dataset.adminName)),requiredOdds=odds.filter(input=>!adminNames.has(input.dataset.outcomeLabel)||chosenAdmins.has(input.dataset.outcomeLabel)),teamForm=card?.querySelector('.team-config');
    if(requiredOdds.length&&requiredOdds.some(input=>input.value===''||Number(input.value)<=1)){notify('Legg inn gyldige odds for alle utfall før åpning.',true);card.querySelector('.competition-admin-edit')?.setAttribute('open','');return;}
    run(async()=>{
      if(maxStakeForm){const data=new FormData(maxStakeForm),savedLimit=await supa.rpc('admin_set_competition_max_stake',{p_event_key:button.dataset.openEvent,p_max_stake:Number(data.get('max_stake'))});if(savedLimit.error)throw savedLimit.error;}
      if(adminForm&&[...adminForm.querySelectorAll('input[name="admins"]')].some(field=>field.checked!==field.defaultChecked)){
        const p_admin_ids=[...adminForm.querySelectorAll('input[name="admins"]:checked')].map(field=>field.value);
        const savedAdmins=await supa.rpc('admin_set_competition_admins',{p_event_key:button.dataset.openEvent,p_admin_ids});if(savedAdmins.error)throw savedAdmins.error;
      }
      if(config){
        const data=new FormData(config),savedDetails=await supa.rpc('admin_update_competition_details',{p_event_key:button.dataset.openEvent,p_description:data.get('description'),p_first:Number(data.get('first')),p_second:Number(data.get('second')),p_third:Number(data.get('third'))});if(savedDetails.error)throw savedDetails.error;
        const outcomes=requiredOdds.map(input=>({label:input.dataset.outcomeLabel,odds:Number(input.value)}));
        if(outcomes.length){const savedOdds=await supa.rpc('admin_set_competition_odds',{p_event_key:button.dataset.openEvent,p_outcomes:outcomes});if(savedOdds.error)throw savedOdds.error;}
      }
      if(teamForm){const assignments=[...new FormData(teamForm).entries()].filter(([,team])=>team).map(([player_id,team_label])=>({player_id,team_label}));const savedTeams=await supa.rpc('admin_set_competition_teams',{p_event_key:button.dataset.openEvent,p_assignments:assignments});if(savedTeams.error)throw savedTeams.error;}
      const {error}=await supa.rpc('admin_set_competition_state',{p_event_key:button.dataset.openEvent,p_open:true});if(error)throw error;
    },button);
  }));
  document.querySelectorAll('[data-close-event]').forEach(button=>button.addEventListener('click',()=>run(async()=>{
    const {error}=await supa.rpc('admin_set_competition_state',{p_event_key:button.dataset.closeEvent,p_open:false});if(error)throw error;
  })));
  document.querySelectorAll('[data-reopen-event]').forEach(button=>button.addEventListener('click',()=>{
    if(button.dataset.canReset==='true'){
      if(!confirm('Åpne bettingen igjen med eksisterende innsatser?')){
        if(!confirm('Vil dere heller nullstille til utkast? Dette fjerner alle innsatser og konkurranseresultater for denne oppgaven.'))return;
        run(async()=>{const schemaCheck=await supa.from('ledger').select('competition_event_key').limit(0);if(schemaCheck.error)throw new Error('Kjør SQL-oppdateringen for konkurransehistorikk i Supabase før du nullstiller.');const {error}=await supa.rpc('admin_reset_competition',{p_event_key:button.dataset.reopenEvent});if(error)throw error;},button);
        return;
      }
    }else if(!confirm('Åpne bettingen igjen? Innsatser som allerede er lagt inn, beholdes.'))return;
    run(async()=>{const {error}=await supa.rpc('admin_set_competition_state',{p_event_key:button.dataset.reopenEvent,p_open:true});if(error)throw error;},button);
  }));
  document.querySelectorAll('[data-reset-event]').forEach(button=>button.addEventListener('click',()=>{
    const message='Nullstille denne konkurransen? Konkurransens innsatser, gevinster og premier fjernes fra saldoene og transaksjonshistorikken. Grafen oppdateres tilsvarende, bets og resultater slettes, og oppgaven settes tilbake til utkast. Andre konkurransers transaksjoner beholdes.';
    if(!confirm(message))return;
    run(async()=>{const schemaCheck=await supa.from('ledger').select('competition_event_key').limit(0);if(schemaCheck.error)throw new Error('Kjør SQL-oppdateringen for konkurransehistorikk i Supabase før du nullstiller: migrations/2026-11-27-competition-ledger-reset.sql.');const {error}=await supa.rpc('admin_reset_competition',{p_event_key:button.dataset.resetEvent});if(error)throw error;},button);
  }));
  document.querySelectorAll('.roulette-result-form').forEach(form=>form.onsubmit=event=>{event.preventDefault();const data=new FormData(form);run(()=>supa.rpc('admin_settle_roulette_number',{p_event_key:form.dataset.event,p_result_number:Number(data.get('result_number'))}).then(({error})=>{if(error)throw error;}));});
  document.querySelectorAll('[data-next-roulette-round]').forEach(button=>button.addEventListener('click',()=>run(()=>supa.rpc('admin_start_next_roulette_round',{p_event_key:button.dataset.nextRouletteRound}).then(({error})=>{if(error)throw error;}))));
  document.querySelectorAll('.settle-form').forEach(form=>form.addEventListener('submit',event=>{
    event.preventDefault();
    const data=new FormData(form);
    const results=[1,2,3].map(place=>({outcome_id:data.get(`place${place}`),placement:place})).filter(item=>item.outcome_id);
    if(!results.length){notify('Velg minst én plassering.',true);return;}
    if(!confirm('Dette bokfører premier og bet-oppgjør til myntsaldoene. Fortsette?'))return;
    run(async()=>{const {error}=await supa.rpc('admin_settle_competition',{p_event_key:form.dataset.event,p_results:results});if(error)throw error;});
  }));
}
