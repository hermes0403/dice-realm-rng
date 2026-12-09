/** Admin player list, rare-roll history, and suspicious-roll review UI. */

/** Format the Auth account creation timestamp in Taiwan local time. */
export function formatPlayerJoinTime(value) {
  if (!value) return '後端未提供加入時間';
  const date = new Date(value);
  if (!Number.isFinite(date.getTime())) return '加入時間資料無效';
  return new Intl.DateTimeFormat('zh-TW', {
    timeZone: 'Asia/Taipei', year: 'numeric', month: '2-digit', day: '2-digit',
    hour: '2-digit', minute: '2-digit', second: '2-digit', hour12: false
  }).format(date).replace(/\s+/g, ' ');
}
export function createAdminPlayerManagement(dependencies) {
  const { adminApi, supabaseClient, isAdmin, format, escapeHTML, documentRef } = dependencies;
  const document = documentRef;
async function loadAdminDashboard(){
 if(!isAdmin())return;
 const players=document.getElementById('adminPlayers'),logs=document.getElementById('adminCraftLogs');
 const setOptions=(id,rows,keep=true)=>{const el=document.getElementById(id);if(!el)return;const old=keep?el.value:'';el.innerHTML='<option value="">請選擇玩家</option>'+rows.map(p=>{const gameName=String(p.username||'玩家'),loginName=String(p.login_username||''),label=loginName?gameName+' · 登入帳號 '+loginName:gameName;return '<option value="'+escapeHTML(p.user_id||'')+'">'+escapeHTML(label)+' · '+escapeHTML(String(p.user_id||'').slice(0,8))+(p.banned?' · 已停權':'')+'</option>';}).join('');if(rows.some(p=>p.user_id===old))el.value=old;};
 try{
  let data={},playerRows=[],dashboardError='';
  try{data=await adminApi({action:'dashboard'});playerRows=Array.isArray(data.players)?data.players:[];}
  catch(apiErr){dashboardError=apiErr.message||'管理後端暫時無法載入';}
  // 管理 API 暫時故障時，直接讀取公開可讀的玩家個人資料，避免整份名單空白。
  if(!playerRows.length){
   const {data:profiles,error}=await supabaseClient.from('player_profiles').select('user_id,username,total_rolls,unique_dice,rarest_den,coins,last_seen,updated_at').order('updated_at',{ascending:false}).limit(5000);
   if(error)throw new Error('管理後端與玩家資料表皆無法讀取：'+(error.message||dashboardError));
   playerRows=(profiles||[]).map(p=>({...p,online:!!p.last_seen&&(Date.now()-new Date(p.last_seen).getTime()<90000),player_number:null}));
  }
  setOptions('adminPasswordTarget',playerRows);setOptions('adminLoginNameTarget',playerRows);setOptions('adminMultiplierTarget',[{user_id:'__all__',username:'全部玩家',login_username:'目前所有註冊帳號'},...playerRows]);setOptions('adminTargetPlayer',playerRows);setOptions('adminCoinBoostPlayer',playerRows);setOptions('adminPlayerWeatherTarget',playerRows);setOptions('adminBanTarget',playerRows);setOptions('adminDeleteTarget',playerRows);
  const count=document.getElementById('adminPlayerCount'),online=document.getElementById('adminOnlineCount');if(count)count.textContent=format(playerRows.length);if(online)online.textContent=format(data.onlineCount??playerRows.filter(p=>p.online).length);
  const usernameCounts={};playerRows.forEach(p=>{const k=String(p.username||'玩家').normalize('NFKC').trim().toLocaleLowerCase();usernameCounts[k]=(usernameCounts[k]||0)+1});
  const humanPlayerHtml=playerRows.map(p=>{const name=String(p.username||'玩家'),duplicate=(usernameCounts[name.normalize('NFKC').trim().toLocaleLowerCase()]||0)>1,num=Number(p.player_number)>0?String(p.player_number).padStart(5,'0'):'待分配';return '<div class="admin-player"><div style="min-width:0"><b>'+escapeHTML(name)+'</b>'+(p.login_username?'<div class="mini">登入帳號：'+escapeHTML(p.login_username)+'</div>':'')+'<div class="mini" style="color:#a8b7ff;font-weight:800">#'+num+'</div>'+(duplicate?'<div class="mini">同名帳號識別碼：'+escapeHTML(String(p.user_id||'').slice(0,8))+'</div>':'')+'<div class="mini">擲骰 '+format(p.total_rolls||0)+' 次 · 骰子 '+format(p.unique_dice||0)+' 種 · '+format(p.coins||0)+'$</div><div class="mini">最後活動：'+(p.last_seen?new Date(p.last_seen).toLocaleString():'尚無紀錄')+'</div></div><span class="pill '+(p.online?'admin-online':'admin-offline')+'">'+(p.online?'● 在線':'○ 離線')+'</span></div>';}).join('')||'<div class="empty">尚無玩家資料</div>';
  let aiPlayerHtml='';
  try{
   const {data:aiData,error:aiError}=await supabaseClient.functions.invoke('dice-rng-ai-admin',{body:{action:'list'}});
   if(aiError)throw aiError;
   const aiRows=Array.isArray(aiData&&aiData.players)?aiData.players:[];
   if(aiRows.length){
    aiPlayerHtml='<div class="admin-log" style="display:block;margin-top:14px"><b>AI 模擬玩家（獨立資料，不計入真人在線人數與排行榜）</b></div>'+aiRows.map(p=>'<div class="admin-player"><div style="min-width:0"><b>'+escapeHTML(p.display_name||p.ai_id||'AI 玩家')+'</b><div class="mini">系統識別：'+escapeHTML(p.ai_id||'')+'</div><div class="mini">擲骰 '+format(p.total_rolls||0)+' 次 · 收藏骰子 '+format(p.unique_dice||0)+' 種</div><div class="mini">最後活動：'+(p.last_seen?new Date(p.last_seen).toLocaleString():'尚無紀錄')+'</div></div><span class="pill '+(p.enabled?(p.online?'admin-online':'admin-offline'):'')+'">'+(p.enabled?(p.online?'● AI 在線':'○ AI 離線'):'已停用')+'</span></div>').join('');
   }
  }catch(aiError){
   aiPlayerHtml='<div class="admin-log" style="margin-top:14px">AI 模擬玩家資料暫時無法載入</div>';
  }
  players.innerHTML=humanPlayerHtml+aiPlayerHtml;
  const newBox=document.getElementById('adminNewPlayersList');if(newBox){newBox.innerHTML=[...playerRows].sort((a,b)=>new Date(b.created_at||0)-new Date(a.created_at||0)).slice(0,100).map(p=>`<div class="admin-log"><div><b>${escapeHTML(p.username||'玩家')}</b><div class="mini">加入時間：${formatPlayerJoinTime(p.created_at)}</div><div class="mini">帳號識別碼：${escapeHTML(String(p.user_id||'').slice(0,8))}</div></div><span class="pill">玩家</span></div>`).join('')||'<div class="empty">尚無玩家資料</div>';}
  const crafts=Array.isArray(data.crafts)?data.crafts:[];if(logs)logs.innerHTML=crafts.map(x=>`<div class="admin-log"><div><b>${escapeHTML(x.username||'玩家')} · ${escapeHTML(x.item_name||x.item_id||'合成')}</b><div class="mini">${x.item_type==='potion'?'藥水合成':'手套合成'} · ${x.created_at?new Date(x.created_at).toLocaleString():'時間未提供'}</div></div><span class="pill">#${x.id??'—'}</span></div>`).join('')||'<div class="empty">目前沒有合成紀錄</div>';
  if(dashboardError){const status=document.getElementById('adminPlayerLoadStatus');if(status)status.textContent='玩家名單已由玩家資料表載入；管理後端附加資料暫時無法讀取：'+dashboardError;}
 }catch(e){players.innerHTML=`<div class="empty">玩家名單載入失敗：${escapeHTML(e.message||'未知錯誤')}<br>請確認登入狀態及 Supabase 連線後重新整理。</div>`;if(logs)logs.innerHTML='<div class="empty">合成紀錄暫時無法載入</div>';['adminTargetPlayer','adminMultiplierTarget','adminPlayerWeatherTarget','adminBanTarget','adminDeleteTarget'].forEach(id=>{const el=document.getElementById(id);if(el)el.innerHTML='<option value="">玩家名單載入失敗</option>';});}
}
async function loadAdminRareRolls(){if(!isAdmin())return;const box=document.getElementById('adminRareRollLogs');if(!box)return;box.innerHTML='<div class="empty">正在載入稀有擲骰紀錄…</div>';try{let records=[];let apiError=null;try{const data=await adminApi({action:'rare_rolls'});records=Array.isArray(data.records)?data.records:[]}catch(e){apiError=e}try{const {data:rows,error}=await supabaseClient.from('roll_announcements').select('user_id,username,dice_name,den,created_at').gte('den',4096).order('created_at',{ascending:false}).limit(200);if(error)throw error;const merged=new Map();[...records,...(rows||[])].forEach(x=>{const key=[x.user_id,x.dice_name,x.den,x.created_at].join('|');if(!merged.has(key))merged.set(key,x)});records=[...merged.values()].sort((a,b)=>(Date.parse(b.created_at)||0)-(Date.parse(a.created_at)||0)).slice(0,200)}catch(tableError){if(!records.length)throw new Error('讀取紀錄失敗：'+(tableError.message||apiError?.message||'請確認 roll_announcements 資料表及管理員讀取權限'))}const bands=[{label:'1/4,096–1/9,999',min:4096,max:9999},{label:'1/10,000–1/99,999',min:10000,max:99999},{label:'1/100,000–1/999,999',min:100000,max:999999},{label:'1/1,000,000–1/9,999,999',min:1000000,max:9999999},{label:'1/10,000,000 以上',min:10000000,max:Infinity}];const intervalSummary='<div class="admin-log" style="display:block;margin-bottom:10px"><b>最近紀錄的機率區間統計（最多 200 筆）</b><div class="mini" style="display:flex;flex-wrap:wrap;gap:8px;margin-top:8px">'+bands.map(b=>'<span class="pill">'+b.label+'：'+records.filter(x=>Number(x.den)>=b.min&&Number(x.den)<=b.max).length+' 筆</span>').join('')+'</div></div>';box.innerHTML=intervalSummary+records.map(x=>`<div class="admin-log"><div><b>${escapeHTML(x.username||'玩家')} · ${escapeHTML(x.dice_name||'稀有骰子')}</b><div class="mini">1/${format(x.den)} · 玩家 ID ${escapeHTML(String(x.user_id||'').slice(0,8))} · ${x.created_at?new Date(x.created_at).toLocaleString():'時間未提供'}</div></div><span class="pill">1/${format(x.den)}</span></div>`).join('')||'<div class="empty">目前沒有 1/4096 或更稀有的擲骰紀錄。若玩家曾離線、資料表寫入失敗或後端權限拒絕，過去未寫入的紀錄無法自動補回；必須從既有雲端備份或伺服器日誌恢復，不能憑空重建。</div>'}catch(e){box.innerHTML=`<div class="empty">載入失敗：${escapeHTML(e.message||'未知錯誤')}</div>`}}

async function analyzeSuspiciousRolls(){
 if(!isAdmin())return;const box=document.getElementById('adminSuspiciousRollResults');if(!box)return;box.innerHTML='<div class="empty">正在讀取並分析紀錄…</div>';
 try{
  let records=[];let apiError=null;
  try{const r=await adminApi({action:'rare_rolls'});records=Array.isArray(r.records)?r.records:[]}catch(e){apiError=e}
  try{const {data,error}=await supabaseClient.from('roll_announcements').select('user_id,username,dice_name,den,created_at').gte('den',4096).order('created_at',{ascending:false}).limit(2000);if(error)throw error;const m=new Map();[...records,...(data||[])].forEach(x=>{const k=[x.user_id,x.dice_name,x.den,x.created_at].join('|');if(!m.has(k))m.set(k,x)});records=[...m.values()]}catch(e){if(!records.length)throw new Error(e.message||apiError?.message||'無法讀取稀有擲骰紀錄')}
  if(!records.length){box.innerHTML='<div class="empty">目前沒有可分析的稀有擲骰紀錄。這不代表沒有可疑行為，可能是紀錄尚未寫入或後端權限未設定。</div>';return}
  const byUser=new Map();for(const x of records){if(!x.user_id)continue;const a=byUser.get(x.user_id)||[];a.push(x);byUser.set(x.user_id,a)}
  const flags=[];
  for(const [uid,arr] of byUser){arr.sort((a,b)=>(Date.parse(a.created_at)||0)-(Date.parse(b.created_at)||0));const name=arr[0]?.username||'玩家';
   if(arr.length>=5)flags.push({level:'需留意',name,uid,detail:`目前載入的稀有命中紀錄共 ${arr.length} 筆。請搭配擲骰總數與完整伺服器紀錄複核。`});
   for(let i=0;i<arr.length;i++){const t=Date.parse(arr[i].created_at);if(!t)continue;const near=arr.filter(y=>{const ty=Date.parse(y.created_at);return ty&&ty>=t&&ty-t<=60000});if(near.length>=3){flags.push({level:'短時間集中',name,uid,detail:`約 1 分鐘內有 ${near.length} 筆稀有命中紀錄，代表可能是高頻擲骰，也可能是正常運氣；需查伺服器端擲骰次數。`});break}}
   const same=new Map();arr.forEach(x=>{const k=String(x.den)+'|'+String(x.dice_name);same.set(k,(same.get(k)||0)+1)});for(const [k,n] of same){if(n>=3){const [den,dice]=k.split('|');flags.push({level:'重複命中',name,uid,detail:`紀錄中重複抽到 ${escapeHTML(dice)}（1/${format(Number(den)||den)}）共 ${n} 次；請核對時間、擲骰總數及伺服器驗證紀錄。`});break}}
  }
  const unique=new Map();flags.forEach(f=>unique.set([f.uid,f.level,f.detail].join('|'),f));const list=[...unique.values()];
  box.innerHTML=`<div class="stats"><div class="stat"><b>${records.length}</b><span>可用稀有紀錄</span></div><div class="stat"><b>${byUser.size}</b><span>有稀有紀錄的玩家</span></div><div class="stat"><b>${list.length}</b><span>提示項目</span></div></div><p class="mini">分析時間：${new Date().toLocaleString()}。只分析目前可讀到的最近紀錄，未寫入雲端的歷史抽取無法由前端補造。</p>`+(list.length?list.map(f=>`<div class="admin-log"><div><b>${escapeHTML(f.level)} · ${escapeHTML(f.name)}</b><div class="mini">玩家 ID：${escapeHTML(f.uid.slice(0,8))}</div><div class="mini">${f.detail}</div></div><span class="pill">待複核</span></div>`).join(''):'<div class="empty">目前資料中沒有觸發這些簡易規則的項目。這不等於保證沒有作弊。</div>')+`<p class="mini">注意：單憑稀有紀錄不能證明作弊。建議後端記錄每次擲骰的伺服器時間、結果、玩家擲骰序號與伺服器端隨機結果，才可進行可靠分析。</p>`;
 }catch(e){box.innerHTML=`<div class="empty">分析失敗：${escapeHTML(e.message||'未知錯誤')}</div>`}
}
  return { loadAdminDashboard, loadAdminRareRolls, analyzeSuspiciousRolls };
}