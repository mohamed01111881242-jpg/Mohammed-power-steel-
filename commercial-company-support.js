(()=>{'use strict';
const db=window.supabase.createClient('https://llkxjglbxxsrhagjfhqx.supabase.co','sb_publishable_Z4CXAYTHYLxM5jHWC42blQ_vMIJYqAY'),$=id=>document.getElementById(id);window.MAAREF_ADMIN_DB=db;
const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
let targets=[],cases=[],active=null;const requestedTenantId=new URLSearchParams(window.location.search).get('tenant_id');
function show(yes){$('login').style.display=yes?'block':'none';$('app').style.display=yes?'none':'block';}
async function init(){
 const {data}=await db.auth.getUser();if(!data.user){show(true);return;}show(false);
 const {data:directory,error:directoryError}=await db.rpc('commercial_support_my_targets');
 if(directoryError)throw directoryError;
 targets=[...(directory?.companies||[]),...(directory?.resellers||[])].map(x=>({type:x.type,id:x.id,name:x.name+(x.type==='tenant'?' · شركة':' · موزع')}));
 if(requestedTenantId){const selected=targets.find(x=>x.type==='tenant'&&x.id===requestedTenantId);if(!selected)throw new Error('الشركة المطلوبة غير موجودة ضمن حساباتك المصرح بها.');targets=targets.filter(x=>x.type==='tenant'&&x.id===requestedTenantId);}
 $('target').innerHTML=targets.map(x=>'<option value="'+x.type+':'+x.id+'">'+esc(x.name)+'</option>').join('')||'<option value="">لا يوجد حساب مخوّل لفتح تذكرة</option>';
 await refresh();
}
async function refresh(){
 const [a,b]=await Promise.all([db.rpc('commercial_support_my_cases'),db.rpc('commercial_support_pending_assist')]);
 if(a.error){$('cases').textContent=a.error.message;}else{cases=a.data||[];$('cases').innerHTML=cases.map(c=>'<article class="case"><div><strong>'+esc(c.subject)+'</strong><div class="muted">'+esc(c.company_name||'')+' · '+(c.target_type==='tenant'?'شركة':'موزع')+' · '+esc(c.status)+' · '+esc(c.priority)+'</div><p>'+esc(c.last_message||'')+'</p></div><button class="soft" data-open="'+esc(c.case_id)+'">فتح المحادثة</button></article>').join('')||'<div class="empty">لا توجد تذاكر سابقة.</div>';}
 if(b.error){$('approvals').textContent=b.error.message;}else{$('approvals').innerHTML=(b.data||[]).map(x=>'<article class="case"><div><strong>'+esc(x.company_name)+' · '+esc(x.subject)+'</strong><div class="muted">نطاق المساعدة: '+esc(x.scope_label)+' · تاريخ الطلب: '+new Date(x.requested_at).toLocaleString('ar-EG')+'</div></div><div style="display:flex;gap:7px"><button data-approve="'+esc(x.session_id)+'">موافقة</button><button class="danger" data-reject="'+esc(x.session_id)+'">رفض</button></div></article>').join('')||'<div class="empty">لا توجد طلبات معلقة.</div>';}
}
async function open(id){
 active=id;const {data,error}=await db.rpc('commercial_support_case_thread',{p_case_id:id});if(error){alert(error.message);return;}
 $('thread').style.display='block';$('threadTitle').textContent=data.case?.subject||'محادثة الدعم';
 $('messages').innerHTML=(data.messages||[]).map(m=>'<article class="msg"><div class="muted">'+(m.sender_kind==='staff'?'دعم معارف':'الشركة/الموزع')+' · '+new Date(m.created_at).toLocaleString('ar-EG')+'</div>'+esc(m.body)+'</article>').join('')||'<div class="empty">لا توجد رسائل.</div>';
 $('thread').scrollIntoView({behavior:'smooth',block:'start'});
}
$('loginForm').addEventListener('submit',async e=>{e.preventDefault();const {error}=await db.auth.signInWithPassword({email:$('email').value.trim(),password:$('password').value});if(error){$('loginMessage').textContent=error.message;return;}await init();});
$('createForm').addEventListener('submit',async e=>{e.preventDefault();const [type,id]=($('target').value||'').split(':');if(!type||!id){$('createMessage').textContent='لا يوجد حساب مخوّل لفتح التذكرة.';return;}const b=e.currentTarget.querySelector('button');b.disabled=true;try{const {data,error}=await db.rpc('commercial_support_create_case',{p_target_type:type,p_target_id:id,p_subject:$('subject').value.trim(),p_category:$('category').value,p_priority:$('priority').value,p_message:$('message').value.trim()});if(error)throw error;$('createMessage').textContent='تم إنشاء التذكرة بنجاح.';$('subject').value='';$('message').value='';await refresh();await open(data);}catch(err){$('createMessage').textContent='تعذر إنشاء التذكرة: '+err.message;}finally{b.disabled=false;}});
$('cases').addEventListener('click',e=>{const b=e.target.closest('[data-open]');if(b)open(b.dataset.open);});
$('approvals').addEventListener('click',async e=>{const yes=e.target.closest('[data-approve]'),no=e.target.closest('[data-reject]'),b=yes||no;if(!b)return;b.disabled=true;const {error}=await db.rpc('commercial_support_decide_assist',{p_session_id:b.dataset.approve||b.dataset.reject,p_approve:!!yes});if(error)alert(error.message);else alert(yes?'تمت الموافقة، وستنتهي الجلسة خلال 30 دقيقة.':'تم رفض طلب المساعدة.');await refresh();});
$('replyForm').addEventListener('submit',async e=>{e.preventDefault();if(!active)return;const {error}=await db.rpc('commercial_support_reply_case',{p_case_id:active,p_body:$('reply').value.trim(),p_is_internal:false});if(error){alert(error.message);return;}$('reply').value='';await open(active);await refresh();});
$('refresh').addEventListener('click',refresh);$('closeThread').addEventListener('click',()=>{$('thread').style.display='none';active=null;});
init().catch(e=>{$('loginMessage').textContent=e.message;show(true);});
})();