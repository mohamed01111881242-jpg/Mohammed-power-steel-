(()=>{'use strict';
const db=window.MAAREF_AI_DB;
const host=document.getElementById('courierAdminRewards');
if(!db||!host)return;
const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const date=v=>v?new Date(v).toLocaleString('ar-EG'):'—';
const labels={pending_review:'قيد مراجعة الإدارة',approved:'معتمدة ومضافة للمحفظة',reversed:'تم عكس المكافأة'};
const tiers={first:'الفئة الأولى',second:'الفئة الثانية',third:'الفئة الثالثة',fourth:'الفئة الرابعة'};
async function load(){
 const orgId=String(document.getElementById('orgSelect')?.value||'').trim()||null;
 const {data,error}=await db.rpc('get_my_courier_admin_rewards',{p_organization_id:orgId});
 if(error){host.innerHTML='<p class="muted">تعذر تحميل المكافآت: '+esc(error.message)+'</p>';return;}
 const rows=data||[];
 host.innerHTML=rows.length?rows.map(x=>'<article class="task"><strong>'+esc(x.campaign_name)+'</strong><p>'+esc(x.group_name)+' · '+({weekly:'أسبوعية',monthly:'شهرية',custom:'فترة مخصصة'}[x.period_type]||esc(x.period_type))+'</p><p>قيمة المكافأة: <b>'+Number(x.reward_egp).toFixed(2)+' جنيه</b></p><p>تصنيفك: <b>'+esc(tiers[x.tier]||'بانتظار التقييم')+'</b> · نقاط الأداء: '+Number(x.score||0).toFixed(1)+' / 100</p><p>سرعة الاستجابة: '+Number(x.average_response_seconds||0).toFixed(0)+' ثانية · سرعة التوصيل: '+Number(x.average_delivery_seconds||0).toFixed(0)+' ثانية</p><p>إنجازك: '+Number(x.completed_deliveries)+' طلب مكتمل · '+Number(x.attendance_days)+' يوم حضور</p><p class="muted">'+date(x.starts_at)+' — '+date(x.ends_at)+'</p><span class="pill">'+esc(labels[x.status]||x.status)+'</span></article>').join(''):'<p class="muted">لا توجد مكافآت إدارية مسجلة لك حتى الآن. ستظهر هنا بعد تقييم الفترة واعتماد الإدارة.</p>';
}
window.loadAdminCourierRewards=load;
document.getElementById('courierAdminRewardsRefresh')?.addEventListener('click',load);
document.getElementById('orgSelect')?.addEventListener('change',load);
load();
})();