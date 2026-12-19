(()=>{'use strict';
const URL='https://llkxjglbxxsrhagjfhqx.supabase.co',KEY='sb_publishable_Z4CXAYTHYLxM5jHWC42blQ_vMIJYqAY';
const db=window.supabase.createClient(URL,KEY),$=id=>document.getElementById(id);
const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const types={add_restaurant:'إضافة مطعم',add_branch:'إضافة فرع',add_service:'إضافة خدمة',add_feature:'إضافة ميزة',change:'تعديل أو تخصيص',technical_issue:'عطل فني'};
const statuses={submitted:'جديد - بانتظار المراجعة',approved:'تمت الموافقة',in_progress:'قيد التنفيذ',waiting_company:'بانتظار معلومات من الشركة',ready_for_review:'جاهز لمراجعة الإدارة',approved_for_activation:'تم اعتماد التفعيل',rejected:'مرفوض',cancelled:'ملغي'};
let user=null,companies=[],owner=false,staff=false,activeRequest=null,activeOrganizationId=null,companyGrants=[];
function notice(id,message,error=false){const e=$(id);e.textContent=message;e.classList.remove('hidden','error');if(error)e.classList.add('error');}
function hide(id){$(id).classList.add('hidden');}
async function init(){
 const {data,error}=await db.auth.getUser();user=data?.user;
 if(error||!user){notice('authStatus','سجل الدخول أولًا من حساب شركتك أو حساب الدعم.',true);return;}
 const memberships=await db.from('memberships').select('organization_id,member_role,organizations!inner(id,name,account_type)').eq('user_id',user.id);
 if(!memberships.error)companies=(memberships.data||[]).filter(x=>x.organizations?.account_type==='company'&&['owner','admin'].includes(x.member_role)).map(x=>x.organizations);
 if(companies.length){
  $('companySelect').innerHTML=companies.map(c=>'<option value="'+esc(c.id)+'">'+esc(c.name)+'</option>').join('');
  $('companyArea').classList.remove('hidden');$('myRequestsArea').classList.remove('hidden');
  await loadMine();
 }
 const access=await db.rpc('get_my_platform_staff_access');
 if(!access.error&&access.data){
  owner=access.data.status==='owner';
  if(owner){$('grantArea').classList.remove('hidden');await loadGrantOptions();await loadGrants();await loadAudit();}
 }
 const queueProbe=await db.rpc('commercial_support_list_company_requests',{p_status:null,p_organization_id:null});
 if(!queueProbe.error){$('supportArea').classList.remove('hidden');staff=true;renderQueue(queueProbe.data||[]);}
 if(!companies.length&&!staff&&!owner)notice('authStatus','حسابك لا يملك شركة بصلاحية مالك/مدير، ولا يملك تفويض دعم تجاري. اطلب من مالك معارف ربط حساب الشركة أو منحك التفويض المناسب.',true);
 else notice('authStatus','تم التحقق من الحساب والصلاحيات. كل إجراء سيُراجع مرة أخرى داخل قاعدة البيانات.');
}
async function loadMine(){
 const orgId=$('companySelect').value;if(!orgId)return;
 const {data,error}=await db.rpc('commercial_list_my_company_requests',{p_organization_id:orgId});
 if(error){$('myRequests').textContent='تعذر تحميل الطلبات: '+error.message;return;}
 $('myRequests').innerHTML=(data||[]).map(r=>'<article class="item"><div class="itemhead"><strong>'+esc(r.subject)+'</strong><span class="pill">'+esc(statuses[r.status]||r.status)+'</span></div><p class="muted">'+esc(types[r.request_type]||r.request_type)+' · '+new Date(r.created_at).toLocaleString('ar-EG')+'</p><p>'+esc(r.details)+'</p>'+(r.review_note?'<p class="muted">ملاحظة معارف: '+esc(r.review_note)+'</p>':'')+'<div class="actions"><button class="soft" data-detail="'+esc(r.request_id)+'" data-org="'+esc(r.organization_id)+'">السجل والمرفقات</button></div></article>').join('')||'<div class="item muted">لا توجد طلبات حتى الآن.</div>';
}
async function uploadFiles(requestId,orgId,fileList){
 const files=[...(fileList||$('files').files||[])];if(!files.length)return [];
 const saved=[];
 for(const file of files){
  if(file.size>10485760)throw new Error('الملف '+file.name+' أكبر من 10 ميجابايت.');
  if(!['image/jpeg','image/png','image/webp','application/pdf','text/plain'].includes(file.type))throw new Error('نوع الملف غير مسموح: '+file.name);
  const safe=file.name.replace(/[^a-zA-Z0-9._-]/g,'_').slice(-120)||'attachment';
  const path=orgId+'/'+requestId+'/'+crypto.randomUUID()+'-'+safe;
  const up=await db.storage.from('commercial-company-requests').upload(path,file,{upsert:false,contentType:file.type});
  if(up.error)throw up.error;
  const reg=await db.rpc('commercial_register_company_request_attachment',{p_request_id:requestId,p_object_path:path,p_file_name:file.name.slice(0,180),p_content_type:file.type,p_size_bytes:file.size});
  if(reg.error)throw reg.error;saved.push(file.name);
 }
 return saved;
}
async function submitRequest(){
 const orgId=$('companySelect').value;
 if(!orgId){notice('companyNotice','اختر الشركة أولًا.',true);return;}
 const subject=$('subject').value.trim(),details=$('details').value.trim();
 if(subject.length<4||!details){notice('companyNotice','اكتب عنوانًا واضحًا وتفاصيل الطلب.',true);return;}
 $('submitRequest').disabled=true;
 const result=await db.rpc('commercial_create_company_request',{p_organization_id:orgId,p_request_type:$('requestType').value,p_subject:subject,p_details:details,p_requested_data:{source:'company_portal'},p_priority:$('priority').value});
 if(result.error){notice('companyNotice','تعذر إرسال الطلب: '+result.error.message,true);$('submitRequest').disabled=false;return;}
 try{const files=await uploadFiles(result.data,orgId,$('files').files);notice('companyNotice','تم إرسال الطلب بنجاح. '+(files.length?'تم إرفاق '+files.length+' ملف.':'')+' يمكنك متابعة حالته من طلباتي.');}
 catch(e){notice('companyNotice','تم إنشاء الطلب، لكن تعذر رفع أحد المرفقات: '+(e.message||e)+' . افتح تفاصيل الطلب وأعد رفع الملف.',true);}
 $('subject').value='';$('details').value='';$('files').value='';$('submitRequest').disabled=false;await loadMine();
}
async function showDetail(id,orgId){
 activeRequest=id;activeOrganizationId=orgId||activeOrganizationId;const box=$('requestDetail');box.classList.remove('hidden');box.innerHTML='<div class="item">جارٍ تحميل السجل والمحادثة والمرفقات...</div>';
 const [timeline,files,messages,permissions]=await Promise.all([
  db.rpc('commercial_company_request_timeline',{p_request_id:id}),
  db.rpc('commercial_list_company_request_attachments',{p_request_id:id}),
  db.rpc('commercial_company_request_messages',{p_request_id:id}),
  db.rpc('commercial_company_request_permissions',{p_request_id:id})
 ]);
 let h='<section class="item"><h3>سجل الطلب</h3>';
 if(timeline.error)h+='<p class="muted">'+esc(timeline.error.message)+'</p>';
 else h+=(timeline.data||[]).map(e=>'<p class="muted">'+new Date(e.created_at).toLocaleString('ar-EG')+' · '+esc(e.event_type)+' · '+esc(e.note||statuses[e.new_status]||'')+'</p>').join('')||'<p class="muted">لا توجد تحديثات إضافية.</p>';
 h+='<h3>المحادثة مع معارف</h3><div class="cards">';
 if(messages.error)h+='<p class="muted">'+esc(messages.error.message)+'</p>';
 else h+=(messages.data||[]).map(m=>'<div class="item"><div class="muted">'+esc(m.sender_role==='requester'?'الشركة':m.sender_role==='supervisor'?'إدارة معارف':'موظف الدعم')+(m.is_internal?' · ملاحظة داخلية':'')+' · '+new Date(m.created_at).toLocaleString('ar-EG')+'</div>'+esc(m.body)+'</div>').join('')||'<p class="muted">لم تبدأ المحادثة بعد.</p>';
 h+='</div>';
 const replyAllowed=!messages.error&&permissions.data?.[0]?.can_reply;
 if(permissions.data?.[0]?.can_attach){
  h+='<label for="detailFiles">إضافة مرفقات</label><input id="detailFiles" type="file" multiple accept="image/jpeg,image/png,image/webp,application/pdf,text/plain"><div class="actions"><button data-add-files="'+esc(id)+'">رفع المرفقات</button></div>';
 }
 if(replyAllowed){
  h+='<label for="detailReply">إضافة رد</label><textarea id="detailReply" maxlength="4000" placeholder="اكتب رسالتك لفريق معارف..."></textarea>';
  if(permissions.data?.[0]?.can_send_internal)h+='<label><input id="detailInternal" type="checkbox" style="width:auto"> ملاحظة داخلية لفريق الدعم فقط</label>';
  h+='<div class="actions"><button data-send-reply="'+esc(id)+'">إرسال الرد</button></div>';
 }
 h+='<h3>المرفقات</h3>';
 if(files.error)h+='<p class="muted">'+esc(files.error.message)+'</p>';
 else for(const f of files.data||[]){const signed=await db.storage.from('commercial-company-requests').createSignedUrl(f.object_path,3600);h+='<p><a target="_blank" rel="noopener" href="'+esc(signed.data?.signedUrl||'#')+'">'+esc(f.file_name)+'</a> <small class="muted">('+Math.ceil(f.size_bytes/1024)+' KB)</small></p>';}
 h+='<button class="soft" id="hideDetail">إغلاق التفاصيل</button></section>';box.innerHTML=h;$('hideDetail').onclick=()=>box.classList.add('hidden');
}
function renderQueue(rows){
 $('supportQueue').innerHTML=(rows||[]).map(r=>{
  const assigned=r.assigned_to===user.id,hasAssignee=!!r.assigned_to;
  const options=[];
  if(owner||(r.can_prepare&&assigned))options.push('<option value="approved">موافقة وبدء التجهيز</option><option value="in_progress">قيد التنفيذ</option><option value="waiting_company">بانتظار الشركة</option><option value="ready_for_review">إرسال للإدارة للمراجعة</option>');
  if(r.can_approve)options.push('<option value="approved_for_activation">اعتماد التفعيل النهائي</option><option value="rejected">رفض الطلب</option>');
  const controls=options.length?'<div class="grid"><div><label>تحديث الحالة</label><select data-next="'+esc(r.request_id)+'">'+options.join('')+'</select></div><div><label>ملاحظة للطلب</label><input data-note="'+esc(r.request_id)+'" maxlength="1000" placeholder="اكتب ما تم أو المطلوب"></div></div><div class="actions"><button data-update="'+esc(r.request_id)+'">حفظ التحديث</button></div>':'<p class="muted">'+(r.can_prepare&&!hasAssignee?'الطلب لم يستلمه أحد بعد. استلمه قبل التنفيذ.':hasAssignee&&!assigned&&!owner?'الطلب مسند إلى موظف آخر.':'صلاحية قراءة فقط.')+'</p>';
  const claim=r.can_prepare&&!hasAssignee&&!owner?'<div class="actions"><button data-claim="'+esc(r.request_id)+'">استلام الطلب لنفسي</button></div>':'';
  const grantOptions=companyGrants.filter(g=>g.organization_id===r.organization_id&&g.is_active&&g.staff_user_id!==user.id&&(g.permissions.includes('commercial.requests.prepare')||g.permissions.includes('commercial.requests.approve')));
  const currentMissing=r.assigned_to&&!grantOptions.some(g=>g.staff_user_id===r.assigned_to);
  const assign=owner?'<div class="grid"><div><label>إسناد لموظف مفوض</label><select data-assign="'+esc(r.request_id)+'"><option value="" '+(!r.assigned_to?'selected':'')+'>إلغاء الإسناد</option>'+(currentMissing?'<option value="'+esc(r.assigned_to)+'" selected>الموظف الحالي (راجع التفويض)</option>':'')+grantOptions.map(g=>'<option value="'+esc(g.staff_user_id)+'" '+(g.staff_user_id===r.assigned_to?'selected':'')+'>'+esc(g.staff_name||g.staff_email)+'</option>').join('')+'</select></div><div><label>سبب الإسناد</label><input data-assign-note="'+esc(r.request_id)+'" maxlength="500" placeholder="اختياري"></div></div><div class="actions"><button class="soft" data-assign-save="'+esc(r.request_id)+'">حفظ الإسناد</button></div>':'';
  const assigneeText=hasAssignee?(assigned?' · مسند إليك':' · مسند لموظف آخر'):' · غير مسند';
  return '<article class="item"><div class="itemhead"><strong>'+esc(r.organization_name)+' · '+esc(r.subject)+'</strong><span class="pill">'+esc(statuses[r.status]||r.status)+'</span></div><p class="muted">'+esc(types[r.request_type]||r.request_type)+' · '+esc(r.requester_name||'')+' · '+new Date(r.created_at).toLocaleString('ar-EG')+assigneeText+'</p><p>'+esc(r.details)+'</p>'+(r.review_note?'<p class="muted">آخر ملاحظة: '+esc(r.review_note)+'</p>':'')+claim+controls+assign+'<div class="actions"><button class="soft" data-detail="'+esc(r.request_id)+'" data-org="'+esc(r.organization_id)+'">السجل والمرفقات</button></div></article>';
 }).join('')||'<div class="item muted">لا توجد طلبات في نطاق التفويض الحالي.</div>';
}
async function loadQueue(){
 const {data,error}=await db.rpc('commercial_support_list_company_requests',{p_status:$('queueStatus').value||null,p_organization_id:null});
 if(error){$('supportQueue').innerHTML='<div class="item">'+esc(error.message)+'</div>';return;}
 renderQueue(data||[]);
}
async function updateRequest(id){
 const status=$('supportQueue').querySelector('[data-next="'+id+'"]').value;
 const note=$('supportQueue').querySelector('[data-note="'+id+'"]').value;
 const result=await db.rpc('commercial_support_update_company_request',{p_request_id:id,p_new_status:status,p_note:note||null});
 if(result.error){alert('لم يتم حفظ التحديث: '+result.error.message);return;}
 await loadQueue();
}
async function loadGrantOptions(){
 const [staffList,orgList]=await Promise.all([
  db.rpc('admin_list_platform_staff'),
  db.from('organizations').select('id,name').eq('account_type','company').order('name')
 ]);
 if(staffList.error||orgList.error){notice('grantNotice','تعذر تحميل الموظفين أو الشركات: '+(staffList.error?.message||orgList.error?.message),true);return;}
 $('grantStaff').innerHTML=(staffList.data||[]).filter(x=>x.is_active).map(s=>'<option value="'+esc(s.user_id)+'">'+esc(s.full_name||s.email)+'</option>').join('');
 $('grantCompany').innerHTML=(orgList.data||[]).map(o=>'<option value="'+esc(o.id)+'">'+esc(o.name)+'</option>').join('');
}
async function loadGrants(){
 const {data,error}=await db.rpc('commercial_owner_list_company_support_grants',{p_organization_id:null});
 if(error){$('grantList').textContent=error.message;return;}
 companyGrants=data||[];
 $('grantList').innerHTML=(data||[]).map(g=>'<article class="item"><strong>'+esc(g.staff_name||g.staff_email)+' · '+esc(g.organization_name)+'</strong><p class="muted">'+esc(g.permissions.join('، '))+'</p><p class="muted">'+(g.is_active?'تفويض نشط':'تفويض موقوف')+' · '+(g.valid_until?'ينتهي '+new Date(g.valid_until).toLocaleString('ar-EG'):'دون تاريخ انتهاء')+'</p><div class="actions"><button class="danger" data-revoke-grant="'+esc(g.staff_user_id)+'" data-org="'+esc(g.organization_id)+'">إلغاء التفويض فورًا</button></div></article>').join('')||'<div class="item muted">لا توجد تفويضات حتى الآن.</div>';
}
async function loadAudit(){
 const box=$('auditList');if(!box)return;
 const {data,error}=await db.rpc('commercial_owner_list_company_request_audit',{p_organization_id:null,p_limit:100});
 if(error){box.textContent='تعذر تحميل سجل التدقيق: '+error.message;return;}
 box.innerHTML=(data||[]).map(a=>'<article class="item"><div class="itemhead"><strong>'+esc(a.action)+'</strong><span class="pill">'+new Date(a.created_at).toLocaleString('ar-EG')+'</span></div><p class="muted">'+esc(a.organization_name||a.organization_id||'—')+' · '+esc(a.actor_name||a.actor_user_id||'—')+'</p><p class="muted">'+esc(a.entity_type)+' · '+esc(a.entity_id)+'</p><details><summary>تفاصيل العملية</summary><pre style="white-space:pre-wrap;overflow-wrap:anywhere">'+esc(JSON.stringify(a.details||{},null,2))+'</pre></details></article>').join('')||'<div class="item muted">لا توجد عمليات مسجلة بعد.</div>';
}
async function saveGrant(){
 const permissions=[...$('grantPermissions').querySelectorAll('input:checked')].map(x=>x.value);
 if(!permissions.length){notice('grantNotice','اختر صلاحية واحدة على الأقل.',true);return;}
 const expiry=$('grantExpiry').value?new Date($('grantExpiry').value).toISOString():null;
 const {data,error}=await db.rpc('commercial_owner_set_company_support_grant',{
  p_staff_user_id:$('grantStaff').value,p_organization_id:$('grantCompany').value,
  p_permissions:permissions,p_is_active:true,p_valid_until:expiry
 });
 if(error){notice('grantNotice','تعذر حفظ التفويض: '+error.message,true);return;}
 notice('grantNotice','تم حفظ التفويض بنجاح.');await loadGrants();
}
document.addEventListener('click',async e=>{
 const detail=e.target.closest('[data-detail]');if(detail){showDetail(detail.dataset.detail,detail.dataset.org);return;}
 const update=e.target.closest('[data-update]');if(update){await updateRequest(update.dataset.update);return;}
 const claim=e.target.closest('[data-claim]');if(claim){
  claim.disabled=true;const result=await db.rpc('commercial_support_claim_company_request',{p_request_id:claim.dataset.claim});
  if(result.error){alert('تعذر استلام الطلب: '+result.error.message);claim.disabled=false;return;}
  await loadQueue();return;
 }
 const assign=e.target.closest('[data-assign-save]');if(assign){
  const target=$('supportQueue').querySelector('[data-assign="'+assign.dataset.assignSave+'"]').value||null;
  const reason=$('supportQueue').querySelector('[data-assign-note="'+assign.dataset.assignSave+'"]').value||null;
  const result=await db.rpc('commercial_owner_assign_company_request',{p_request_id:assign.dataset.assignSave,p_staff_user_id:target,p_reason:reason});
  if(result.error){alert('تعذر حفظ الإسناد: '+result.error.message);return;}
  await loadQueue();return;
 }
 const addFiles=e.target.closest('[data-add-files]');if(addFiles){
  const files=$('detailFiles').files;
  if(!files.length){alert('اختر ملفًا واحدًا على الأقل.');return;}
  addFiles.disabled=true;
  try{await uploadFiles(addFiles.dataset.addFiles,activeOrganizationId,files);await showDetail(addFiles.dataset.addFiles,activeOrganizationId);}
  catch(err){alert('تعذر رفع المرفق: '+(err.message||err));addFiles.disabled=false;}
  return;
 }
 const reply=e.target.closest('[data-send-reply]');if(reply){
  const body=$('detailReply').value.trim(),internal=$('detailInternal')?.checked||false;
  if(!body){alert('اكتب الرد أولًا.');return;}
  reply.disabled=true;
  const result=await db.rpc('commercial_company_request_reply',{p_request_id:reply.dataset.sendReply,p_body:body,p_is_internal:internal});
  if(result.error){alert('تعذر إرسال الرد: '+result.error.message);reply.disabled=false;return;}
  await showDetail(reply.dataset.sendReply);
  return;
 }
 const revoke=e.target.closest('[data-revoke-grant]');if(revoke){
  if(!confirm('هل تريد إلغاء تفويض هذا الموظف عن هذه الشركة فورًا؟'))return;
  const result=await db.rpc('commercial_owner_set_company_support_grant',{p_staff_user_id:revoke.dataset.revokeGrant,p_organization_id:revoke.dataset.org,p_permissions:[],p_is_active:false,p_valid_until:null});
  if(result.error){alert('تعذر إلغاء التفويض: '+result.error.message);return;}
  await loadGrants();
 }
});
$('submitRequest').addEventListener('click',submitRequest);
$('refreshMine').addEventListener('click',loadMine);
$('companySelect').addEventListener('change',loadMine);
$('refreshQueue').addEventListener('click',loadQueue);
$('queueStatus').addEventListener('change',loadQueue);
$('saveGrant').addEventListener('click',saveGrant);
$('refreshAudit').addEventListener('click',loadAudit);
init();
})();