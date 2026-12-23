(()=>{'use strict';
const URL='https://llkxjglbxxsrhagjfhqx.supabase.co',KEY='sb_publishable_Z4CXAYTHYLxM5jHWC42blQ_vMIJYqAY';
const db=window.supabase.createClient(URL,KEY),$=id=>document.getElementById(id);window.MAAREF_ADMIN_DB=db;
const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const statusLabels={new:'جديدة',assigned:'مسندة',in_progress:'قيد المعالجة',waiting_company:'بانتظار الشركة',waiting_internal:'تصعيد داخلي',resolved:'تم الحل',closed:'مغلقة'};
const priorityLabels={low:'منخفضة',normal:'عادية',high:'عالية',critical:'حرجة'};
let user=null,isOwner=false,data={},cases=[],activeCase=null,staff=[];
function note(id,msg){$(id).textContent=msg;}
function showLogin(show){$('loginPanel').style.display=show?'block':'none';$('workspace').style.display=show?'none':'block';}
async function load(){
 const owner=await db.rpc('commercial_owner_support_dashboard');
 if(!owner.error){isOwner=true;data=owner.data||{};$('teamPanel').style.display='block';$('roleTitle').textContent='مالك معارف – إدارة الدعم التجاري';$('roleHint').textContent='صلاحية كاملة لإدارة الفريق ومتابعة جميع الجهات';}
 else{
  const agent=await db.rpc('commercial_support_dashboard');
  if(agent.error)throw agent.error;
  isOwner=false;data=agent.data||{};$('teamPanel').style.display='none';$('roleTitle').textContent='موظف دعم الشركات';$('roleHint').textContent='الوصول مقيد بنطاق العمل والتذاكر المسندة حسب مستوى الصلاحية';
 }
 staff=data.staff||[];cases=data.cases||[];
 renderStaff();renderCases();
}
function renderStaff(){
 if(!isOwner){$('staffList').textContent='';return;}
 $('staffList').innerHTML=staff.length?staff.map(s=>'<div class="case"><div><strong>'+esc(s.user_id)+'</strong><div class="muted">المستوى '+s.support_level+' · '+(s.is_active?'نشط':'موقوف')+' · '+esc(s.scope_type)+'</div></div><button class="'+(s.is_active?'danger':'soft')+'" data-toggle-staff="'+esc(s.user_id)+'" data-active="'+(!s.is_active)+'">'+(s.is_active?'إيقاف الموظف':'إعادة التفعيل')+'</button></div>').join(''):'لم تتم إضافة موظفي دعم بعد.';
 $('assignee').innerHTML='<option value="">اختر الموظف</option>'+staff.filter(s=>s.is_active).map(s=>'<option value="'+esc(s.user_id)+'">المستوى '+s.support_level+' · '+esc(s.user_id)+'</option>').join('');
}
function renderCases(){
 const status=$('filterStatus').value,target=$('filterTarget').value;
 const rows=cases.filter(c=>(!status||c.status===status)&&(!target||c.target_type===target));
 const open=cases.filter(c=>!['resolved','closed'].includes(c.status));
 $('statOpen').textContent=open.length;$('statCritical').textContent=open.filter(c=>c.priority==='critical').length;
 $('statOverdue').textContent=open.filter(c=>c.sla_due_at&&new Date(c.sla_due_at)<new Date()).length;
 $('statResolved').textContent=cases.filter(c=>['resolved','closed'].includes(c.status)).length;
 $('caseList').innerHTML=rows.map(c=>'<article class="case"><div class="case-main"><strong>'+esc(c.subject)+'</strong><p class="muted">'+esc(c.company_name||'جهة غير محددة')+' · '+(c.target_type==='tenant'?'شركة':'موزع')+' · '+esc(statusLabels[c.status]||c.status)+'</p><p class="muted">'+esc(priorityLabels[c.priority]||c.priority)+' · SLA: '+new Date(c.sla_due_at).toLocaleString('ar-EG')+'</p><p>'+esc(c.last_message||'')+'</p></div><div class="actions"><button class="soft" data-open="'+esc(c.case_id)+'">فتح التذكرة</button></div></article>').join('')||'<div class="empty">لا توجد تذاكر مطابقة للتصفية.</div>';
}
async function openCase(id){
 activeCase=id;$('thread').style.display='block';$('messages').innerHTML='<div class="empty">جارٍ تحميل المحادثة...</div>';
 const {data:d,error}=await db.rpc('commercial_support_case_thread',{p_case_id:id});
 if(error){note('threadMeta','تعذر فتح التذكرة: '+error.message);return;}
 const c=d.case||{};$('threadTitle').textContent=c.subject||'تذكرة دعم';$('threadMeta').textContent=(c.target_type==='tenant'?'شركة':'موزع')+' · '+(statusLabels[c.status]||c.status)+' · '+(priorityLabels[c.priority]||c.priority);
 $('messages').innerHTML=(d.messages||[]).map(m=>'<article class="msg '+(m.is_internal?'internal':'')+'"><div class="muted">'+(m.sender_kind==='staff'?'موظف دعم':m.sender_kind==='reseller'?'الموزع':m.sender_kind==='company'?'الشركة':'النظام')+(m.is_internal?' · ملاحظة داخلية':'')+' · '+new Date(m.created_at).toLocaleString('ar-EG')+'</div>'+esc(m.body)+'</article>').join('')||'<div class="empty">لا توجد رسائل.</div>';
 $('auditList').innerHTML=(d.audit||[]).map(a=>'<article class="case"><strong>'+esc(a.action)+'</strong><div class="muted">'+new Date(a.created_at).toLocaleString('ar-EG')+' · '+esc(a.reason||'')+'</div></article>').join('')||'<div class="muted">لا يوجد سجل إجراءات بعد.</div>';
 $('assistList').innerHTML=(d.assist_sessions||[]).map(a=>'<article class="case"><strong>جلسة مساعدة: '+esc(a.status)+'</strong><div class="muted">'+esc(a.scope_label)+' · تنتهي: '+(a.expires_at?new Date(a.expires_at).toLocaleString('ar-EG'):'بانتظار الموافقة')+'</div></article>').join('');
 $('thread').scrollIntoView({behavior:'smooth',block:'start'});
 if(isOwner){$('assignee').innerHTML='<option value="">اختر الموظف</option>'+staff.filter(s=>s.is_active).map(s=>'<option value="'+esc(s.user_id)+'">'+esc(s.user_id)+' · المستوى '+s.support_level+'</option>').join('');}
 else{
  const {data:agents,error:agentsError}=await db.rpc('commercial_support_list_staff',{p_case_id:id});
  $('assignee').innerHTML='<option value="">اختر الموظف</option>'+((agents||[]).map(s=>'<option value="'+esc(s.user_id)+'">'+esc(s.user_id)+' · المستوى '+s.support_level+'</option>').join(''));
  $('assignButton').disabled=!!agentsError;$('assignee').disabled=!!agentsError;
  $('assignButton').title=agentsError?'توزيع التذاكر متاح للمستوى الثاني والثالث مع صلاحية assign':'';
 }
}
async function refresh(){await load();if(activeCase)await openCase(activeCase);}
$('loginForm').addEventListener('submit',async e=>{e.preventDefault();$('loginButton').disabled=true;try{const {error}=await db.auth.signInWithPassword({email:$('email').value.trim(),password:$('password').value});if(error)throw error;user=(await db.auth.getUser()).data.user;await load();showLogin(false);}catch(err){note('loginMessage','تعذر الدخول: '+err.message);}finally{$('loginButton').disabled=false;}});
$('logout').addEventListener('click',async()=>{await db.auth.signOut();showLogin(true);});
$('refresh').addEventListener('click',()=>refresh().catch(e=>alert(e.message)));
$('filterStatus').addEventListener('change',renderCases);$('filterTarget').addEventListener('change',renderCases);
$('caseList').addEventListener('click',e=>{const b=e.target.closest('[data-open]');if(b)openCase(b.dataset.open);});
$('closeThread').addEventListener('click',()=>{$('thread').style.display='none';activeCase=null;});
$('replyForm').addEventListener('submit',async e=>{e.preventDefault();if(!activeCase)return;const b=e.currentTarget.querySelector('button');b.disabled=true;try{const {error}=await db.rpc('commercial_support_reply_case',{p_case_id:activeCase,p_body:$('replyBody').value.trim(),p_is_internal:$('internalNote').checked});if(error)throw error;$('replyBody').value='';$('internalNote').checked=false;await refresh();}catch(err){alert('تعذر إرسال الرد: '+err.message);}finally{b.disabled=false;}});
$('assignButton').addEventListener('click',async()=>{if(!activeCase)return;const id=$('assignee').value;if(!id){alert('اختر الموظف أولًا');return;}const {error}=await db.rpc('commercial_support_assign_case',{p_case_id:activeCase,p_assignee:id,p_reason:$('assignReason').value.trim()});if(error){alert(error.message);return;}await refresh();});
$('statusButton').addEventListener('click',async()=>{if(!activeCase)return;const {error}=await db.rpc('commercial_support_set_case_status',{p_case_id:activeCase,p_status:$('nextStatus').value,p_reason:$('statusReason').value.trim()});if(error){alert(error.message);return;}await refresh();});
$('assistButton').addEventListener('click',async()=>{if(!activeCase)return;const scope=$('assistScope').value.trim();if(!scope){alert('اكتب نطاق المساعدة المطلوب');return;}const {error,data}=await db.rpc('commercial_support_request_assist',{p_case_id:activeCase,p_scope_label:scope});if(error){alert(error.message);return;}alert('تم إرسال طلب الموافقة إلى مسؤول الشركة. لن تبدأ جلسة المساعدة قبل الموافقة.');$('assistScope').value='';await refresh();});
$('staffList').addEventListener('click',async e=>{const b=e.target.closest('[data-toggle-staff]');if(!b)return;b.disabled=true;const s=staff.find(x=>x.user_id===b.dataset.toggleStaff);if(!s)return;const {error}=await db.rpc('commercial_owner_set_support_staff',{p_user_id:s.user_id,p_support_level:s.support_level,p_is_active:b.dataset.active==='true',p_scope_type:s.scope_type,p_scope_id:s.scope_id||null,p_capabilities:s.capabilities||['view','reply']});if(error){alert(error.message);b.disabled=false;return;}await refresh();});
$('saveStaff').addEventListener('click',async()=>{const id=$('staffUserId').value.trim(),level=Number($('staffLevel').value),scope=$('staffScope').value,scopeId=$('staffScopeId').value.trim()||null,caps=[...document.querySelectorAll('.checkrow input:checked')].map(x=>x.value);if(!id){alert('أدخل UUID لحساب الموظف');return;}if(scope!=='all'&&!scopeId){alert('أدخل UUID للشركة أو الموزع');return;}const {error}=await db.rpc('commercial_owner_set_support_staff',{p_user_id:id,p_support_level:level,p_is_active:true,p_scope_type:scope,p_scope_id:scopeId,p_capabilities:caps});if(error){alert(error.message);return;}alert('تم حفظ صلاحيات موظف الدعم.');$('staffUserId').value='';await refresh();});
(async()=>{try{const {data}=await db.auth.getUser();user=data?.user;if(user){await load();showLogin(false);}else showLogin(true);}catch(e){showLogin(true);note('loginMessage',e.message);}})();
})();