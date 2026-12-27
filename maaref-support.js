(()=>{'use strict';
if(window.MAAREF_SUPPORT_WIDGET_LOADED)return;
window.MAAREF_SUPPORT_WIDGET_LOADED=true;
const URL='https://llkxjglbxxsrhagjfhqx.supabase.co';
const KEY='sb_publishable_Z4CXAYTHYLxM5jHWC42blQ_vMIJYqAY';
const db=window.MAAREF_SUPPORT_DB||window.MAAREF_AI_DB||window.MAAREF_TEMP_DB||window.MAAREF_ADMIN_DB||(window.supabase?.createClient?.(URL,KEY));
if(!db)return;
window.MAAREF_SUPPORT_DB=db;
const path=location.pathname.toLowerCase();
const fixedSector=path.includes('courier')?'courier':path.includes('bus')?'bus':null;
const sectors=[['customer','العملاء'],['restaurant','المطاعم'],['courier','المندوبون'],['bus','الباصات'],['professional','المهنيون'],['workshop','الورش'],['company','الشركات'],['factory','المصانع'],['supplier','الموردون'],['contractor','المقاولون'],['delivery_company','شركات التوصيل'],['platform','المنصة']];
const labels={open:'جديدة',assigned:'تم الاستلام',in_progress:'قيد المعالجة',waiting_requester:'بانتظار ردك',waiting_internal:'قيد المتابعة',resolved:'تم الحل',closed:'مغلقة'};
const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const css=document.createElement('style');css.textContent=`
#maarefSupportFab{position:fixed;z-index:10020;right:16px;bottom:18px;border:0;border-radius:30px;background:#145c45;color:#fff;padding:11px 15px;font:700 13px Tahoma;box-shadow:0 6px 20px #123b2c35;cursor:pointer}
#maarefSupportShade{position:fixed;z-index:10021;inset:0;background:#071d14a6;display:none;align-items:center;justify-content:center;padding:12px;font-family:Tahoma,Arial,sans-serif}
#maarefSupportShade.open{display:flex}
#maarefSupportPanel{width:min(560px,100%);max-height:min(88vh,820px);overflow:auto;background:#fff;border-radius:20px;box-shadow:0 20px 60px #0004;color:#173126;direction:rtl}
#maarefSupportPanel header{position:sticky;top:0;background:#123b2c;color:#fff;padding:14px 17px;display:flex;align-items:center;justify-content:space-between;z-index:2}
#maarefSupportPanel header button{background:#ffffff20;color:#fff;border:0;border-radius:9px;padding:7px 10px}
#maarefSupportPanel .body{padding:15px}
#maarefSupportPanel label{display:block;font-size:12px;font-weight:700;margin:9px 0 5px}
#maarefSupportPanel input,#maarefSupportPanel select,#maarefSupportPanel textarea{width:100%;box-sizing:border-box;border:1px solid #dce8e0;border-radius:10px;padding:10px;font:13px Tahoma;background:#fff;color:#173126}
#maarefSupportPanel textarea{min-height:85px;resize:vertical}
#maarefSupportPanel button.action{border:0;border-radius:10px;background:#176b4a;color:#fff;padding:10px 14px;font:700 13px Tahoma;cursor:pointer}
#maarefSupportPanel button.soft{border:1px solid #dce8e0;border-radius:10px;background:#f4f8f5;color:#176b4a;padding:9px 12px;font:700 12px Tahoma}
#maarefSupportPanel .tabs{display:flex;gap:7px;margin-bottom:12px}
#maarefSupportPanel .tabs button{flex:1;border:1px solid #dce8e0;background:#f4f8f5;color:#176b4a;border-radius:10px;padding:9px;font:700 12px Tahoma}
#maarefSupportPanel .tabs button.active{background:#176b4a;color:#fff}
#maarefSupportPanel .case{border:1px solid #e2ebe5;border-radius:12px;padding:11px;margin:8px 0;cursor:pointer}
#maarefSupportPanel .case strong{display:block}
#maarefSupportPanel .muted{color:#748279;font-size:11px;margin-top:4px}
#maarefSupportPanel .msg{background:#f4f8f5;border-radius:11px;padding:9px 11px;margin:7px 0;white-space:pre-wrap;overflow-wrap:anywhere;font-size:13px}
#maarefSupportPanel .msg.mine{background:#e4f4e9}
#maarefSupportPanel .hidden{display:none!important}
@media(max-width:760px){#maarefSupportFab{bottom:calc(78px + env(safe-area-inset-bottom));right:12px;padding:10px 13px;font-size:12px;max-width:calc(100vw - 24px)}}
`;document.head.appendChild(css);
const fab=document.createElement('button');fab.id='maarefSupportFab';fab.type='button';fab.textContent='💬 الدعم والمساعدة';
if(path.includes('courier'))fab.style.bottom='92px';
const shade=document.createElement('div');shade.id='maarefSupportShade';
shade.innerHTML=`<section id="maarefSupportPanel" role="dialog" aria-modal="true" aria-label="دعم معارف">
<header><div><strong>مركز دعم معارف</strong><div style="font-size:10px;color:#d7e9df">نحن هنا لمساعدتك في أي قسم</div></div><button type="button" id="maarefSupportClose">إغلاق ✕</button></header>
<div class="body">
<div class="tabs"><button type="button" class="active" data-tab="new">فتح تذكرة</button><button type="button" data-tab="mine">طلباتي السابقة</button></div>
<div id="maarefSupportNew">
<label for="maarefSupportSector">القسم المرتبط بالمشكلة</label><select id="maarefSupportSector"></select>
<label for="maarefSupportCategory">نوع المشكلة</label><select id="maarefSupportCategory"><option value="order">طلب أو حجز</option><option value="delivery">توصيل أو مندوب</option><option value="account">الحساب وتسجيل الدخول</option><option value="payment">مستحقات أو دفع</option><option value="technical">مشكلة فنية</option><option value="complaint">شكوى</option><option value="other">أخرى</option></select>
<label for="maarefSupportRelated">اربط المشكلة بطلب سابق (اختياري)</label><select id="maarefSupportRelated"><option value="">مشكلة عامة - بدون ربط بطلب</option></select>
<label for="maarefSupportSubject">عنوان المشكلة</label><input id="maarefSupportSubject" maxlength="160" placeholder="اكتب عنوانًا مختصرًا للمشكلة">
<label for="maarefSupportMessage">اشرح المشكلة</label><textarea id="maarefSupportMessage" maxlength="4000" placeholder="اكتب التفاصيل ورقم الطلب إن وجد..."></textarea>
<label><input type="checkbox" id="maarefSupportUrgent" style="width:auto"> المشكلة عاجلة وتحتاج متابعة سريعة</label>
<button type="button" class="action" id="maarefSupportCreate">إرسال للدعم</button><p id="maarefSupportNotice" class="muted" aria-live="polite"></p>
</div>
<div id="maarefSupportMine" class="hidden"><div id="maarefSupportCases"></div></div>
<div id="maarefSupportThread" class="hidden"><button type="button" class="soft" id="maarefSupportBack">← الرجوع للطلبات</button><h3 id="maarefSupportThreadTitle"></h3><div id="maarefSupportMessages"></div><label for="maarefSupportReply">إضافة رد</label><textarea id="maarefSupportReply" maxlength="4000" placeholder="اكتب ردك للدعم..."></textarea><button type="button" class="action" id="maarefSupportSend">إرسال الرد</button></div>
</div></section>`;
document.body.append(fab,shade);
const $=id=>document.getElementById(id);
const currentSector=async()=>{
 if(fixedSector)return fixedSector;
 const routeSector=[
  [/restaurant/,'restaurant'],[/delivery-company|delivery_company/,'delivery_company'],
  [/professional|provider/,'professional'],[/workshop/,'workshop'],[/company/,'company'],
  [/factory/,'factory'],[/supplier/,'supplier'],[/contractor/,'contractor']
 ].find(([re])=>re.test(path));
 if(routeSector)return routeSector[1];
 const {data:userData}=await db.auth.getUser();
 const uid=userData?.user?.id;
 if(uid){
  const {data}=await db.from('memberships').select('organizations(account_type)').eq('user_id',uid).order('created_at',{ascending:false}).limit(10);
  const types=(data||[]).map(x=>x.organizations?.account_type).filter(Boolean);
  const mapped=types.map(t=>({restaurant:'restaurant',professional:'professional',workshop:'workshop',company:'company',factory:'factory',supplier:'supplier',contractor:'contractor',delivery_company:'delivery_company'})[t]).find(Boolean);
  if(mapped)return mapped;
 }
 return 'customer';
};
let mySector='customer',activeCase=null,settlementObligationId=new URLSearchParams(location.search).get('settlement_id');
function showTab(name){
 $('maarefSupportNew').classList.toggle('hidden',name!=='new');
 $('maarefSupportMine').classList.toggle('hidden',name!=='mine');
 $('maarefSupportThread').classList.add('hidden');
 shade.querySelectorAll('[data-tab]').forEach(b=>b.classList.toggle('active',b.dataset.tab===name));
 if(name==='mine')loadCases();
}
async function loadRelatedOrders(){
 const select=$('maarefSupportRelated');select.innerHTML='<option value="">مشكلة عامة - بدون ربط بطلب</option>';
 const {data:userData}=await db.auth.getUser();const user=userData?.user;if(!user)return;
 const add=(type,id,label)=>{const o=document.createElement('option');o.value=type+':'+id;o.textContent=label;select.appendChild(o);};
 try{
  const {data:own}=await db.from('service_requests').select('id,title,status,created_at').eq('created_by',user.id).order('created_at',{ascending:false}).limit(30);
  (own||[]).forEach(r=>add('service_request',r.id,'طلب خدمة · '+(r.title||'طلب')+' · '+(r.status||'')));
  if(path.includes('provider')){
   const {data:members}=await db.from('memberships').select('organization_id').eq('user_id',user.id);
   const orgs=[...new Set((members||[]).map(m=>m.organization_id).filter(Boolean))];
   if(orgs.length){const {data:orgRequests}=await db.from('service_requests').select('id,title,status,created_at').in('organization_id',orgs).order('created_at',{ascending:false}).limit(30);
    (orgRequests||[]).forEach(r=>{if(!own?.some(x=>x.id===r.id))add('service_request',r.id,'طلب وارد للمنشأة · '+(r.title||'طلب')+' · '+(r.status||''));});}
  }
  const {data:bookings}=await db.from('bus_bookings').select('id,status,requested_at,pickup_label,dropoff_label').eq('customer_id',user.id).order('requested_at',{ascending:false}).limit(30);
  (bookings||[]).forEach(b=>add('bus_booking',b.id,'حجز باص · '+(b.pickup_label||'نقطة ركوب')+' ← '+(b.dropoff_label||'الوجهة')+' · '+(b.status||'')));
  if(path.includes('courier')){
   const [{data:companyJobs},{data:platformJobs}]=await Promise.all([
    db.from('delivery_courier_assignments').select('delivery_request_id').eq('courier_user_id',user.id),
    db.from('platform_delivery_assignments').select('delivery_request_id').eq('courier_user_id',user.id)
   ]);
   const ids=[...new Set([...(companyJobs||[]),...(platformJobs||[])].map(x=>x.delivery_request_id).filter(Boolean))];
   if(ids.length){const {data:jobs}=await db.from('service_requests').select('id,title,status,created_at').in('id',ids).order('created_at',{ascending:false}).limit(30);
    (jobs||[]).forEach(r=>add('service_request',r.id,'طلب توصيل مسند إليك · '+(r.title||'طلب توصيل')+' · '+(r.status||'')));}
  }
  if(path.includes('bus')){
   const {data:trips}=await db.from('bus_trips').select('id,route_label').eq('driver_id',user.id).limit(30);
   const tripIds=(trips||[]).map(t=>t.id);
   if(tripIds.length){const {data:driverBookings}=await db.from('bus_bookings').select('id,status,requested_at,pickup_label,dropoff_label').in('trip_id',tripIds).order('requested_at',{ascending:false}).limit(30);
    (driverBookings||[]).forEach(b=>{if(!bookings?.some(x=>x.id===b.id))add('bus_booking',b.id,'حجز على رحلتك · '+(b.pickup_label||'ركوب')+' ← '+(b.dropoff_label||'الوجهة')+' · '+(b.status||''));});}
  }
 }catch(e){console.warn('Could not load related support orders',e);}
}
async function requireLogin(){
 const {data}=await db.auth.getUser();
 if(!data?.user){$('maarefSupportNotice').textContent='سجّل الدخول أولًا حتى نقدر نتابع طلبك.';return false;}
 return true;
}
async function loadCases(){
 const host=$('maarefSupportCases');host.textContent='جارٍ تحميل طلباتك...';
 const {data,error}=await db.rpc('list_my_support_cases');
 if(error){host.textContent='تعذر تحميل طلباتك: '+error.message;return;}
 host.innerHTML=(data||[]).map(c=>'<article class="case" data-case="'+esc(c.case_id)+'"><div style="display:flex;justify-content:space-between;gap:8px;align-items:center;flex-wrap:wrap"><strong>'+esc(c.subject)+'</strong><span class="muted">'+(c.priority==='urgent'?'عاجل جدًا':c.priority==='high'?'أولوية عالية':c.priority==='low'?'أولوية منخفضة':'عادي')+'</span></div><div class="muted">'+esc(sectors.find(x=>x[0]===c.sector)?.[1]||c.sector)+' · '+esc(labels[c.status]||c.status)+' · '+new Date(c.updated_at).toLocaleString('ar-EG')+'</div><div class="muted">'+(c.assigned_to?'تم إسنادها لموظف الدعم':'بانتظار استلام فريق الدعم')+'</div><div class="muted">'+esc(c.last_message||'')+'</div></article>').join('')||'<p class="muted">لا توجد طلبات دعم سابقة.</p>';
}
async function openCase(id){
 activeCase=id;$('maarefSupportMine').classList.add('hidden');$('maarefSupportThread').classList.remove('hidden');
 const {data,error}=await db.rpc('support_get_case_messages',{p_case_id:id});
 if(error){$('maarefSupportMessages').textContent=error.message;return;}
 $('maarefSupportMessages').innerHTML=(data||[]).map(m=>'<div class="msg '+(m.sender_role==='requester'?'mine':'')+'">'+esc(m.body)+'<div class="muted">'+new Date(m.created_at).toLocaleString('ar-EG')+'</div></div>').join('');
 const {data:cases}=await db.rpc('list_my_support_cases');const c=(cases||[]).find(x=>x.case_id===id);$('maarefSupportThreadTitle').textContent=c?.subject||'محادثة الدعم';
}
window.openMaarefSupport=async function(tab='new'){
 shade.classList.add('open');
 mySector=await currentSector();
 $('maarefSupportSector').innerHTML=sectors.map(([v,l])=>'<option value="'+v+'" '+(v===mySector?'selected':'')+'>'+l+'</option>').join('');
 await loadRelatedOrders();
 if(settlementObligationId){
  $('maarefSupportCategory').value='payment';
  $('maarefSupportSubject').value='استفسار بشأن مديونية التسوية';
  $('maarefSupportMessage').value='أرغب في التواصل مع الدعم بشأن سداد المديونية المسجلة في معارف. برجاء مراجعة المبلغ وطريقة السداد.';
 }
 showTab(tab==='mine'?'mine':'new');
};
fab.addEventListener('click',()=>window.openMaarefSupport('new'));
$('maarefSupportClose').addEventListener('click',()=>shade.classList.remove('open'));
shade.addEventListener('click',e=>{if(e.target===shade)shade.classList.remove('open');});
shade.querySelectorAll('[data-tab]').forEach(b=>b.addEventListener('click',()=>showTab(b.dataset.tab)));
$('maarefSupportCreate').addEventListener('click',async()=>{
 if(!await requireLogin())return;
 const b=$('maarefSupportCreate'),subject=$('maarefSupportSubject').value.trim(),message=$('maarefSupportMessage').value.trim();
 if(subject.length<4||!message){$('maarefSupportNotice').textContent='اكتب عنوانًا لا يقل عن 4 أحرف وتفاصيل المشكلة.';return;}
 b.disabled=true;$('maarefSupportNotice').textContent='جارٍ إرسال التذكرة...';
 try{
  let data,error;
  if(settlementObligationId){
   ({data,error}=await db.rpc('create_provider_settlement_support_case',{p_obligation_id:settlementObligationId,p_message:message}));
  }else{
   const selected=$('maarefSupportRelated').value.split(':');const relatedType=selected.length===2?selected[0]:null;const relatedId=selected.length===2?selected[1]:null;
   ({data,error}=await db.rpc('create_support_case',{p_sector:$('maarefSupportSector').value,p_category:$('maarefSupportCategory').value,p_subject:subject,p_message:message,p_related_entity_type:relatedType,p_related_entity_id:relatedId,p_priority:$('maarefSupportUrgent').checked?'urgent':'normal'}));
  }
  if(error)throw error;
  $('maarefSupportSubject').value='';$('maarefSupportMessage').value='';$('maarefSupportRelated').value='';$('maarefSupportUrgent').checked=false;
  $('maarefSupportNotice').textContent='تم إرسال طلب الدعم بنجاح. رقم التذكرة: '+data;
  settlementObligationId=null;
  if(location.search.includes('settlement_id='))history.replaceState(null,'',location.pathname);
  showTab('mine');
 }catch(err){$('maarefSupportNotice').textContent='تعذر إرسال التذكرة: '+err.message;}
 finally{b.disabled=false;}
});
$('maarefSupportCases').addEventListener('click',e=>{const c=e.target.closest('[data-case]');if(c)openCase(c.dataset.case);});
$('maarefSupportBack').addEventListener('click',()=>showTab('mine'));
if(new URLSearchParams(location.search).get('open_support')==='1')setTimeout(()=>window.openMaarefSupport('new'),700);
$('maarefSupportSend').addEventListener('click',async()=>{
 if(!activeCase)return;const b=$('maarefSupportSend'),body=$('maarefSupportReply').value.trim();if(!body)return;b.disabled=true;
 try{const {error}=await db.rpc('support_reply_case',{p_case_id:activeCase,p_body:body,p_status:'open',p_is_internal:false});if(error)throw error;$('maarefSupportReply').value='';await openCase(activeCase);}
 catch(err){alert('تعذر إرسال الرد: '+err.message);}finally{b.disabled=false;}
});
setInterval(()=>{if(shade.classList.contains('open')&&activeCase&&!$('maarefSupportThread').classList.contains('hidden'))openCase(activeCase);},10000);
db.auth.onAuthStateChange(()=>{if(shade.classList.contains('open')&&!$('maarefSupportMine').classList.contains('hidden'))loadCases();});
})();
