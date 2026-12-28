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
 $('adminCourierRewardCampaigns').innerHTML=rows.length?rows.map(c=>'<article class="item" style="display:block"><strong>'+esc(c.name)+'</strong><p class="muted">'+esc(c.group_name)+' · '+({weekly:'أسبوعية',monthly:'شهرية',custom:'مخصصة'}[c.period_type]||c.period_type)+' · '+date(c.starts_at)+' — '+date(c.ends_at)+'</p><p>الفئات: أولى/ثانية/ثالثة/رابعة · الطلبات: '+Number(c.minimum_completed_deliveries)+' · الحضور: '+Number(c.minimum_attendance_days)+' يوم</p><p class="muted">المستحقون: '+Number(c.award_count)+' · قيد المراجعة: '+Number(c.pending_count)+' · معتمد: '+Number(c.approved_count)+' · الحالة: '+esc(c.status)+'</p><div class="actions"><button type="button" class="btn-light" data-reward-evaluate="'+esc(c.campaign_id)+'">تقييم المستحقين وعرض المكافآت</button></div></article>').join(''):'<div class="empty">لم تُنشأ فترات مكافآت بعد.</div>';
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
 const {data,error}=await db.rpc('admin_create_courier_reward_campaign',{
  p_group_id:$('adminCourierRewardGroup').value,p_name:$('adminCourierRewardName').value.trim(),
  p_description:$('adminCourierRewardDescription').value.trim(),p_period_type:$('adminCourierRewardPeriod').value,
  p_starts_at:new Date(start).toISOString(),p_ends_at:new Date(end).toISOString(),
  p_minimum_completed_deliveries:Number($('adminCourierRewardDeliveries').value),
  p_minimum_attendance_days:Number($('adminCourierRewardAttendance').value),
  p_reward_egp:null
 });
 if(error){say('تعذر إنشاء فترة المكافأة: '+error.message,true);return;}
 const campaignId=data;
 const tierRules={
  weights,
  thresholds:[1,2,3,4].map((n)=>({tier:['first','second','third','fourth'][n-1],min_score:scores[n-1],reward_egp:Number($('adminCourierRewardTier'+n).value)})),
  max_response_seconds:Number($('adminCourierRewardMaxResponse').value),
  max_delivery_seconds:Number($('adminCourierRewardMaxDelivery').value),
  volume_target_deliveries:Number($('adminCourierRewardVolumeTarget').value)
 };
 const configured=await db.rpc('admin_set_courier_reward_tier_rules',{p_campaign_id:campaignId,p_tier_rules:tierRules});
 if(configured.error){say('تم إنشاء الفترة لكن تعذر حفظ شرائح المكافأة: '+configured.error.message+'. عدّل الفترة قبل بدايتها أو ألغها.',true);await load();return;}
 say('تم إنشاء فترة المكافأة وحفظ الفئات الأربع وأوزان التقييم. لن تُصرف أي مكافأة قبل انتهاء الفترة واعتماد الإدارة.');
 e.currentTarget.reset();$('adminCourierRewardDeliveries').value='1';$('adminCourierRewardAttendance').value='0';await load();
});
$('adminCourierRewardsRefresh').addEventListener('click',load);
$('adminCourierRewardCampaigns').addEventListener('click',async e=>{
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
load();
})();