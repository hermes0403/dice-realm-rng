/** Achievement rewards, daily quests, and profile display. */
/** Weather collection cards reflect the player's current collection, while the saved unlock record remains intact for reward idempotency. */
const WEATHER_COLLECTION_ACHIEVEMENTS = new Set(['rainCollect2', 'snowCollect2', 'thunderCollect2', 'crystalCollect2', 'hellCollect2']);
export function isAchievementCompleteForDisplay(id, description, savedUnlocked) {
  if (!WEATHER_COLLECTION_ACHIEVEMENTS.has(id)) return Boolean(savedUnlocked);
  const match = String(description ?? '').match(/已獲得\s*(\d+)\s*\/\s*(\d+)/);
  return match ? Number(match[1]) >= Number(match[2]) : Boolean(savedUnlocked);
}

export function createProgressionSystem({ getState, D, DAILY_TASKS, POTIONS, format, compactNum, totalUnique, coinEarningMultiplier, fresh, save, toast, timerManager }) {function grantAchievementReward(reward){if(!reward)return;if(reward.type==='coins')getState().coins=(Number(getState().coins)||0)+reward.amount;else if(reward.type==='potion'){getState().potions=getState().potions||fresh().potions;getState().potions.inventory=getState().potions.inventory||{};getState().potions.inventory[reward.id]=(Number(getState().potions.inventory[reward.id])||0)+reward.amount}}
function rewardText(reward){return reward.type==='coins'?format(reward.amount)+'$':(POTIONS.find(p=>p.id===reward.id)?.name||reward.id)+' ×'+reward.amount}
let achievementPopupQueue=[],achievementPopupOpen=false,achievementPopupTimer=null;
function showAchievementPopup(item){achievementPopupQueue.push(item);if(!achievementPopupOpen){timerManager.clearTimeout(achievementPopupTimer);achievementPopupTimer=null;showNextAchievementPopup()}}
function showNextAchievementPopup(){const item=achievementPopupQueue.shift();if(!item){achievementPopupOpen=false;return}achievementPopupOpen=true;const overlay=document.getElementById('achievementPopOverlay');if(!overlay){toast('成就完成：'+item.name+'，獲得 '+item.reward);achievementPopupOpen=false;return}document.getElementById('achievementPopTitle').textContent='成就完成！'+item.name;document.getElementById('achievementPopDesc').textContent=item.desc+' · 完成時間：'+new Date(item.unlockedAt).toLocaleString();document.getElementById('achievementPopReward').textContent=item.reward;overlay.classList.remove('is-revealing');void overlay.offsetWidth;overlay.classList.add('is-revealing');overlay.hidden=false}
function closeAchievementPopup(){const overlay=document.getElementById('achievementPopOverlay');if(overlay){overlay.hidden=true;overlay.classList.remove('is-revealing')}achievementPopupOpen=false;timerManager.clearTimeout(achievementPopupTimer);achievementPopupTimer=null;if(achievementPopupQueue.length){const timer=timerManager.setTimeout(()=>{if(achievementPopupTimer===timer)achievementPopupTimer=null;showNextAchievementPopup()},120,'achievement-popup-queue');achievementPopupTimer=timer}}
function checkAchievements(){getState().achievements=getState().achievements||{};const uniqueDiceCount=Number(totalUnique())||0;const ownedDice=D.filter(d=>getState().first?.[d.id]||Number(getState().bag?.[d.id])>0);const weatherVariety=new Set(ownedDice.map(d=>d.weather).filter(Boolean)).size;let changed=false;const achievements=getState().achievements;const checks=[

 ['roll1000','命運常客',getState().rolls>=1000,'累計擲骰 1,000 次',{type:'coins',amount:500}],
 ['roll10000','擲骰熟手',getState().rolls>=10000,'累計擲骰 10,000 次',{type:'potion',id:'luck2',amount:2}],
 ['roll100000','命運征服者',getState().rolls>=100000,'累計擲骰 100,000 次',{type:'potion',id:'angel1',amount:1}],

 ['roll400000','不見天日',getState().rolls>=400000,'累計擲骰 400,000 次',{type:'potion',id:'angel2',amount:1}],
 ['roll1000000','百萬擲骰者',getState().rolls>=1000000,'累計擲骰 1,000,000 次',{type:'potion',id:'angel1',amount:1}],





 ['collect50','收藏大師 I',uniqueDiceCount>=25,'發現 25 種不同骰子',{type:'potion',id:'luck3',amount:1}],
 ['collect60','骰界百科',uniqueDiceCount>=60,'發現 60 種不同骰子',{type:'potion',id:'angel1',amount:1}],
 ['weatherVariety2','初探天候',weatherVariety>=2,'至少收集 2 種不同類型的天氣骰子',{type:'coins',amount:2000000}],
 ['weatherVariety5','天氣收藏家',weatherVariety>=5,'至少收集 5 種不同類型的天氣骰子',{type:'potion',id:'luck3',amount:2}],








 ];checks.forEach(([id,name,ok,desc,reward])=>{if(!ok)return;let a=getState().achievements[id];if(!a){a={name,desc,reward:id==='roll1000000'?'天堂藥水 I ×1 · 天堂藥水 II ×1':rewardText(reward),rewardGiven:false,unlockedAt:new Date().toISOString()};getState().achievements[id]=a;grantAchievementReward(reward);if(id==='roll1000000')grantAchievementReward({type:'potion',id:'angel2',amount:1});a.rewardGiven=true;changed=true;showAchievementPopup({name,desc,reward:a.reward,unlockedAt:a.unlockedAt})}else{const displayReward=id==='roll1000000'?'天堂藥水 I ×1 · 天堂藥水 II ×1':rewardText(reward);if(a.name!==name||a.desc!==desc||a.reward!==displayReward){a.name=name;a.desc=desc;a.reward=displayReward;changed=true;}}});return changed}
function dailyTaskIdsForDate(dateKey){let seed=0;for(const ch of String(dateKey))seed=(Math.imul(seed,31)+ch.charCodeAt(0))>>>0;const list=DAILY_TASKS.map(t=>t.id);for(let i=list.length-1;i>0;i--){seed=(Math.imul(seed,1664525)+1013904223)>>>0;const j=seed%(i+1);[list[i],list[j]]=[list[j],list[i]];}return list.slice(0,3)}
function ensureDailyQuest(){const today=new Date().toLocaleDateString('en-CA');if(getState().questDate!==today){getState().questDate=today;getState().quest={rolls:0,rare:0,craft:0,coinsEarned:0,rewardClaimed:false,taskIds:dailyTaskIdsForDate(today)};save()}getState().quest=getState().quest||{rolls:0,rare:0,craft:0,coinsEarned:0,rewardClaimed:false,taskIds:[]};if(!Array.isArray(getState().quest.taskIds)||getState().quest.taskIds.length!==3||getState().quest.taskIds.some(id=>!DAILY_TASKS.some(t=>t.id===id))){getState().quest.taskIds=dailyTaskIdsForDate(today);save()}if(typeof getState().quest.rewardClaimed!=='boolean')getState().quest.rewardClaimed=false;let migrated=false;if(!Number.isFinite(Number(getState().dailyQuestCompletions))||Number(getState().dailyQuestCompletions)<0){getState().dailyQuestCompletions=getState().quest.rewardClaimed?1:0;migrated=true}else getState().dailyQuestCompletions=Math.floor(Number(getState().dailyQuestCompletions)||0);if(Number(getState().dailyQuestCompletions)===0&&getState().quest.rewardClaimed){getState().dailyQuestCompletions=1;migrated=true}if(migrated)save();if(getState().quest.rewardClaimed&&Number(getState().dailyQuestCompletions)>0)checkAchievements()}
function dailyTaskProgress(task){const current=task.kind==='rolls'?Number(getState().quest.rolls)||0:task.kind==='coinsEarned'?Number(getState().quest.coinsEarned)||0:Number(getState().quest.rare)||0;return Math.min(current,task.target)}
function checkDailyReward(){ensureDailyQuest();if(getState().quest.rewardClaimed)return false;const chosen=getState().quest.taskIds.map(id=>DAILY_TASKS.find(t=>t.id===id)).filter(Boolean);if(chosen.length!==3||!chosen.every(t=>dailyTaskProgress(t)>=t.target))return false;getState().quest.rewardClaimed=true;getState().dailyQuestCompletions=(Number(getState().dailyQuestCompletions)||0)+1;const questReward=Math.floor(80000*coinEarningMultiplier());getState().coins=(Number(getState().coins)||0)+questReward;checkAchievements();toast('每日任務全部完成！獲得 80K$');save();return true}
function renderQuests(){ensureDailyQuest();checkAchievements();checkDailyReward();const tasks=getState().quest.taskIds.map(id=>DAILY_TASKS.find(t=>t.id===id)).filter(Boolean).map(t=>({id:t.id,name:t.name,v:dailyTaskProgress(t),m:t.target}));const allDone=tasks.length===3&&tasks.every(t=>t.v>=t.m);document.getElementById('questList').innerHTML=tasks.map(t=>`<div class="recipe"><div style="flex:1"><h3>${t.name}</h3><p>${format(t.v)}/${format(t.m)}</p><div class="bar"><span style="width:${Math.min(100,t.v/t.m*100)}%"></span></div></div><span>${t.v>=t.m?'✓':'…'}</span></div>`).join('')+`<div class="recipe"><div><h3>每日完成獎勵</h3><p>${allDone?'今日任務已全部完成':'完成系統安排的 3 項每日任務即可領取'}</p></div><b>${getState().quest.rewardClaimed?'已領取':'+80K$'}</b></div>`;const achievementRows=[['roll1000','命運常客',`累計擲骰 ${compactNum(Math.min(getState().rolls,1000))}/1K 次`,'500$'],['roll10000','擲骰熟手',`累計擲骰 ${compactNum(Math.min(getState().rolls,10000))}/10K 次`,'運氣藥水 II ×2'],['roll100000','命運征服者',`累計擲骰 ${compactNum(Math.min(getState().rolls,100000))}/100K 次`,'天堂藥水 I ×1'],['roll400000','不見天日',`累計擲骰 ${compactNum(Math.min(getState().rolls,400000))}/400K 次`,'天堂藥水 II ×1'],
 ['roll1000000','百萬擲骰者',`累計擲骰 ${compactNum(Math.min(getState().rolls,1000000))}/1M 次`,'天堂藥水 I ×1 · 天堂藥水 II ×1'],
 ['collect50','收藏大師 I',`發現 ${Math.min(totalUnique(),25)}/25 種骰子`,'運氣藥水 III ×1'],['collect60','骰界百科',`發現 ${Math.min(totalUnique(),60)}/60 種骰子`,'天堂藥水 I ×1'],
 ['weatherVariety2','初探天候',`已收集 ${Math.min(new Set(D.filter(d=>d.weather&&(getState().first?.[d.id]||Number(getState().bag?.[d.id])>0)).map(d=>d.weather)).size,2)}/2 種天氣類型`,'2M$'],['weatherVariety5','天氣收藏家',`已收集 ${Math.min(new Set(D.filter(d=>d.weather&&(getState().first?.[d.id]||Number(getState().bag?.[d.id])>0)).map(d=>d.weather)).size,5)}/5 種天氣類型`,'運氣藥水 III ×2'],['daily20','每日任務資深達人',`累計完成 ${Math.min(Number(getState().dailyQuestCompletions)||0,20)}/20 次每日任務`,'5M$']];achievementRows.push(['challenge_no_angel_1m','純粹的運氣 I','未使用天堂藥水，獲得 1/1M 或更稀有的骰子','運氣藥水 II ×1'],['challenge_no_angel_10m','純粹的運氣 II','未使用天堂藥水，獲得 1/10M 或更稀有的骰子','運氣藥水 III ×1'],['challenge_no_angel_50m','純粹的運氣 III','未使用天堂藥水，獲得 1/50M 或更稀有的骰子','天堂藥水 I ×1']);const nightObserverRecord=getState().achievements?.hidden_night_observer;achievementRows.push(['hidden_night_observer',nightObserverRecord?.unlockedAt?nightObserverRecord.name:'隱藏成就',nightObserverRecord?.unlockedAt?nightObserverRecord.desc:'???',nightObserverRecord?.unlockedAt?nightObserverRecord.reward:'???']);const glitchErrorRecord=getState().achievements?.hidden_glitch_error_code;achievementRows.push(['hidden_glitch_error_code',glitchErrorRecord?.unlockedAt?glitchErrorRecord.name:'隱藏成就',glitchErrorRecord?.unlockedAt?glitchErrorRecord.desc:'???',glitchErrorRecord?.unlockedAt?glitchErrorRecord.reward:'???']);document.getElementById('achievementList').innerHTML=achievementRows.map(([id,name,desc,reward])=>{const unlocked=isAchievementCompleteForDisplay(id,desc,getState().achievements[id]);return `<div class="recipe achievement-row achievement-${id} ${unlocked?'is-done':'is-pending'}"><div><h3>${unlocked?'✓':'◇'} ${name}</h3><p>${desc}</p><p class="mini">獎勵：${reward}</p></div><span>${unlocked?'✓ 已完成':'○ 未完成'}</span></div>`}).join('')}
function renderProfile(){const name=document.getElementById('profileCurrentName');if(name)name.textContent=String(getState()?.name||'旅人')}
  document.getElementById("achievementPopClose")?.addEventListener("click", closeAchievementPopup);
  document.getElementById("achievementPopOk")?.addEventListener("click", closeAchievementPopup);
  document.getElementById("achievementPopOverlay")?.addEventListener("click", event => {
    if (event.target.id === "achievementPopOverlay") closeAchievementPopup();
  });

  return { checkAchievements, checkDailyReward, renderQuests, renderProfile, closeAchievementPopup, rewardText, grantAchievementReward, showAchievementPopup };
}
