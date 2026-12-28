(()=>{'use strict';
const db=window.MAAREF_ADMIN_DB;
const root=document.getElementById('adminCourierRewardsPanel');
if(!db||!root)return;
const $=id=>document.getElementById(id);
const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const date=v=>v?new Date(v).toLocaleString('ar-EG'):'—';
function say(msg,bad=false){const el=$('adminCourierRewardStatus');if(el){el.textContent=msg;el.style.color=bad?'#a33':'inherit';}}
async function loadGroups(){
 const {data,error}=await db.rpc('admin_list_courier_reward_groups');
 if(error){say('تعذر تحميل المجموعات: '+error.message,true);return;}
 $('adminCourierRewardGroup').innerHTML='<option value="">اختر مجموعة المناديب</option>'+(data||[]).map(g=>'<option value="'+esc(g.group_id)+'">'+esc(g.group_name)+' · '+(g.courier_source==='platform'?'مندوبو معارف':'مندوبو الشركة')+' · '+Number(g.member_count||0)+' مندوب</option>').join('');
}
async function loadCampaigns(){
 const {data,error}=await db.rpc('admin_list_courier_reward_campaigns');
 if(error){$('adminCourierRewardCampaigns').innerHTML='<div class="empty">تعذر تحميل الفترات: '+esc(error.message)+'</div>';return;}
 const rows=data||[];
 $('adminCourierRewardCampaigns').innerHTML=rows.length?rows.map(c=>'<article class="item" style="display:block"><strong>'+esc(c.name)+'</strong><p class="muted">'+esc(c.group_name)+' · '+({weekly:'أسبوعية',monthly:'شهرية',custom:'مخصصة'}[c.period_type]||c.period_type)+' · '+date(c.starts_at)+' — '+date(c.ends_at)+'</p><p>الفئات: أولى/ثانية/ثالثة/رابعة · الطلبات: '+Number(c.minimum_completed_deliveries)+' · الحضور: '+Number(c.minimum_attendance_days)+' يوم</p><p class="muted">المستحقون: '+Number(c.award_count)+' · قيد المراجعة: '+Number(c.pending_count)+' · معتمد: '+Number(c.approved_count)+' · الحالة: '+esc(c.status)+'</p><div class="actions"><button type="button" class="btn-light" data-reward-evaluate="'+esc(c.campaign_id)+'">تقييم المستحقين وعرض المكافآت</button> <button type="button" class="btn-light" data-reward-rank="'+esc(c.campaign_id)+'">عرض ترتيب المجموعة</button></div></article>').join(''):'<div class="empty">لم تُنشأ فترات مكافآت بعد.</div>';
}
async function loadAwards(campaignId){
 const {data,error}=await db.rpc('admin_list_courier_reward_awards',{p_campaign_id:campaignId});
 if(error){$('adminCourierRewardAwards').innerHTML='<div class="empty">تعذر تحميل المكافآت: '+esc(error.message)+'</div>';return;}
 const rows=data||[];
 $('adminCourierRewardAwards').innerHTML='<h4>مكافآت الفترة المحددة</h4>'+(rows.length?rows.map(x=>'<article class="item" style="display:block"><strong>'+esc(x.courier_name)+'</strong><p>'+Number(x.reward_egp).toFixed(2)+' جنيه · '+({first:'الفئة الأولى',second:'الفئة الثانية',third:'الفئة الثالثة',fourth:'الفئة الرابعة'}[x.tier]||'غير مصنف')+' · تقييم '+Number(x.score||0).toFixed(1)+' / 100 · استجابة '+Number(x.average_response_seconds||0).toFixed(0)+' ث · توصيل '+Number(x.average_delivery_seconds||0).toFixed(0)+' ث · '+Number(x.completed_deliveries)+' طلب مكتمل · '+Number(x.attendance_days)+' يوم حضور</p><p class="muted">الحالة: '+esc(x.status)+' · '+date(x.created_at)+'</p>'+(x.status==='pending_review'?'<button type="button" data-reward-approve="'+esc(x.award_id)+'">اعتماد وإضافة للمحفظة</button>':'')+'</article>').join(''):'<div class="empty">لا يوجد مندوبون مستحقون وفق الشروط المحددة.</div>');
 $('adminCourierRewardAwards').dataset.campaignId=campaignId;
}
async function load(){await Promise.all([loadGroups(),loadCampaigns()]);}
$('adminCourierRewardCampaignForm').addEventListener('submit',async e=>{
 e.preventDefault();
 const start=$('adminCourierRewardStart').value,end=$('adminCourierRewardEnd').value;
 if(!start||!end||new Date(start)<=new Date()||new Date(end)<=new Date(start)){say('حدد بداية مستقبلية ونهاية بعدها؛ يجب اعتماد الفئات قبل بدء الفترة.',true);return;}
 const weights={response:Number($('adminCourierRewardResponseWeight').value),delivery:Number($('adminCourierRewardDeliveryWeight').value),volume:Number($('adminCourierRewardVolumeWeight').value)};
 if(weights.response+weights.delivery+weights.volume!==100){say('مجموع أوزان الاستجابة والتوصيل والطلبات يجب أن يساوي 100%.',true);return;}
 const scores=[1,2,3,4].map(n=>Number($('adminCourierRewardTier'+n+'Score').value));
 if(!(scores[0]>scores[1]&&scores[1]>scores[2]&&scores[2]>scores[3])){say('درجات الفئات يجب أن تكون تنازلية وبلا تساوٍ من الأولى إلى الرابعة.',true);return;}
 const tierRules={
  weights,
  thresholds:[1,2,3,4].map((n)=>({tier:['first','second','third','fourth'][n-1],min_score:scores[n-1],reward_egp:Number($('adminCourierRewardTier'+n).value)})),
  max_response_seconds:Number($('adminCourierRewardMaxResponse').value),
  max_delivery_seconds:Number($('adminCourierRewardMaxDelivery').value),
  volume_target_deliveries:Number($('adminCourierRewardVolumeTarget').value)
 };
 const {error}=await db.rpc('admin_create_courier_reward_campaign_with_tiers',{
  p_group_id:$('adminCourierRewardGroup').value,p_name:$('adminCourierRewardName').value.trim(),
  p_description:$('adminCourierRewardDescription').value.trim(),p_period_type:$('adminCourierRewardPeriod').value,
  p_starts_at:new Date(start).toISOString(),p_ends_at:new Date(end).toISOString(),
  p_minimum_completed_deliveries:Number($('adminCourierRewardDeliveries').value),
  p_minimum_attendance_days:Number($('adminCourierRewardAttendance').value),
  p_tier_rules:tierRules
 });
 if(error){say('تعذر إنشاء فترة المكافأة وشرائحها: '+error.message,true);return;}
 say('تم إنشاء فترة المكافأة وحفظ الفئات الأربع وأوزان التقييم. لن تُصرف أي مكافأة قبل انتهاء الفترة واعتماد الإدارة.');
 e.currentTarget.reset();$('adminCourierRewardDeliveries').value='1';$('adminCourierRewardAttendance').value='0';await load();
});
$('adminCourierRewardsRefresh').addEventListener('click',load);
$('adminCourierRewardCampaigns').addEventListener('click',async e=>{
 const rankButton=e.target.closest('[data-reward-rank]');
 if(rankButton){
  rankButton.disabled=true;
  const host=$('adminCourierRewardLeaderboard');
  host.innerHTML='<div class="empty">جارٍ تحميل ترتيب المجموعة...</div>';
  const {data,error}=await db.rpc('get_courier_reward_group_leaderboard',{p_campaign_id:rankButton.dataset.rewardRank});
  if(error){host.innerHTML='<div class="empty">تعذر تحميل الترتيب: '+esc(error.message)+'</div>';rankButton.disabled=false;return;}
  const rows=data||[];
  host.innerHTML=rows.length?'<div class="table-wrap"><table><thead><tr><th>الترتيب</th><th>المندوب</th><th>الفئة</th><th>النقاط</th><th>الطلبات</th><th>الحضور</th><th>متوسط الاستجابة</th><th>متوسط التوصيل</th><th>المكافأة</th><th>الحالة</th></tr></thead><tbody>'+rows.map(x=>'<tr><td>'+Number(x.rank_position)+' / '+Number(x.group_total_count)+'</td><td>'+esc(x.courier_name)+'</td><td>'+esc(({first:'الأولى',second:'الثانية',third:'الثالثة',fourth:'الرابعة'}[x.tier]||'غير مصنف'))+'</td><td>'+Number(x.score||0).toFixed(1)+'</td><td>'+Number(x.completed_deliveries||0)+'</td><td>'+Number(x.attendance_days||0)+'</td><td>'+Number(x.average_response_seconds||0).toFixed(0)+' ث</td><td>'+Number(x.average_delivery_seconds||0).toFixed(0)+' ث</td><td>'+(x.reward_egp==null?'—':Number(x.reward_egp).toFixed(2)+' ج')+'</td><td>'+esc(x.award_status)+'</td></tr>').join('')+'</tbody></table></div>':'<div class="empty">لا توجد نتائج ترتيب لهذه الفترة حتى الآن. قيّم المستحقين بعد انتهاء الفترة أولًا.</div>';
  rankButton.disabled=false;
  return;
 }
 const b=e.target.closest('[data-reward-evaluate]');if(!b)return;
 b.disabled=true;const id=b.dataset.rewardEvaluate;
 const {data,error}=await db.rpc('admin_generate_courier_reward_awards',{p_campaign_id:id});
 if(error){say('تعذر تقييم المستحقين: '+error.message,true);b.disabled=false;return;}
 say('اكتمل التقييم. عدد المكافآت الجديدة قيد المراجعة: '+Number(data||0)+'.');
 await loadCampaigns();await loadAwards(id);
});
$('adminCourierRewardAwards').addEventListener('click',async e=>{
 const b=e.target.closest('[data-reward-approve]');if(!b)return;
 if(!confirm('اعتماد المكافأة وإضافتها إلى محفظة المندوب؟'))return;
 b.disabled=true;
 const {error}=await db.rpc('admin_review_courier_reward_award',{p_award_id:b.dataset.rewardApprove,p_decision:'approve'});
 if(error){say('تعذر اعتماد المكافأة: '+error.message,true);b.disabled=false;return;}
 say('تم اعتماد المكافأة وإضافتها إلى محفظة المندوب.');
 await loadAwards($('adminCourierRewardAwards').dataset.campaignId);await loadCampaigns();
});
$('adminCourierRewardTrendLoad').addEventListener('click',async()=>{
 const groupId=$('adminCourierRewardGroup').value;
 const from=$('adminCourierRewardTrendFrom').value;
 const to=$('adminCourierRewardTrendTo').value;
 const status=$('adminCourierRewardTrendStatus');
 const host=$('adminCourierRewardTrendRows');
 if(!groupId||!from||!to||to<from){status.textContent='اختر مجموعة وحدد تاريخ البداية والنهاية بصورة صحيحة.';return;}
 if((new Date(to+'T00:00:00')-new Date(from+'T00:00:00'))/86400000>366){status.textContent='الفترة القصوى للتقرير 366 يومًا.';return;}
 status.textContent='جارٍ إعداد التقرير...';
 host.innerHTML='<div class="empty">جارٍ تحميل نتائج الفترات...</div>';
 const {data,error}=await db.rpc('admin_get_courier_reward_trends',{
  p_group_id:groupId,p_from:from,p_to:to
 });
 if(error){status.textContent='تعذر تحميل التقرير: '+error.message;return;}
 const rows=data||[];
 if(!rows.length){status.textContent='لا توجد نتائج مكافآت مقيمة في هذه المجموعة خلال الفترة المحددة.';host.innerHTML='';return;}
 status.textContent='عدد النتائج المعروضة: '+rows.length+' — الترتيب محسوب داخل كل فترة على حدة.';
 host.innerHTML='<div class="table-wrap"><table><thead><tr><th>الفترة</th><th>المندوب</th><th>الترتيب</th><th>تغير الترتيب</th><th>الفترة السابقة</th><th>الفئة</th><th>النقاط</th><th>فرق النقاط</th><th>الطلبات</th><th>فرق الطلبات</th><th>الحضور</th><th>فرق الحضور</th><th>الاستجابة</th><th>التوصيل</th><th>المكافأة</th><th>الحالة</th></tr></thead><tbody>'+rows.map(x=>'<tr><td>'+esc(x.campaign_name)+'<br><small>'+({weekly:'أسبوعية',monthly:'شهرية',custom:'مخصصة'}[x.period_type]||esc(x.period_type))+' · '+date(x.period_start)+' — '+date(x.period_end)+'</small></td><td>'+esc(x.courier_name)+'</td><td>'+Number(x.rank_position)+' / '+Number(x.group_result_count)+'</td><td>'+(x.rank_change==null?'—':(x.rank_change>0?'تحسن ':'تراجع ')+Math.abs(Number(x.rank_change)))+'</td><td>'+esc(x.previous_campaign_name||'لا توجد فترة سابقة')+'</td><td>'+esc(({first:'الأولى',second:'الثانية',third:'الثالثة',fourth:'الرابعة'}[x.tier]||'—'))+'</td><td>'+Number(x.score||0).toFixed(1)+'</td><td>'+(x.score_change==null?'—':(Number(x.score_change)>0?'+':'')+Number(x.score_change).toFixed(1))+'</td><td>'+Number(x.completed_deliveries||0)+'</td><td>'+(x.deliveries_change==null?'—':(Number(x.deliveries_change)>0?'+':'')+Number(x.deliveries_change))+'</td><td>'+Number(x.attendance_days||0)+'</td><td>'+(x.attendance_change==null?'—':(Number(x.attendance_change)>0?'+':'')+Number(x.attendance_change))+'</td><td>'+Number(x.average_response_seconds||0).toFixed(0)+' ث</td><td>'+Number(x.average_delivery_seconds||0).toFixed(0)+' ث</td><td>'+Number(x.reward_egp||0).toFixed(2)+' ج</td><td>'+esc(x.award_status)+'</td></tr>').join('')+'</tbody></table></div>';
});
load();
})();