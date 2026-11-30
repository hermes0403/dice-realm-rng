/** Achievement rewards and profile display. */
/** Weather collection cards reflect the player's current collection, while the saved unlock record remains intact for reward idempotency. */
const WEATHER_COLLECTION_ACHIEVEMENTS = new Set(['rainCollect2', 'snowCollect2', 'thunderCollect2', 'crystalCollect2', 'hellCollect2']);
export function isAchievementCompleteForDisplay(id, description, savedUnlocked) {
  if (!WEATHER_COLLECTION_ACHIEVEMENTS.has(id)) return Boolean(savedUnlocked);
  const match = String(description ?? '').match(/已獲得\s*(\d+)\s*\/\s*(\d+)/);
  return match ? Number(match[1]) >= Number(match[2]) : Boolean(savedUnlocked);
}

export function createProgressionSystem({ getState, D, POTIONS, format, compactNum, totalUnique, fresh, save, toast, timerManager }) {function grantAchievementReward(reward){if(!reward)return;if(reward.type==='coins')getState().coins=(Number(getState().coins)||0)+reward.amount;else if(reward.type==='potion'){getState().potions=getState().potions||fresh().potions;getState().potions.inventory=getState().potions.inventory||{};getState().potions.inventory[reward.id]=(Number(getState().potions.inventory[reward.id])||0)+reward.amount}}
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
function renderAchievements(){checkAchievements();const achievementRows=[['roll1000','命運常客',`累計擲骰 ${compactNum(Math.min(getState().rolls,1000))}/1K 次`,'500$'],['roll10000','擲骰熟手',`累計擲骰 ${compactNum(Math.min(getState().rolls,10000))}/10K 次`,'運氣藥水 II ×2'],['roll100000','命運征服者',`累計擲骰 ${compactNum(Math.min(getState().rolls,100000))}/100K 次`,'天堂藥水 I ×1'],['roll400000','不見天日',`累計擲骰 ${compactNum(Math.min(getState().rolls,400000))}/400K 次`,'天堂藥水 II ×1'],
 ['roll1000000','百萬擲骰者',`累計擲骰 ${compactNum(Math.min(getState().rolls,1000000))}/1M 次`,'天堂藥水 I ×1 · 天堂藥水 II ×1'],
 ['collect50','收藏大師 I',`發現 ${Math.min(totalUnique(),25)}/25 種骰子`,'運氣藥水 III ×1'],['collect60','骰界百科',`發現 ${Math.min(totalUnique(),60)}/60 種骰子`,'天堂藥水 I ×1'],
 ['weatherVariety2','初探天候',`已收集 ${Math.min(new Set(D.filter(d=>d.weather&&(getState().first?.[d.id]||Number(getState().bag?.[d.id])>0)).map(d=>d.weather)).size,2)}/2 種天氣類型`,'2M$'],['weatherVariety5','天氣收藏家',`已收集 ${Math.min(new Set(D.filter(d=>d.weather&&(getState().first?.[d.id]||Number(getState().bag?.[d.id])>0)).map(d=>d.weather)).size,5)}/5 種天氣類型`,'運氣藥水 III ×2']];achievementRows.push(['challenge_no_angel_1m','純粹的運氣 I','未使用天堂藥水，獲得 1/1M 或更稀有的骰子','運氣藥水 II ×1'],['challenge_no_angel_10m','純粹的運氣 II','未使用天堂藥水，獲得 1/10M 或更稀有的骰子','運氣藥水 III ×1'],['challenge_no_angel_50m','純粹的運氣 III','未使用天堂藥水，獲得 1/50M 或更稀有的骰子','天堂藥水 I ×1']);const glitchErrorRecord=getState().achievements?.hidden_glitch_error_code;achievementRows.push(['hidden_glitch_error_code',glitchErrorRecord?.unlockedAt?glitchErrorRecord.name:'隱藏成就',glitchErrorRecord?.unlockedAt?glitchErrorRecord.desc:'???',glitchErrorRecord?.unlockedAt?glitchErrorRecord.reward:'???']);document.getElementById('achievementList').innerHTML=achievementRows.map(([id,name,desc,reward])=>{const unlocked=isAchievementCompleteForDisplay(id,desc,getState().achievements[id]);return `<div class="recipe achievement-row achievement-${id} ${unlocked?'is-done':'is-pending'}"><div><h3>${unlocked?'✓':'◇'} ${name}</h3><p>${desc}</p><p class="mini">獎勵：${reward}</p></div><span>${unlocked?'✓ 已完成':'○ 未完成'}</span></div>`}).join('')}
function renderProfile(){const name=document.getElementById('profileCurrentName');if(name)name.textContent=String(getState()?.name||'旅人')}
  document.getElementById("achievementPopClose")?.addEventListener("click", closeAchievementPopup);
  document.getElementById("achievementPopOk")?.addEventListener("click", closeAchievementPopup);
  document.getElementById("achievementPopOverlay")?.addEventListener("click", event => {
    if (event.target.id === "achievementPopOverlay") closeAchievementPopup();
  });

  return { checkAchievements, renderAchievements, renderProfile, closeAchievementPopup, rewardText, grantAchievementReward, showAchievementPopup };
}
