const awards=[
  {name:'Haien',description:'Største bettinggevinst',icon:'<path d="m4 17 5-5 4 3 7-9"/><path d="M14 6h6v6"/>'},
  {name:'Diplomaten',description:'Flest inngåtte avtaler',icon:'<path d="m8 12 2.4 2.4a2 2 0 0 0 2.8 0L16 14"/><path d="m3 9 4-4 5 2 2-1 7 4-3 4-4-2-2 2-4-4-3 2z"/><path d="m7 15-2 2m5-1-2 2m8-5 3 2"/>'},
  {name:'Gambleren',description:'Flest veddemål',icon:'<rect x="3" y="4" width="12" height="12" rx="2"/><rect x="9" y="8" width="12" height="12" rx="2"/><path d="M12 11h.01M17 15h.01M17 11h.01M12 15h.01"/>'},
  {name:'Duellmesteren',description:'Flest vunne dueller',icon:'<path d="m5 4 15 16M19 4 4 19"/><path d="m3 3 5 1-4 4-1-5Zm18 0-5 1 4 4 1-5ZM3 21l5-1-4-4-1 5Zm18 0-5-1 4-4 1 5Z"/>'},
  {name:'Comeback',description:'Største økonomiske opptur',icon:'<path d="M12 22c4 0 7-2.8 7-6.6 0-2.3-1.3-4.4-3.7-6.3.1 2-1 3.1-2 3.5C13.8 8.3 11.6 5 8.7 2 9 6.2 5 9.2 5 15.3 5 19.2 8 22 12 22Z"/><path d="M12 22c-2 0-3.5-1.4-3.5-3.3 0-1.5 1-2.8 2.5-4.1 0 1.2.6 1.9 1.5 2.2 1.5 1.8 1.1 5.2-.5 5.2Z"/>'},
  {name:'Onkel Skrue',description:'Lavest samlet forbruk',icon:'<ellipse cx="8" cy="6" rx="5" ry="2.5"/><path d="M3 6v5c0 1.4 2.2 2.5 5 2.5m-5-5c0 1.4 2.2 2.5 5 2.5"/><ellipse cx="16" cy="13" rx="5" ry="2.5"/><path d="M11 13v5c0 1.4 2.2 2.5 5 2.5s5-1.1 5-2.5v-5m-10 2.5c0 1.4 2.2 2.5 5 2.5"/>'},
  {name:'Kongen',description:'Vinner av Meråker Casino',icon:'<path d="m3 7 4 3 5-6 5 6 4-3-2 11H5L3 7Z"/><path d="M5 21h14M7 18l-1 3m12-3 1 3"/>'}
];

const iconSvg=icon=>`<svg viewBox="0 0 24 24" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round">${icon}</svg>`;

export function renderAccountAwardBadges({leaders=[],visibility=[],playerName}={}){
  if(!playerName)return '';
  return getPlayerAwardLeaders({leaders,visibility,playerName}).map(item=>`<span class="account-award-badge" role="img" title="${item.name} · du leder nå" aria-label="Du leder utmerkelsen ${item.name}">${iconSvg(item.icon)}</span>`).join('');
}

function getPlayerAwardLeaders({leaders=[],visibility=[],playerName}={}){
  if(!playerName)return [];
  const active=new Set(visibility.filter(item=>item.is_open).map(item=>item.award_key));
  const leaderByKey=new Map(leaders.map(item=>[item.award_key,item.leader_name||'']));
  const keys=['shark','diplomat','gambler','duelist','comeback','scrooge','king'];
  return awards.flatMap((item,index)=>{
    const key=keys[index],row=leaders.find(candidate=>candidate.award_key===key);
    return active.has(key)&&(row?.leader_name||'').split(',').map(name=>name.trim()).includes(playerName)?[{...item,award_key:key,metric_label:row?.metric_label||''}]:[];
  });
}

export function renderAwardCards({compact=false}={}){
  return awards.map(item=>`<article class="award-card${compact?' award-card-compact':''}"><span class="award-icon">${iconSvg(item.icon)}</span><h3>${item.name}</h3><p>${item.description}</p></article>`).join('');
}

export function renderAwardsPage({leaders=[],visibility=[],admin=false}={}){
  const byKey=new Map(leaders.map(row=>[row.award_key,row]));
  const visibilityMap=new Map(visibility.map(row=>[row.award_key,Boolean(row.is_open)]));
  const keys=['shark','diplomat','gambler','duelist','comeback','scrooge','king'];
  const cards=awards.map((item,index)=>{const key=keys[index],row=byKey.get(key),isOpen=visibilityMap.get(key)||false;const info=admin||isOpen?`<div class="award-leader"><span class="eyebrow">${admin?'LEDER · KUN ADMIN':'LEDER'}</span><strong data-award-leader>${row?.leader_name||'Ingen leder ennå'}</strong><small data-award-metric>${row?.metric_label||''}</small></div>`:`<div class="award-leader award-leader-hidden"><span class="eyebrow">LEDER SKJULT</span><strong>Arrangørene har ikke åpnet denne ennå</strong></div>`;return `<article class="award-card" data-award-card="${key}"><span class="award-icon">${iconSvg(item.icon)}</span><h3>${item.name}</h3><p>${item.description}</p>${info}${admin?`<button class="award-visibility-toggle ${isOpen?'is-open':''}" type="button" data-award-toggle="${key}" aria-pressed="${isOpen}">${isOpen?'Skjul lederen for spillerne':'Vis lederen for spillerne'}</button>`:''}</article>`}).join('');
  return `<div class="page-heading"><span class="eyebrow">HELGAS HEDERSTEGN</span><h1>Utmerkelser</h1><p>Små og store bragder som gjør at flere kan sette sitt preg på Meråker Casino.</p>${admin?'<p class="award-admin-note">Dere ser alltid alle lederne. Velg selv hvilke navn spillerne kan se.</p>':''}</div><div class="awards-grid">${cards}</div><p class="award-note">Utmerkelsene vises her når arrangørene deler dem ut under finalen.</p>`;
}

export function renderProfileAwards({leaders=[],visibility=[],playerName}={}){
  const own=getPlayerAwardLeaders({leaders,visibility,playerName});
  return `<section class="profile-awards profile-awards-proud"><div class="section-head"><div><span class="eyebrow">🏅 HEDER OG BRAGDER</span><h2>Utmerkelser jeg leder</h2></div><span class="award-count">${own.length}</span></div>${own.length?`<div class="profile-award-teaser">${own.map(item=>`<div><span class="award-icon">${iconSvg(item.icon)}</span><span><strong>${item.name}</strong><small>${item.metric_label||item.description}</small></span></div>`).join('')}</div>`:'<p class="muted">Du leder ingen av de åpne utmerkelsene akkurat nå.</p>'}<button class="subtle" type="button" data-go="awards">Se alle utmerkelsene →</button></section>`;
}
