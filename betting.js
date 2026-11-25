const escapeHtml=value=>String(value??'').replace(/[&<>"']/g,char=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[char]));
const coins=value=>Number(value||0).toLocaleString('nb-NO');
const odd=value=>value==null?'—':Number(value).toLocaleString('nb-NO',{minimumFractionDigits:0,maximumFractionDigits:2});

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
  if(event.status==='closed')return 'Stengt · anonyme summer';
  if(event.status==='settled')return 'Oppgjort';
  return 'Kommer';
}

function teamLabel(label,members,roster){
  const ids=members.filter(member=>member.team_label===label).map(member=>String(member.player_id));
  const names=roster.filter(player=>ids.includes(String(player.id))).map(player=>player.display_name);
  return names.length?`${label} · ${names.join(', ')}`:label;
}

export async function renderBetting({supa,me,roster,kind='standard'}){
  const [events,outcomes,teams,bets,totals]=await Promise.all([
    readRpc(supa,'list_competitions'),
    readRows(supa,'competition_outcomes'),
    readRows(supa,'competition_team_members'),
    readRows(supa,'competition_bets'),
    readRpc(supa,'public_competition_bet_totals')
  ]);
  const isAdmin=me.role==='admin';
  const shownEvents=events.filter(event=>kind==='roulette'?event.kind==='roulette':event.kind!=='roulette');
  let standings=[];
  let balance=null;
  if(isAdmin)standings=await readRpc(supa,'revealed_rankings');
  else balance=await readRpc(supa,'player_balance',{p_id:me.id});
  const byEvent=key=>outcomes.filter(item=>item.event_key===key).sort((a,b)=>a.sort_order-b.sort_order);
  const ownOrAdminBets=key=>bets.filter(item=>item.event_key===key);
  const eventCard=event=>{
    const published=event.status!=='draft';
    const eventOutcomes=byEvent(event.event_key);
    const eventTeams=teams.filter(item=>item.event_key===event.event_key);
    const eventBets=ownOrAdminBets(event.event_key);
    const eventTotals=totals.filter(item=>item.event_key===event.event_key);
    const used=eventBets.filter(item=>String(item.player_id)===String(me.id)).reduce((sum,item)=>sum+Number(item.stake),0);
    const stakeLimit=event.kind==='roulette'?25:20;
    const title=`<div class="competition-title"><span class="competition-number">${String(event.sort_order).padStart(2,'0')}</span><div><h2>${escapeHtml(event.title)}</h2><small>${escapeHtml(event.kind==='team'?'Lagøvelse':event.kind==='individual'?'Individuell':event.kind==='roulette'?'Sideaktivitet':event.kind==='duel'?'Dueller':'Bank')}</small></div><span class="competition-state ${event.status==='open'?'open':''}">${escapeHtml(statusLabel(event))}</span></div>`;
    let content='';
    if(isAdmin){
      content+=`<p class="competition-description">${escapeHtml(event.description||'Oppgavetekst mangler – legg den inn før betting åpnes.')}</p>`;
    }else if(published){
      content+=`<p class="competition-description">${escapeHtml(event.description)}</p>`;
    }else{
      content+='<p class="competition-locked">🔒 Oppgaveteksten vises når arrangørene åpner betting.</p>';
    }
    if(published&&eventOutcomes.length){
      content+='<div class="competition-odds">'+eventOutcomes.map(outcome=>{
        const shown=event.kind==='team'?teamLabel(outcome.label,eventTeams,roster):outcome.label;
        const total=eventTotals.find(item=>item.outcome_id===outcome.id);
        return `<div class="competition-odd"><span>${escapeHtml(shown)}${event.status==='closed'||event.status==='settled'?`<small>${coins(total?.total_stake)} mynter anonymt</small>`:''}</span><b>${odd(outcome.odds)}</b></div>`;
      }).join('')+'</div>';
    }
    if(!isAdmin&&event.status==='open'&&eventOutcomes.length){
      const openOutcomes=eventOutcomes.filter(outcome=>outcome.odds!==null);
      const ownBets=eventBets.filter(item=>String(item.player_id)===String(me.id));
      content+=`<form class="bet-form" data-event="${escapeHtml(event.event_key)}"><label>Velg utfall<select name="outcome" required><option value="">Velg</option>${openOutcomes.map(outcome=>`<option value="${outcome.id}">${escapeHtml(event.kind==='team'?teamLabel(outcome.label,eventTeams,roster):outcome.label)} · ${odd(outcome.odds)}</option>`).join('')}</select></label><label>Innsats · ${stakeLimit-used} mynter igjen<input name="stake" type="number" min="1" max="${Math.max(0,stakeLimit-used)}" step="1" required ${used>=stakeLimit?'disabled':''}></label><button class="primary" type="submit" ${used>=stakeLimit?'disabled':''}>Sett bet</button></form><p class="competition-limit">Maks ${stakeLimit} mynter totalt per oppgave. Bare du og administratorene ser dine bets.</p>${ownBets.length?`<div class="own-bets"><strong>Dine bets</strong>${ownBets.map(item=>{const outcome=eventOutcomes.find(row=>row.id===item.outcome_id);const label=outcome?(event.kind==='team'?teamLabel(outcome.label,eventTeams,roster):outcome.label):'Ukjent utfall';return `<span>${escapeHtml(label)} · ${coins(item.stake)} mynter · odds ${odd(item.odds_snapshot)}</span>`;}).join('')}</div>`:''}`;
    }
    if(isAdmin){
      const locked=event.status!=='draft'?'disabled':'';
      content+=`<details class="competition-admin-edit"><summary>Rediger oppgave, odds og premier</summary><form class="competition-config" data-event="${escapeHtml(event.event_key)}"><label>Oppgavetekst<textarea name="description" rows="3" ${locked}>${escapeHtml(event.description)}</textarea></label><div class="competition-prizes"><label>1. plass<input name="first" type="number" min="0" step="1" value="${Number(event.first_place_coins||0)}" ${locked}></label><label>2. plass<input name="second" type="number" min="0" step="1" value="${Number(event.second_place_coins||0)}" ${locked}></label><label>3. plass<input name="third" type="number" min="0" step="1" value="${Number(event.third_place_coins||0)}" ${locked}></label></div>${eventOutcomes.length?`<div class="competition-prize-list">${eventOutcomes.map(outcome=>`<label>${escapeHtml(outcome.label)} · odds<input class="odds-input" type="number" min="1.01" step="0.01" data-outcome-label="${escapeHtml(outcome.label)}" value="${outcome.odds??''}" placeholder="Odds" ${locked}></label>`).join('')}</div>`:''}<button class="primary" type="submit" ${locked}>Lagre oppgave</button></form></details>`;
      if(event.kind==='team'){
        content+=`<details class="competition-admin-edit"><summary>Sett sammen lagene</summary><form class="team-config" data-event="${escapeHtml(event.event_key)}"><div class="competition-prize-list">${roster.map(player=>{const current=eventTeams.find(member=>String(member.player_id)===String(player.id));return `<label>${escapeHtml(player.display_name)}<select name="${escapeHtml(player.id)}" ${locked}><option value="">Velg lag</option><option value="Lag 1" ${current?.team_label==='Lag 1'?'selected':''}>Lag 1</option><option value="Lag 2" ${current?.team_label==='Lag 2'?'selected':''}>Lag 2</option><option value="Lag 3" ${current?.team_label==='Lag 3'?'selected':''}>Lag 3</option></select></label>`;}).join('')}</div><button class="primary" type="submit" ${locked}>Lagre lag</button></form></details>`;
      }
      if(event.kind==='individual'||event.kind==='team'||event.kind==='roulette'){
        content+=`<div class="competition-admin-actions">${event.status==='draft'?`<button class="primary" type="button" data-open-event="${escapeHtml(event.event_key)}">${event.kind==='roulette'?'Åpne roulette':'Åpne for betting'}</button>`:event.status==='open'?`<button class="subtle" type="button" data-close-event="${escapeHtml(event.event_key)}">Steng betting</button>`:''}</div>`;
        if(event.status==='closed'&&event.kind==='roulette'){content+=`<form class="roulette-result-form" data-event="${escapeHtml(event.event_key)}"><h3>Registrer resultat</h3><label>Resultat<select name="outcome">${eventOutcomes.map(outcome=>`<option value="${outcome.id}">${escapeHtml(outcome.label)}</option>`).join('')}</select></label><button class="primary">Gjør opp roulette</button></form>`;}else if(event.status==='closed'){
          content+=`<form class="settle-form" data-event="${escapeHtml(event.event_key)}"><h3>Registrer resultat og gjør opp</h3>${[1,2,3].map(place=>`<label>${place}. plass<select name="place${place}"><option value="">Ikke registrert</option>${eventOutcomes.map(outcome=>`<option value="${outcome.id}">${escapeHtml(event.kind==='team'?teamLabel(outcome.label,eventTeams,roster):outcome.label)}</option>`).join('')}</select></label>`).join('')}<button class="primary" type="submit">Bokfør premier og betting</button></form>`;
        }
      }else{
        content+=`<div class="competition-admin-actions">${event.status==='draft'?`<button class="primary" type="button" data-open-event="${escapeHtml(event.event_key)}">Publiser til spillerne</button>`:event.status==='open'?`<button class="subtle" type="button" data-close-event="${escapeHtml(event.event_key)}">Lukk aktiviteten</button>`:''}</div>`;
      }
      if(eventBets.length){
        content+=`<details class="competition-admin-edit"><summary>Alle bets · ${eventBets.length}</summary><div class="table-wrap"><table><thead><tr><th>Spiller</th><th>Valg</th><th>Innsats</th><th>Odds</th></tr></thead><tbody>${eventBets.map(item=>{const player=roster.find(row=>String(row.id)===String(item.player_id));const outcome=eventOutcomes.find(row=>row.id===item.outcome_id);return `<tr><td>${escapeHtml(player?.display_name||'Spiller')}</td><td>${escapeHtml(outcome?.label||'Ukjent')}</td><td>${coins(item.stake)}</td><td>${odd(item.odds_snapshot)}</td></tr>`;}).join('')}</tbody></table></div></details>`;
      }
    }
    return `<article class="competition-card" data-kind="${escapeHtml(event.kind)}">${title}<div class="competition-body">${content}</div></article>`;
  };
  const balanceBlock=isAdmin?'':`<button type="button" class="balance-reveal" data-balance="${Number(balance)}" aria-expanded="false"><span>DIN SALDO · TRYKK FOR Å VISE</span><strong>•••</strong><small>mynter</small></button>`;
  const adminSummary=isAdmin?`<section class="admin-betting-overview"><article><h2>Saldo og stilling · kun administratorer</h2><div class="table-wrap"><table><thead><tr><th>Plass</th><th>Deltaker</th><th>Saldo</th></tr></thead><tbody>${standings.map(row=>`<tr><td>${row.place}</td><td>${escapeHtml(row.display_name)}</td><td>${coins(row.balance)} mynter</td></tr>`).join('')}</tbody></table></div></article></section>`:'';
  const freeBetForm=isAdmin&&kind==='standard'?`<article class="freebet-create"><h2>Legg til Free betting</h2><p>Opprett så mange ekstra spill som dere trenger. Oddsen kan fylles inn før publisering.</p><form id="freeBetCreate"><label>Overskrift<input name="title" maxlength="100" required></label><label>Oppgavetekst<textarea name="description" rows="3" required></textarea></label><label>Type<select name="kind"><option value="individual">Individuell</option><option value="team">Lag</option></select></label><button class="primary">Opprett Free betting</button></form></article>`:'';
  return `<div class="page-heading betting-heading"><div><span class="eyebrow">SPILLEROMMET</span><h1>${kind==='roulette'?'Roulett':'Helgens oppgaver'}</h1><p>${kind==='roulette'?'Velg rød, svart eller grønn når arrangørene åpner bordet. Maks 25 mynter totalt.':'Velg blant oppgavene når betting åpner. Maks 20 mynter per deltaker per oppgave.'}</p></div>${balanceBlock}</div><div class="betting-privacy hint"><strong>${isAdmin?'Arrangørvisning':'Spillervisning'}:</strong> ${isAdmin?'Du og Daniel kan se saldoer og alle bets.':'Du ser bare din egen saldo og dine egne bets.'} Etter at betting stenges, ser deltakerne anonyme summer per utfall.</div><div class="competition-list">${shownEvents.map(eventCard).join('')}</div>${freeBetForm}${adminSummary}`;
}

export function bindBetting({supa,me,refresh,notify,kind='standard'}){
  const run=async action=>{try{await action();await refresh();notify('Oppdatert.');}catch(error){notify(error.message,true);}};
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
    run(()=>supa.rpc('place_competition_bet',{p_event_key:form.dataset.event,p_outcome_id:data.get('outcome'),p_stake:Number(data.get('stake'))}).then(({error})=>{if(error)throw error;}));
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
  document.querySelectorAll('.team-config').forEach(form=>form.addEventListener('submit',event=>{
    event.preventDefault();
    const assignments=[...new FormData(form).entries()].filter(([,team])=>team).map(([player,team])=>({player_id:player,team_label:team}));
    run(async()=>{const {error}=await supa.rpc('admin_set_competition_teams',{p_event_key:form.dataset.event,p_assignments:assignments});if(error)throw error;});
  }));
  document.querySelectorAll('[data-open-event]').forEach(button=>button.addEventListener('click',()=>run(async()=>{
    const {error}=await supa.rpc('admin_set_competition_state',{p_event_key:button.dataset.openEvent,p_open:true});if(error)throw error;
  })));
  document.querySelectorAll('[data-close-event]').forEach(button=>button.addEventListener('click',()=>run(async()=>{
    const {error}=await supa.rpc('admin_set_competition_state',{p_event_key:button.dataset.closeEvent,p_open:false});if(error)throw error;
  })));
  document.querySelectorAll('.roulette-result-form').forEach(form=>form.onsubmit=event=>{event.preventDefault();const data=new FormData(form);run(()=>supa.rpc('admin_settle_roulette',{p_event_key:form.dataset.event,p_outcome_id:data.get('outcome')}).then(({error})=>{if(error)throw error;}));});
  document.querySelectorAll('.settle-form').forEach(form=>form.addEventListener('submit',event=>{
    event.preventDefault();
    const data=new FormData(form);
    const results=[1,2,3].map(place=>({outcome_id:data.get(`place${place}`),placement:place})).filter(item=>item.outcome_id);
    if(!results.length){notify('Velg minst én plassering.',true);return;}
    if(!confirm('Dette bokfører premier og bet-oppgjør til myntsaldoene. Fortsette?'))return;
    run(async()=>{const {error}=await supa.rpc('admin_settle_competition',{p_event_key:form.dataset.event,p_results:results});if(error)throw error;});
  }));
}
