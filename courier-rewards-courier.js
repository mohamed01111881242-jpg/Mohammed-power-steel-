(()=>{'use strict';
const db=window.MAAREF_AI_DB;
const host=document.getElementById('courierAdminRewards');
const campaignHost=document.getElementById('courierAdminRewardCampaigns');
const leaderboardHost=document.getElementById('courierRewardLeaderboard');
if(!db||!host)return;
const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const date=v=>v?new Date(v).toLocaleString('ar-EG'):'—';
const labels={pending_review:'قيد مراجعة الإدارة',approved:'معتمدة ومضافة للمحفظة',reversed:'تم عكس المكافأة'};
const tiers={first:'الفئة الأولى',second:'الفئة الثانية',third:'الفئة الثالثة',fourth:'الفئة الرابعة'};
async function loadCampaigns(){
 if(!campaignHost)return;
 const orgId=String(document.getElementById('orgSelect')?.value||'').trim()||null;
 const {data,error}=await db.rpc('get_my_courier_reward_campaigns',{p_organization_id:orgId});
 if(error){campaignHost.innerHTML='<p class="muted">تعذر تحميل المسابقات: '+esc(error.message)+'</p>';return;}
 const rows=data||[];
 campaignHost.innerHTML=rows.length?rows.map(c=>{
  const t=c.tier_rules||{},w=t.weights||{},thresholds=t.thresholds||[];
  const tiers=thresholds.map(x=>'<li>'+esc(({first:'الأولى',second:'الثانية',third:'الثالثة',fourth:'الرابعة'}[x.tier]||x.tier))+': من '+Number(x.min_score)+' نقطة — '+Number(x.reward_egp).toFixed(2)+' جنيه</li>').join('');
  return '<article class="task"><strong>'+esc(c.name)+'</strong><p>'+esc(c.group_name)+' · '+({weekly:'أسبوعية',monthly:'شهرية',custom:'مخصصة'}[c.period_type]||esc(c.period_type))+'</p><p>'+date(c.starts_at)+' — '+date(c.ends_at)+'</p><p>الحد الأدنى: '+Number(c.minimum_completed_deliveries)+' طلب مكتمل · '+Number(c.minimum_attendance_days)+' يوم حضور</p><p>أوزان التقييم: الاستجابة '+Number(w.response||0)+'% · سرعة التوصيل '+Number(w.delivery||0)+'% · عدد الطلبات '+Number(w.volume||0)+'%</p><p>مستهدف الطلبات للفئة الكاملة: '+Number(t.volume_target_deliveries||0)+' طلب · الزمن المرجعي للاستجابة '+Number(t.max_response_seconds||0)+' ث · التوصيل '+Number(t.max_delivery_seconds||0)+' ث</p><ul>'+tiers+'</ul></article>';
 }).join(''):'<p class="muted">لا توجد فترات مكافآت مسجلة لمجموعتك حاليًا.</p>';
 if(leaderboardHost){
  const rankedCampaigns=rows.slice(0,5);
  const boards=await Promise.all(rankedCampaigns.map(async c=>{
   const result=await db.rpc('get_courier_reward_group_leaderboard',{p_campaign_id:c.campaign_id});
   return {campaign:c,result};
  }));
  const cards=[];
  for(const item of boards){
   const c=item.campaign, r=item.result;
   if(r.error){cards.push('<article class="task"><strong>'+esc(c.name)+'</strong><p class="muted">تعذر تحميل الترتيب: '+esc(r.error.message)+'</p></article>');continue;}
   const people=r.data||[];
   if(!people.length){cards.push('<article class="task"><strong>'+esc(c.name)+'</strong><p class="muted">لم تُعلن نتائج الفترة بعد. سيظهر ترتيبك بعد إغلاق الفترة واحتساب النتائج.</p></article>');continue;}
   const own=people.find(x=>x.is_current_user);
   if(own && people.length===1){
    cards.push('<article class="task"><strong>'+esc(c.name)+'</strong><p>ترتيبك بين أصحاب النتائج: <b>'+Number(own.rank_position)+' من '+Number(own.group_total_count)+'</b></p><p>'+esc(tiers[own.tier]||'بانتظار التصنيف')+' · '+Number(own.score||0).toFixed(1)+' نقطة</p><p class="muted">الترتيب محسوب على نتائج المجموعة، ولا تظهر لك بيانات زملائك.</p></article>');
   }else{
    cards.push('<article class="task"><strong>'+esc(c.name)+'</strong><p class="muted">عرض المشرف للمجموعة — '+Number(people[0].group_total_count)+' مندوبًا له نتيجة</p><ol>'+people.map(x=>'<li>'+esc(x.courier_name)+' — '+esc(tiers[x.tier]||'غير مصنف')+' · '+Number(x.score||0).toFixed(1)+' نقطة · '+Number(x.completed_deliveries||0)+' طلب</li>').join('')+'</ol></article>');
   }
  }
  leaderboardHost.innerHTML=cards.join('')||'<p class="muted">لا توجد نتائج ترتيب متاحة حتى الآن.</p>';
 }
}
async function load(){
 const orgId=String(document.getElementById('orgSelect')?.value||'').trim()||null;
 const [{data,error}]=await Promise.all([db.rpc('get_my_courier_admin_rewards',{p_organization_id:orgId}),loadCampaigns()]);
 if(error){host.innerHTML='<p class="muted">تعذر تحميل المكافآت: '+esc(error.message)+'</p>';return;}
 const rows=data||[];
 host.innerHTML=rows.length?rows.map(x=>'<article class="task"><strong>'+esc(x.campaign_name)+'</strong><p>'+esc(x.group_name)+' · '+({weekly:'أسبوعية',monthly:'شهرية',custom:'فترة مخصصة'}[x.period_type]||esc(x.period_type))+'</p><p>قيمة المكافأة: <b>'+Number(x.reward_egp).toFixed(2)+' جنيه</b></p><p>تصنيفك: <b>'+esc(tiers[x.tier]||'بانتظار التقييم')+'</b> · نقاط الأداء: '+Number(x.score||0).toFixed(1)+' / 100</p><p>سرعة الاستجابة: '+Number(x.average_response_seconds||0).toFixed(0)+' ثانية · سرعة التوصيل: '+Number(x.average_delivery_seconds||0).toFixed(0)+' ثانية</p><p>إنجازك: '+Number(x.completed_deliveries)+' طلب مكتمل · '+Number(x.attendance_days)+' يوم حضور</p><p class="muted">'+date(x.starts_at)+' — '+date(x.ends_at)+'</p><span class="pill">'+esc(labels[x.status]||x.status)+'</span></article>').join(''):'<p class="muted">لا توجد مكافآت إدارية مسجلة لك حتى الآن. ستظهر هنا بعد تقييم الفترة واعتماد الإدارة.</p>';
}
window.loadAdminCourierRewards=load;
document.getElementById('courierAdminRewardsRefresh')?.addEventListener('click',load);
document.getElementById('orgSelect')?.addEventListener('change',load);
load();
})();