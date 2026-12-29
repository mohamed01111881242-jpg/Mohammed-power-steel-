(()=>{'use strict';
const SUPABASE_URL='https://llkxjglbxxsrhagjfhqx.supabase.co',KEY='sb_publishable_Z4CXAYTHYLxM5jHWC42blQ_vMIJYqAY',db=window.supabase?.createClient?.(SUPABASE_URL,KEY),$=id=>document.getElementById(id);
let companies=[],tenantId='',team=null;const requestedTenantId=new URLSearchParams(window.location.search).get('tenant_id');
function esc(v){return String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));}
function msg(id,value,error=false){const e=$(id);e.textContent=value;e.classList.remove('hidden','error');if(error)e.classList.add('error');}
function show(app){$('loginPanel').classList.toggle('hidden',app);$('appPanel').classList.toggle('hidden',!app);}
async function loadCompanies(){
 const {data,error}=await db.rpc('commercial_tenant_my_companies');if(error)throw error;
 companies=(data||[]).filter(x=>['owner','admin'].includes(x.member_role));
 $('tenantSelect').innerHTML=companies.map(x=>'<option value="'+esc(x.tenant_id)+'">'+esc(x.display_name)+' — '+esc(x.tenant_status)+'</option>').join()||'<option value="">لا توجد شركات بصلاحية إدارة الفريق</option>';
 if(!companies.length){$('inviteForm').classList.add('hidden');$('memberList').textContent='لا توجد شركة متاحة لإدارة الفريق.';return;}
 const requested=requestedTenantId?companies.find(x=>x.tenant_id===requestedTenantId):null;if(requestedTenantId&&!requested)throw new Error('الشركة المطلوبة غير متاحة أو لا تملك صلاحية إدارة فريقها.');
 if(requested)$('tenantSelect').value=requested.tenant_id;
 const returnLink=$('returnCompanyLink');if(returnLink)returnLink.href='./company.html'+(requestedTenantId?'?tenant_id='+encodeURIComponent(requestedTenantId):'');
 $('inviteForm').classList.remove('hidden');tenantId=$('tenantSelect').value;await loadTeam();
}
async function loadTeam(){
 tenantId=$('tenantSelect').value;if(!tenantId)return;
 const {data,error}=await db.rpc('commercial_tenant_team_dashboard',{p_tenant_id:tenantId});if(error)throw error;team=data||{};
 const rows=team.members||[];
 $('memberList').innerHTML=rows.map(m=>'<article class="member"><div class="top"><strong>'+esc(m.email||m.user_id)+'</strong><span class="muted">'+(m.member_role==='owner'?'مالك الشركة':m.member_role==='admin'?'مدير':'موظف')+' · '+esc(m.membership_status)+'</span></div><div class="muted">تاريخ الإضافة: '+(m.invited_at?new Date(m.invited_at).toLocaleDateString('ar-EG'):'—')+'</div>'+(m.member_role==='owner'?'':('<div class="grid" style="margin-top:8px"><label class="field">الدور<select data-role="'+esc(m.id)+'"><option value="member" '+(m.member_role==='member'?'selected':'')+'>موظف</option><option value="admin" '+(m.member_role==='admin'?'selected':'')+'>مدير</option></select></label><label class="field">الحالة<select data-status="'+esc(m.id)+'"><option value="active" '+(m.membership_status==='active'?'selected':'')+'>نشط</option><option value="suspended" '+(m.membership_status==='suspended'?'selected':'')+'>موقوف مؤقتًا</option><option value="revoked" '+(m.membership_status==='revoked'?'selected':'')+'>ملغي</option></select></label><div><button data-save-member="'+esc(m.id)+'">حفظ الصلاحيات</button></div></div>'))+'</article>').join('')||'<p class="muted">لا يوجد أعضاء بعد.</p>';
}
$('loginForm').addEventListener('submit',async e=>{e.preventDefault();$('loginButton').disabled=true;try{const {data,error}=await db.auth.signInWithPassword({email:$('email').value.trim(),password:$('password').value});if(error)throw error;await loadCompanies();show(true);}catch(e){msg('loginStatus',e.message||String(e),true);}finally{$('loginButton').disabled=false;}});
$('tenantSelect').addEventListener('change',()=>loadTeam().catch(e=>msg('teamStatus',e.message||String(e),true)));
$('inviteForm').addEventListener('submit',async e=>{e.preventDefault();const b=$('inviteButton');b.disabled=true;try{const {data,error}=await db.rpc('commercial_tenant_invite_member',{p_tenant_id:tenantId,p_email:$('inviteEmail').value.trim(),p_member_role:$('inviteRole').value});if(error)throw error;const url=location.origin+location.pathname.replace(/[^/]*$/,'')+'tenant-invite.html?tenant_id='+encodeURIComponent(tenantId);try{await navigator.clipboard.writeText(url);msg('inviteStatus','تم إنشاء الدعوة ونسخ رابط القبول. أرسله للموظف ليقبل الدعوة من حسابه في معارف.');}catch{msg('inviteStatus','تم إنشاء الدعوة. انسخ رابط القبول التالي وأرسله للموظف: '+url);}$('inviteEmail').value='';await loadTeam();}catch(e){msg('inviteStatus',e.message||String(e),true);}finally{b.disabled=false;}});
$('memberList').addEventListener('click',async e=>{const b=e.target.closest('[data-save-member]');if(!b)return;const id=b.dataset.saveMember;b.disabled=true;try{const role=$('memberList').querySelector('[data-role="'+id+'"]').value,status=$('memberList').querySelector('[data-status="'+id+'"]').value;const {error}=await db.rpc('commercial_tenant_update_member',{p_tenant_id:tenantId,p_member_id:id,p_member_role:role,p_membership_status:status});if(error)throw error;msg('teamStatus','تم حفظ صلاحيات العضو وتسجيل التغيير.');await loadTeam();}catch(e){msg('teamStatus',e.message||String(e),true);}finally{b.disabled=false;}});
$('logoutButton').addEventListener('click',async()=>{await db.auth.signOut();companies=[];team=null;show(false);});
(async()=>{if(!db)throw new Error('تعذر تحميل خدمة الحسابات');const {data}=await db.auth.getSession();if(data.session){await loadCompanies();show(true);}})().catch(e=>msg('loginStatus',e.message||String(e),true));
})();