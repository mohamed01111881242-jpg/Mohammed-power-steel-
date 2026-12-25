(()=>{'use strict';
const URL='https://llkxjglbxxsrhagjfhqx.supabase.co',KEY='sb_publishable_Z4CXAYTHYLxM5jHWC42blQ_vMIJYqAY',db=window.supabase?.createClient?.(URL,KEY),$=id=>document.getElementById(id);
let user=null,data=null,financeData=null,accessTargets=null;const labels={pending:'بانتظار التفعيل',active:'نشط',suspended:'موقوف',terminated:'منتهي',planned:'مخطط',in_development:'قيد التطوير',pilot:'تجريبي',available:'متاح',retired:'متقاعد'};
function msg(id,s,err=false){const e=$(id);e.textContent=s;e.classList.remove('hidden','error');if(err)e.classList.add('error');}
function showLogin(v){$('loginPanel').classList.toggle('hidden',!v);$('appPanel').classList.toggle('hidden',v);}
function esc(v){return String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));}
async function load(){const [a,b,c]=await Promise.all([db.rpc('commercial_owner_dashboard'),db.rpc('commercial_owner_financial_dashboard'),db.rpc('commercial_owner_access_targets')]);if(a.error)throw a.error;if(b.error)throw b.error;if(c.error)throw c.error;data=a.data||{};financeData=b.data||{};accessTargets=c.data||{};render();renderFinance();renderAccessControls();await loadPlanEntitlements();}
function renderPilotLicenseControls(){
 const pilotTenantId='37750f99-02d4-436e-bb12-c26956b6601b';
 const tenants=(accessTargets?.tenants||[]).filter(t=>t.id===pilotTenantId);
 $('pilotLicenseTenant').innerHTML=tenants.map(t=>'<option value="'+esc(t.id)+'">'+esc(t.name)+' — '+esc(t.source_type==='direct'?'مباشرة':'تابعة')+'</option>').join('')||'<option value="">لا توجد شركات</option>';
 const products=(data.products||[]).filter(p=>p.code==='digital_menu');
 $('pilotLicenseProduct').innerHTML=products.map(p=>'<option value="'+esc(p.id)+'">'+esc(p.name)+' — '+esc(p.lifecycle_status)+'</option>').join('')||'<option value="">منتج المنيو غير موجود</option>';
 renderPilotLicensePlans();
}
let pilotReadinessSequence=0,pilotLicenseSubmitting=false;
function renderPilotLicensePlans(){
  const product=(data.products||[]).find(p=>p.id===$('pilotLicenseProduct').value);
  const plans=(product?.plans||[]).filter(p=>p.is_active&&p.code==='pilot_30d'&&Number(p.price)===0&&p.currency==='EGP');
  $('pilotLicensePlan').innerHTML=plans.map(p=>'<option value="'+esc(p.id)+'">'+esc(p.name)+' — '+Number(p.price).toLocaleString('ar-EG')+' '+esc(p.currency)+'</option>').join('')||'<option value="">أنشئ باقة فعالة للمنتج أولاً</option>';
  refreshPilotReadiness();
}
async function refreshPilotReadiness(){
  const sequence=++pilotReadinessSequence,button=$('pilotLicenseButton'),status=$('pilotReadiness');
  button.disabled=true;status.classList.add('error');
  const tenantId='37750f99-02d4-436e-bb12-c26956b6601b',selectedProductId=$('pilotLicenseProduct').value,selectedPlanId=$('pilotLicensePlan').value;
  const tenant=(accessTargets?.tenants||[]).find(t=>t.id===tenantId);
  const product=(data.products||[]).find(p=>p.id===selectedProductId&&p.code==='digital_menu');
  const plan=(product?.plans||[]).find(p=>p.id===selectedPlanId&&p.is_active&&p.code==='pilot_30d'&&Number(p.price)===0&&p.currency==='EGP');
  const checkoutPolicy=(accessTargets?.policies||[]).find(p=>p.scope_type==='tenant'&&p.scope_id===tenantId&&p.capability_key==='tenant.restaurant_checkout_pilot');
  const menuPolicy=(accessTargets?.policies||[]).find(p=>p.scope_type==='tenant'&&p.scope_id===tenantId&&p.capability_key==='tenant.digital_menu_pilot');
  const profilePolicy=(accessTargets?.policies||[]).find(p=>p.scope_type==='tenant'&&p.scope_id===tenantId&&p.capability_key==='tenant.manage_profile');
  const checks=[['الشركة نشطة',!!tenant&&tenant.status==='active'],['المنتج في حالة تجريبية',!!product&&product.lifecycle_status==='pilot'],['باقة مجانية فعالة لمدة التجربة',!!plan],['صلاحية إدارة الهوية والنشر مفعلة',profilePolicy?.is_allowed===true],['صلاحية تعديل المنيو مفعلة للشركة المستهدفة',menuPolicy?.is_allowed===true],['صلاحية إتمام الطلبات مفعلة للشركة المستهدفة',checkoutPolicy?.is_allowed===true]];
  const show=(message,ready=false)=>{if(sequence!==pilotReadinessSequence)return false;status.classList.toggle('error',!ready);status.textContent=message;button.disabled=!ready||pilotLicenseSubmitting;return ready;};
  if(!tenant||!product||!plan||profilePolicy?.is_allowed!==true||menuPolicy?.is_allowed!==true||checkoutPolicy?.is_allowed!==true)return show('فحص الجاهزية: '+checks.map(([label,ok])=>(ok?'✓ ':'✗ ')+label).join(' · '));
  try{
    const {data:rows,error}=await db.rpc('commercial_owner_plan_entitlements',{p_plan_id:plan.id});if(error)throw error;
    if(sequence!==pilotReadinessSequence||selectedProductId!==$('pilotLicenseProduct').value||selectedPlanId!==$('pilotLicensePlan').value)return false;
    const row=(rows||[]).find(x=>x.entitlement_key==='restaurants.max'),entitlementReady=Number(row?.entitlement_value)===1;
    checks.push(['restaurants.max = 1',entitlementReady]);
    return show('فحص الجاهزية: '+checks.map(([label,ok])=>(ok?'✓ ':'✗ ')+label).join(' · '),entitlementReady);
  }catch(error){return show('تعذر التحقق من الاستحقاق؛ الترخيص متوقف: '+(error.message||String(error)));}
}

function render(){const rs=data.resellers||[],ps=data.products||[];$('summary').innerHTML=[['عدد الموزعين',rs.length],['الموزعون النشطون',rs.filter(r=>r.status==='active').length],['المنتجات في الكتالوج',ps.length]].map(x=>'<div class="stat"><span class="muted">'+x[0]+'</span><strong>'+x[1]+'</strong></div>').join();
$('commissionReseller').innerHTML=rs.map(r=>'<option value="'+r.id+'">'+esc(r.legal_name)+'</option>').join('')||'<option value="">لا يوجد موزعون</option>';$('grantReseller').innerHTML=rs.map(r=>'<option value="'+r.id+'">'+esc(r.legal_name)+' — '+esc(labels[r.status]||r.status)+'</option>').join('')||'<option value="">لا يوجد موزعون</option>';
$('grantProduct').innerHTML=ps.map(p=>'<option value="'+p.id+'">'+esc(p.name)+' — '+esc(labels[p.lifecycle_status]||p.lifecycle_status)+'</option>').join('')||'<option value="">لا توجد منتجات</option>';
$('planProduct').innerHTML=ps.map(p=>'<option value="'+p.id+'">'+esc(p.name)+'</option>').join('')||'<option value="">لا توجد منتجات</option>';$('entitlementPlan').innerHTML=ps.flatMap(p=>(p.plans||[]).map(pl=>'<option value="'+pl.id+'">'+esc(p.name)+' — '+esc(pl.name)+'</option>')).join('')||'<option value="">لا توجد باقات</option>';
renderPilotLicenseControls();
$('productList').innerHTML=ps.map(p=>'<article class="reseller"><div class="head"><div><strong>'+esc(p.name)+' ('+esc(p.code)+')</strong><div class="muted">'+esc(p.description||'بدون وصف')+' · النوع: '+esc(p.product_kind||'module')+' · الإصدار: '+esc(p.version||'1.0.0')+'</div></div><span class="pill">'+esc(labels[p.lifecycle_status]||p.lifecycle_status)+'</span></div><div class="actions"><button class="secondary" data-edit-product="'+p.id+'">تعديل بيانات المنتج</button><select data-lifecycle="'+p.id+'"><option value="planned">مخطط</option><option value="in_development">قيد التطوير</option><option value="pilot">تجريبي</option><option value="available">متاح للبيع</option><option value="retired">متقاعد</option></select><button class="secondary" data-save-lifecycle="'+p.id+'">حفظ الحالة</button></div><div class="muted">الباقات: '+(p.plans||[]).length+'</div>'+(p.plans||[]).map(pl=>'<div class="sub"><div class="head"><b>'+esc(pl.name)+'</b><span class="pill">'+(pl.is_active?'فعالة':'غير فعالة')+'</span></div><div class="muted">'+Number(pl.price).toLocaleString('ar-EG')+' '+esc(pl.currency)+' · '+esc(pl.billing_period)+' · الكود: '+esc(pl.code)+'</div><div class="actions"><button class="secondary" data-edit-plan="'+pl.id+'">تعديل الباقة</button></div></div>').join('')+'</article>').join('')||'<p class="muted">لا توجد منتجات في الكتالوج.</p>';
$('productList').querySelectorAll('[data-lifecycle]').forEach(s=>{const p=ps.find(x=>x.id===s.dataset.lifecycle);if(p)s.value=p.lifecycle_status;});
$('resellerList').innerHTML=rs.length?rs.map(r=>'<article class="reseller"><div class="head"><div><strong>'+esc(r.legal_name)+'</strong><div class="muted">معرّف: '+esc(r.id)+' · مالك الحساب: '+esc(r.owner_user_id)+'</div></div><span class="pill">'+esc(labels[r.status]||r.status)+'</span></div><p class="muted">التحصيل: '+(r.collection_mode==='central'?'مركزي':'عن طريق الموزع')+' · الشركات التابعة: '+r.tenant_count+' · العقد: '+(r.contract_starts_at?new Date(r.contract_starts_at).toLocaleDateString('ar-EG'):'مفتوح البداية')+' – '+(r.contract_ends_at?new Date(r.contract_ends_at).toLocaleDateString('ar-EG'):'مفتوح النهاية')+'</p><div class="actions">'+(r.status==='active'?'<button class="danger" data-status="suspended" data-id="'+r.id+'">إيقاف مؤقت</button>':'')+(r.status==='pending'||r.status==='suspended'?'<button data-status="active" data-id="'+r.id+'">تفعيل</button>':'')+(r.status!=='terminated'?'<button class="danger" data-status="terminated" data-id="'+r.id+'">إنهاء التعاقد</button>':'')+'<select data-mode="'+r.id+'"><option value="central" '+(r.collection_mode==='central'?'selected':'')+'>تحصيل مركزي</option><option value="reseller" '+(r.collection_mode==='reseller'?'selected':'')+'>تحصيل الموزع</option></select><button class="secondary" data-save-mode="'+r.id+'">حفظ طريقة التحصيل</button></div><div><strong>التفويضات</strong>'+(r.grants||[]).map(g=>'<div class="sub"><b>'+esc(g.product_name)+'</b> · '+esc(labels[g.product_status]||g.product_status)+'<div class="muted">حد الشركات: '+g.max_business_tenants+' · الخصم: '+g.max_discount_percent+'% · تعديل السعر: '+(g.may_set_customer_price?'نعم':'لا')+' · '+(g.revoked_at?'تم إلغاء التفويض':'تفويض قائم')+'</div>'+(g.revoked_at?'':'<div class="actions"><button class="secondary" data-edit-grant="'+g.id+'">تعديل حدود التفويض</button><button class="danger" data-revoke-grant="'+g.id+'">إلغاء التفويض</button></div>')+'</div>').join('')+'</div><div class="sub"><strong>تعديل العقد وبيانات الموزع</strong><div class="grid"><label>الاسم القانوني<input data-reseller-name="'+r.id+'" value="'+esc(r.legal_name)+'" maxlength="180"></label><label>بداية العقد<input type="date" data-contract-start="'+r.id+'" value="'+(r.contract_starts_at?new Date(r.contract_starts_at).toISOString().slice(0,10):'')+'"></label><label>نهاية العقد<input type="date" data-contract-end="'+r.id+'" value="'+(r.contract_ends_at?new Date(r.contract_ends_at).toISOString().slice(0,10):'')+'"></label><button class="secondary" data-save-contract="'+r.id+'">حفظ العقد</button></div></div></article>').join(''):'<p class="muted">لا يوجد موزعون حتى الآن.</p>';
}

const accessCatalog={
 reseller:[
  ['reseller.view_companies','عرض الشركات التابعة',true],
  ['reseller.create_companies','إنشاء شركات تابعة وإصدار طلبات التراخيص',true],
  ['reseller.view_grants','عرض تفويضات المنتجات',true],
  ['reseller.view_finance','عرض الفواتير والبيانات المالية',true],
  ['reseller.report_collections','إرسال بلاغات التحصيل والتسويات',true],
  ['reseller.manage_customer_pricing','تحديد أسعار العملاء ضمن سقف التفويض',true]
 ],
 tenant:[
  ['tenant.view_dashboard','عرض لوحة الشركة',true],
  ['tenant.manage_profile','تعديل بيانات الشركة',true],
  ['tenant.manage_members','إدارة المديرين والموظفين',true],
  ['tenant.manage_branches','إدارة الفروع',false],
  ['tenant.manage_catalog','إدارة المنتجات/القائمة',false],
  ['tenant.manage_orders','إدارة الطلبات',false],
  ['tenant.view_finance','عرض البيانات المالية',false],
  ['tenant.view_reports','عرض التقارير',false],
  ['tenant.manage_integrations','إدارة التكاملات',false],
  ['tenant.manage_restaurants','إنشاء وإدارة وحدات المطاعم والفروع',false],
  ['tenant.digital_menu_pilot','تعديل كتالوج المنيو التجريبي',true],
  ['tenant.restaurant_checkout_pilot','إتمام طلبات تجربة المنيو المحدودة',true],
  ['tenant.manage_delivery','إنشاء وإدارة وحدات شركات التوصيل',false]
 ]
};
function renderAccessControls(){
 const type=$('accessScopeType').value,targets=type==='reseller'?(accessTargets?.resellers||[]):(accessTargets?.tenants||[]);
 const current=$('accessScopeId').value;
 $('accessScopeId').innerHTML=targets.map(t=>'<option value="'+esc(t.id)+'">'+esc(t.name)+' — '+(type==='tenant'?(t.source_type==='direct'?'شركة مباشرة':'شركة تابعة')+' — ':'')+esc(t.status)+'</option>').join('')||'<option value="">لا توجد جهات</option>';
 if(targets.some(t=>t.id===current))$('accessScopeId').value=current;
 const id=$('accessScopeId').value,policies=accessTargets?.policies||[];
 $('accessPermissionList').innerHTML=(accessCatalog[type]||[]).map(([key,label,implemented])=>{
  const row=policies.find(p=>p.scope_type===type&&p.scope_id===id&&p.capability_key===key);
  return '<label class="field sub"><span><input type="checkbox" data-access-key="'+key+'" '+(row?.is_allowed?'checked':'')+' '+(!id||!implemented||(['tenant.restaurant_checkout_pilot','tenant.digital_menu_pilot'].includes(key)&&id!=='37750f99-02d4-436e-bb12-c26956b6601b')?'disabled':'')+'> '+label+'</span><small class="muted">'+(implemented?'مربوطة بالتحقق من قاعدة البيانات':'قيد الربط — لن يتم تفعيلها قبل اكتمال حماية وظائفها')+'</small><small class="muted">'+key+'</small></label>';
 }).join('');
}
async function refreshAccessTargets(){
 const {data:d,error}=await db.rpc('commercial_owner_access_targets');if(error)throw error;
 accessTargets=d||{};renderAccessControls();
}
$('accessScopeType').addEventListener('change',renderAccessControls);
$('accessScopeId').addEventListener('change',renderAccessControls);
$('refreshAccessPolicies').addEventListener('click',()=>refreshAccessTargets().then(()=>msg('accessPolicyStatus','تم تحديث الجهات والتفويضات.')).catch(e=>msg('accessPolicyStatus',e.message||String(e),true)));
$('saveAccessPolicies').addEventListener('click',async()=>{
 const scope_type=$('accessScopeType').value,scope_id=$('accessScopeId').value,b=$('saveAccessPolicies');
 if(!scope_id){msg('accessPolicyStatus','اختر جهة أولاً.',true);return;}
 b.disabled=true;
 let savedCount=0;
 try{
  for(const [capability_key,,implemented] of accessCatalog[scope_type]){if(!implemented)continue;
   const el=$('accessPermissionList').querySelector('[data-access-key="'+capability_key+'"]');
   const desired=!!el?.checked;
   const current=(accessTargets?.policies||[]).find(p=>p.scope_type===scope_type&&p.scope_id===scope_id&&p.capability_key===capability_key);
   if((current?.is_allowed??false)===desired)continue;
   const {error}=await db.rpc('commercial_owner_set_access_policy',{p_scope_type:scope_type,p_scope_id:scope_id,p_capability_key:capability_key,p_is_allowed:desired});
   if(error)throw error;
   savedCount++;
  }
  await refreshAccessTargets();
  msg('accessPolicyStatus',savedCount?'تم حفظ '+savedCount+' تغيير/تغييرات في الصلاحيات المتاحة. بقية الصلاحيات قيد الربط ولن تُفعّل قبل توصيلها بحماية وظائفها.':'لا توجد تغييرات جديدة؛ الصلاحيات المعروضة مطابقة لما هو محفوظ.');
 }catch(e){
  let suffix='';
  if(savedCount){try{await refreshAccessTargets();suffix=' تم حفظ '+savedCount+' تغيير/تغييرات قبل تعذر إكمال الباقي؛ حدّثنا العرض بالحالة الفعلية المحفوظة.';}catch(refreshError){suffix=' تعذر تحديث العرض بعد الحفظ الجزئي؛ استخدم زر تحديث القائمة للتحقق.';}}
  msg('accessPolicyStatus',(e.message||String(e))+suffix,true);
 }
 finally{b.disabled=false;}
});

function renderFinance(){
const f=financeData||{},invoices=f.invoices||[],reports=f.collection_reports||[],settlements=f.settlements||[];
const statusLabel={issued:'صادرة',partially_paid:'مدفوعة جزئيًا',paid:'مدفوعة',void:'ملغاة',reported:'بانتظار المراجعة',verified:'معتمدة',rejected:'مرفوضة',pending:'بانتظار التأكيد',confirmed:'مؤكدة'};
$('financeList').innerHTML='<h3>الفواتير</h3>'+(invoices.length?invoices.map(i=>'<article class="reseller"><div class="head"><strong>'+esc(i.invoice_number)+'</strong><span class="pill">'+esc(statusLabel[i.status]||i.status)+'</span></div><div class="muted">العميل: '+esc(i.tenant_name)+' · المبلغ: '+Number(i.amount).toLocaleString('ar-EG')+' '+esc(i.currency)+' · عمولة الموزع: '+Number(i.commission_amount).toLocaleString('ar-EG')+' · مستحق معارف: '+Number(i.maaref_due_amount).toLocaleString('ar-EG')+' · الفترة: '+esc(i.billing_period_start||'غير محددة')+' إلى '+esc(i.billing_period_end||'غير محددة')+' · التحصيل: '+esc(i.collection_mode_snapshot)+'</div><div class="muted">معرّف الفاتورة: '+esc(i.id)+'</div></article>').join():'<p class="muted">لا توجد فواتير بعد.</p>')+
'<h3>بلاغات تحصيل العملاء</h3>'+(reports.length?reports.map(r=>'<article class="reseller"><div class="head"><strong>'+Number(r.amount).toLocaleString('ar-EG')+' '+esc(r.currency)+'</strong><span class="pill">'+esc(statusLabel[r.status]||r.status)+'</span></div><div class="muted">الفاتورة: '+esc(r.invoice_number)+' · الموزع: '+esc(r.reseller_id)+'</div>'+(r.status==='reported'?'<div class="actions"><button data-review-collection="verify" data-id="'+r.id+'">اعتماد التحصيل</button><button class="danger" data-review-collection="reject" data-id="'+r.id+'">رفض البلاغ</button></div>':'')+'</article>').join():'<p class="muted">لا توجد بلاغات تحصيل.</p>')+
'<h3>تسويات الموزعين</h3>'+(settlements.length?settlements.map(s=>'<article class="reseller"><div class="head"><strong>'+Number(s.amount).toLocaleString('ar-EG')+' '+esc(s.currency)+'</strong><span class="pill">'+esc(statusLabel[s.status]||s.status)+'</span></div><div class="muted">الفاتورة: '+esc(s.invoice_number)+' · الموزع: '+esc(s.reseller_id)+' · مرجع الدفع: '+esc(s.payment_reference||'—')+'</div>'+(s.status==='pending'?'<div class="actions"><button data-review-settlement="confirm" data-id="'+s.id+'">تأكيد استلام معارف</button><button class="danger" data-review-settlement="reject" data-id="'+s.id+'">رفض التسوية</button></div>':'')+'</article>').join():'<p class="muted">لا توجد تسويات.</p>')+
'<h3>سجل العمليات المالية (للمراجعة فقط)</h3><p class="muted">السجل غير قابل للتعديل أو الحذف حفاظًا على المراجعة المالية.</p>'+((f.ledger||[]).length?(f.ledger||[]).map(x=>'<article class="sub"><strong>'+esc(x.event_type)+'</strong><div class="muted">'+Number(x.amount).toLocaleString('ar-EG')+' '+esc(x.currency)+' · '+new Date(x.occurred_at).toLocaleString('ar-EG')+' · الفاتورة: '+esc(x.invoice_id||'—')+' · الشركة: '+esc(x.tenant_id||'—')+'</div></article>').join():'<p class="muted">لا توجد حركات مالية مسجلة.</p>');
}
async function login(e){e.preventDefault();$('loginButton').disabled=true;try{const {data:d,error}=await db.auth.signInWithPassword({email:$('email').value.trim(),password:$('password').value});if(error)throw error;user=d.user;await load();showLogin(false);}catch(e){msg('loginStatus',e.message||String(e),true);}finally{$('loginButton').disabled=false;}}
$('loginForm').addEventListener('submit',login);$('logoutButton').addEventListener('click',async()=>{await db.auth.signOut();showLogin(true);});$('refreshButton').addEventListener('click',()=>load().catch(e=>msg('appStatus',e.message,true)));
$('resellerForm').addEventListener('submit',async e=>{e.preventDefault();const b=$('createResellerButton');b.disabled=true;try{const iso=id=>$(id).value?new Date($(id).value+'T00:00:00').toISOString():null;const {data:d,error}=await db.rpc('commercial_owner_create_reseller_for_email',{p_owner_email:$('resellerEmail').value.trim(),p_legal_name:$('legalName').value.trim(),p_collection_mode:$('collectionMode').value,p_contract_starts_at:iso('contractStart'),p_contract_ends_at:iso('contractEnd')});if(error)throw error;msg('createStatus','تم إنشاء سجل الموزع بحالة انتظار التفعيل. المعرّف: '+d);$('resellerForm').reset();await load();}catch(e){msg('createStatus',e.message||String(e),true);}finally{b.disabled=false;}});
function resetGrantEdit(){ $('editGrantId').value=''; $('grantReseller').disabled=false; $('grantProduct').disabled=false; $('grantButton').textContent='حفظ التفويض'; $('cancelGrantEdit').classList.add('hidden'); }
$('cancelGrantEdit').addEventListener('click',resetGrantEdit);
$('grantForm').addEventListener('submit',async e=>{e.preventDefault();const b=$('grantButton');b.disabled=true;try{const iso=id=>$(id).value?new Date($(id).value+'T00:00:00').toISOString():null;const endIso=id=>$(id).value?new Date($(id).value+'T23:59:59.999').toISOString():null;const args={p_max_business_tenants:Number($('maxTenants').value),p_max_discount_percent:Number($('maxDiscount').value),p_may_set_customer_price:$('maySetPrice').value==='true',p_valid_from:iso('grantStart')||new Date().toISOString(),p_valid_until:endIso('grantEnd')};let result;if($('editGrantId').value){result=await db.rpc('commercial_owner_replace_reseller_product_grant',{p_grant_id:$('editGrantId').value,...args});}else{result=await db.rpc('commercial_owner_grant_reseller_product',{p_reseller_id:$('grantReseller').value,p_product_id:$('grantProduct').value,...args});}if(result.error)throw result.error;msg('grantStatus',$('editGrantId').value?'تم استبدال التفويض القديم بتفويض جديد.':'تم حفظ التفويض الجديد. معرّف التفويض: '+result.data);$('grantForm').reset();resetGrantEdit();await load();}catch(e){msg('grantStatus',e.message||String(e),true);}finally{b.disabled=false;}});
$('productCreateForm').addEventListener('submit',async e=>{e.preventDefault();const b=$('createProductButton');b.disabled=true;try{const {data:d,error}=await db.rpc('commercial_owner_create_product',{p_code:$('newProductCode').value.trim(),p_name:$('newProductName').value.trim(),p_description:$('newProductDescription').value.trim(),p_product_kind:$('newProductKind').value,p_lifecycle_status:$('newProductLifecycle').value,p_version:$('newProductVersion').value.trim()});if(error)throw error;msg('productCreateStatus','تم إنشاء المنتج. المعرّف: '+d);$('productCreateForm').reset();$('newProductVersion').value='1.0.0';await load();}catch(e){msg('productCreateStatus',e.message||String(e),true);}finally{b.disabled=false;}});
$('productEditForm').addEventListener('submit',async e=>{e.preventDefault();const b=$('saveProductButton');b.disabled=true;try{const {error}=await db.rpc('commercial_owner_update_product',{p_product_id:$('editProductId').value,p_name:$('editProductName').value.trim(),p_description:$('editProductDescription').value.trim(),p_product_kind:$('editProductKind').value,p_lifecycle_status:$('editProductLifecycle').value,p_version:$('editProductVersion').value.trim()});if(error)throw error;msg('productEditStatus','تم حفظ بيانات المنتج وتسجيل التغيير.');await load();}catch(e){msg('productEditStatus',e.message||String(e),true);}finally{b.disabled=false;}});
$('planEditForm').addEventListener('submit',async e=>{e.preventDefault();const b=$('savePlanButton');b.disabled=true;try{if(!confirm('تأكيد حفظ بيانات الباقة؟ التغيير لا يعدّل التراخيص السابقة.'))return;const {error}=await db.rpc('commercial_owner_update_product_plan',{p_plan_id:$('editPlanId').value,p_name:$('editPlanName').value.trim(),p_currency:$('editPlanCurrency').value,p_price:Number($('editPlanPrice').value),p_billing_period:$('editPlanPeriod').value,p_is_active:$('editPlanActive').value==='true'});if(error)throw error;msg('planEditStatus','تم حفظ تعديلات الباقة وتسجيل التغيير.');await load();}catch(e){msg('planEditStatus',e.message||String(e),true);}finally{b.disabled=false;}});
$('productList').addEventListener('click',async e=>{const editProduct=e.target.closest('[data-edit-product]');if(editProduct){const p=(data.products||[]).find(x=>x.id===editProduct.dataset.editProduct);if(!p)return;$('editProductId').value=p.id;$('editProductName').value=p.name||'';$('editProductDescription').value=p.description||'';$('editProductKind').value=p.product_kind||'module';$('editProductLifecycle').value=p.lifecycle_status||'planned';$('editProductVersion').value=p.version||'1.0.0';$('productEditForm').scrollIntoView({behavior:'smooth',block:'center'});return;}const editPlan=e.target.closest('[data-edit-plan]');if(editPlan){const p=(data.products||[]).flatMap(x=>x.plans||[]).find(x=>x.id===editPlan.dataset.editPlan);if(!p)return;$('editPlanId').value=p.id;$('editPlanName').value=p.name||'';$('editPlanPrice').value=p.price;$('editPlanCurrency').value=p.currency;$('editPlanPeriod').value=p.billing_period;$('editPlanActive').value=String(p.is_active);$('planEditForm').scrollIntoView({behavior:'smooth',block:'center'});return;}const b=e.target.closest('[data-save-lifecycle]');if(!b)return;if(!confirm('تأكيد تغيير حالة المنتج؟'))return;b.disabled=true;try{const sel=$('productList').querySelector('[data-lifecycle="'+b.dataset.saveLifecycle+'"]');const {error}=await db.rpc('commercial_owner_set_product_lifecycle',{p_product_id:b.dataset.saveLifecycle,p_lifecycle_status:sel.value});if(error)throw error;msg('appStatus','تم تحديث حالة المنتج.');await load();}catch(e){msg('appStatus',e.message||String(e),true);}finally{b.disabled=false;}});
$('pilotLicenseProduct').addEventListener('change',renderPilotLicensePlans);
$('pilotLicensePlan').addEventListener('change',refreshPilotReadiness);
 $('pilotLicenseForm').addEventListener('submit',async e=>{
  e.preventDefault();
  if(pilotLicenseSubmitting)return;
  pilotLicenseSubmitting=true;
  const b=$('pilotLicenseButton');b.disabled=true;
  try{
   const tenantId=$('pilotLicenseTenant').value,productId=$('pilotLicenseProduct').value,planId=$('pilotLicensePlan').value;
   const pilotReady=await refreshPilotReadiness();
   if(!pilotReady)throw new Error('شروط التجربة غير مكتملة؛ راجع قائمة الجاهزية قبل إصدار الترخيص.');
   if(tenantId!=='37750f99-02d4-436e-bb12-c26956b6601b')throw new Error('هذا النموذج مخصص لشركة الشرقاوي للكبدة فقط.');
   const product=(data.products||[]).find(p=>p.id===productId&&p.code==='digital_menu');
   const plan=(product?.plans||[]).find(p=>p.id===planId&&p.is_active&&p.code==='pilot_30d'&&Number(p.price)===0&&p.currency==='EGP');
   if(!product||product.lifecycle_status!=='pilot')throw new Error('منتج المنيو ليس في حالة تجريبية.');
   if(!plan)throw new Error('اختر باقة pilot_30d الفعالة المجانية بالجنيه المصري.');
   const starts=new Date(),ends=new Date(starts.getTime()+30*24*60*60*1000);
   const {data:licenseId,error}=await db.rpc('commercial_owner_issue_license',{p_tenant_id:tenantId,p_product_id:productId,p_plan_id:planId,p_purchased_price:0,p_status:'trialing',p_starts_at:starts.toISOString(),p_ends_at:ends.toISOString(),p_grace_ends_at:null});
   if(error)throw error;
   msg('pilotLicenseStatus','تم إصدار الترخيص التجريبي. المعرّف: '+licenseId+' — ينتهي '+ends.toLocaleDateString('ar-EG'));
   $('pilotLicenseForm').reset();await load();
  }catch(err){msg('pilotLicenseStatus',err.message||String(err),true);}
  finally{pilotLicenseSubmitting=false;await refreshPilotReadiness();}
 });
$('planForm').addEventListener('submit',async e=>{e.preventDefault();const b=$('planButton');b.disabled=true;try{const {data,error}=await db.rpc('commercial_owner_create_product_plan',{p_product_id:$('planProduct').value,p_code:$('planCode').value.trim(),p_name:$('planName').value.trim(),p_currency:$('planCurrency').value,p_price:Number($('planPrice').value),p_billing_period:$('planPeriod').value,p_is_active:$('planActive').value==='true'});if(error)throw error;msg('planStatus','تم إنشاء الباقة. المعرّف: '+data);$('planForm').reset();await load();}catch(e){msg('planStatus',e.message||String(e),true);}finally{b.disabled=false;}});
async function loadPlanEntitlements(){const id=$('entitlementPlan')?.value;if(!id){$('entitlementList').textContent='لا توجد باقات لإدارة استحقاقاتها.';return;}const {data:d,error}=await db.rpc('commercial_owner_plan_entitlements',{p_plan_id:id});if(error)throw error;$('entitlementList').innerHTML=(d||[]).map(x=>'<div class="sub"><strong>'+esc(x.entitlement_key)+'</strong><div class="muted">'+esc(JSON.stringify(x.entitlement_value))+'</div></div>').join('')||'<p class="muted">لا توجد استحقاقات لهذه الباقة بعد.</p>';}
$('entitlementPlan').addEventListener('change',()=>loadPlanEntitlements().catch(e=>msg('entitlementStatus',e.message||String(e),true)));
$('entitlementForm').addEventListener('submit',async e=>{e.preventDefault();const b=$('saveEntitlementButton');b.disabled=true;try{const value=JSON.parse($('entitlementValue').value);const {error}=await db.rpc('commercial_owner_set_plan_entitlement',{p_plan_id:$('entitlementPlan').value,p_entitlement_key:$('entitlementKey').value.trim(),p_entitlement_value:value});if(error)throw error;msg('entitlementStatus','تم حفظ الاستحقاق وتسجيله في سجل المراجعة.');await loadPlanEntitlements();}catch(err){msg('entitlementStatus',err.message||String(err),true);}finally{b.disabled=false;}});

$('resellerList').addEventListener('click',async e=>{const editGrant=e.target.closest('[data-edit-grant]');if(editGrant){const r=(data.resellers||[]).find(x=>(x.grants||[]).some(g=>g.id===editGrant.dataset.editGrant));const g=r?.grants?.find(x=>x.id===editGrant.dataset.editGrant);if(!r||!g)return;$('editGrantId').value=g.id;$('grantReseller').value=r.id;$('grantProduct').value=g.product_id;$('grantReseller').disabled=true;$('grantProduct').disabled=true;$('maxTenants').value=g.max_business_tenants;$('maxDiscount').value=g.max_discount_percent;$('maySetPrice').value=String(g.may_set_customer_price);$('grantStart').value=new Date().toISOString().slice(0,10);$('grantEnd').value=g.valid_until?new Date(g.valid_until).toISOString().slice(0,10):'';$('grantButton').textContent='حفظ واستبدال التفويض';$('cancelGrantEdit').classList.remove('hidden');$('grantForm').scrollIntoView({behavior:'smooth',block:'center'});return;}const saveContract=e.target.closest('[data-save-contract]');if(saveContract){const id=saveContract.dataset.saveContract,name=document.querySelector('[data-reseller-name="'+id+'"]').value.trim(),start=document.querySelector('[data-contract-start="'+id+'"]').value,end=document.querySelector('[data-contract-end="'+id+'"]').value;saveContract.disabled=true;try{const iso=v=>v?new Date(v+'T00:00:00').toISOString():null;const {error}=await db.rpc('commercial_owner_update_reseller_contract',{p_reseller_id:id,p_legal_name:name,p_contract_starts_at:iso(start),p_contract_ends_at:iso(end)});if(error)throw error;msg('appStatus','تم تحديث العقد وتسجيل التغيير في سجل المراجعة.');await load();}catch(err){msg('appStatus',err.message||String(err),true);}finally{saveContract.disabled=false;}return;}const revoke=e.target.closest('[data-revoke-grant]');if(revoke){if(!confirm('إلغاء هذا التفويض ومنع إصدار تراخيص جديدة به؟'))return;revoke.disabled=true;try{const {error}=await db.rpc('commercial_owner_revoke_reseller_product_grant',{p_grant_id:revoke.dataset.revokeGrant});if(error)throw error;msg('appStatus','تم إلغاء التفويض. التراخيص الحالية لا تتأثر.');await load();}catch(e){msg('appStatus',e.message||String(e),true);}finally{revoke.disabled=false;}return;}const b=e.target.closest('[data-status],[data-save-mode]');if(!b)return;if(b.dataset.status&&!confirm(b.dataset.status==='terminated'?'إنهاء عقد الموزع نهائيًا؟ لا يمكن إعادة تفعيله.':'تأكيد تغيير حالة الموزع؟'))return;b.disabled=true;try{let result;if(b.dataset.status){result=await db.rpc('commercial_owner_set_reseller_status',{p_reseller_id:b.dataset.id,p_status:b.dataset.status});}else{const sel=$('resellerList').querySelector('[data-mode="'+b.dataset.saveMode+'"]');result=await db.rpc('commercial_owner_set_reseller_collection_mode',{p_reseller_id:b.dataset.saveMode,p_collection_mode:sel.value});}if(result.error)throw result.error;msg('appStatus','تم حفظ التغيير.');await load();}catch(e){msg('appStatus',e.message||String(e),true);}finally{b.disabled=false;}});

async function reloadFinanceAndVerify(check, successText){
try{await load();if(check(financeData||{})){msg('financeStatus',successText);return true;}msg('financeStatus','تم إرسال العملية، لكن لم يظهر التغيير المتوقع بعد تحديث البيانات. راجع سجل المالية قبل إعادة المحاولة.',true);return false;}
catch(err){msg('financeStatus','استجاب الخادم للعملية، لكن تعذر تحديث البيانات للتحقق منها. لا تعِد تنفيذ العملية قبل مراجعة سجل المالية. '+(err.message||String(err)),true);return false;}
}
$('invoiceForm').addEventListener('submit',async e=>{e.preventDefault();const b=$('invoiceButton');b.disabled=true;try{const due=$('invoiceDueAt').value?new Date($('invoiceDueAt').value+'T23:59:59').toISOString():null;const periodStart=$('invoicePeriodStart').value,periodEnd=$('invoicePeriodEnd').value;if(!periodStart||!periodEnd||periodEnd<periodStart)throw new Error('حدد بداية ونهاية صحيحتين لفترة الفاتورة.');const {data,error}=await db.rpc('commercial_owner_issue_invoice_for_period',{p_license_id:$('invoiceLicenseId').value.trim(),p_period_start:periodStart,p_period_end:periodEnd,p_amount:$('invoiceAmount').value?Number($('invoiceAmount').value):null,p_due_at:due});if(error)throw error;const invoiceId=data;const verified=await reloadFinanceAndVerify(f=>(f.invoices||[]).some(i=>i.id===invoiceId),'تم إصدار الفاتورة والتحقق من ظهورها. المعرّف: '+invoiceId);if(verified)$('invoiceForm').reset();}catch(e){msg('financeStatus',e.message||String(e),true);}finally{b.disabled=false;}});
$('commissionForm').addEventListener('submit',async e=>{e.preventDefault();const b=$('commissionButton');b.disabled=true;try{const {error}=await db.rpc('commercial_owner_set_reseller_financial_terms',{p_reseller_id:$('commissionReseller').value,p_commission_type:$('commissionType').value,p_commission_value:Number($('commissionValue').value),p_currency:$('commissionCurrency').value});if(error)throw error;await load();msg('financeStatus','تم إرسال حفظ شروط العمولة وتحديث لوحة المالية؛ لا تعرض اللوحة الحالية تفاصيل شروط العمولة للتحقق المستقل.');}catch(e){msg('financeStatus',e.message||String(e),true);}finally{b.disabled=false;}});
$('centralPaymentForm').addEventListener('submit',async e=>{e.preventDefault();const b=$('centralPaymentButton');b.disabled=true;const invoiceId=$('centralInvoiceId').value.trim(),amount=Number($('centralAmount').value);const before=(financeData?.ledger||[]).filter(x=>x.invoice_id===invoiceId&&x.event_type==='central_payment_confirmed').reduce((n,x)=>n+Number(x.amount||0),0);try{const {error}=await db.rpc('commercial_owner_confirm_central_payment',{p_invoice_id:invoiceId,p_amount:amount,p_payment_reference:$('centralReference').value.trim()||null});if(error)throw error;const verified=await reloadFinanceAndVerify(f=>{const after=(f.ledger||[]).filter(x=>x.invoice_id===invoiceId&&x.event_type==='central_payment_confirmed').reduce((n,x)=>n+Number(x.amount||0),0);return after-before>=amount-0.005;},'تم تسجيل الدفعة والتحقق من ظهورها في سجل المالية.');if(verified)$('centralPaymentForm').reset();}catch(e){msg('financeStatus',e.message||String(e),true);}finally{b.disabled=false;}});
$('financeList').addEventListener('click',async e=>{const c=e.target.closest('[data-review-collection]'),s=e.target.closest('[data-review-settlement]');if(!c&&!s)return;const b=c||s;b.disabled=true;const id=b.dataset.id,decision=c?c.dataset.reviewCollection:s.dataset.reviewSettlement;try{const {error}=c?await db.rpc('commercial_owner_review_collection_report',{p_report_id:id,p_decision:decision,p_note:null}):await db.rpc('commercial_owner_review_remittance',{p_settlement_id:id,p_decision:decision,p_note:null});if(error)throw error;const expected=decision==='verify'?'verified':decision==='reject'?'rejected':decision==='confirm'?'confirmed':'rejected';await reloadFinanceAndVerify(f=>c?(f.collection_reports||[]).some(x=>x.id===id&&x.status===expected):(f.settlements||[]).some(x=>x.id===id&&x.status===expected),c?'تم تحديث حالة بلاغ التحصيل والتحقق منها.':'تم تحديث حالة التسوية والتحقق منها.');}catch(e){msg('financeStatus',e.message||String(e),true);}finally{b.disabled=false;}});
async function boot(){if(!db)throw new Error('تعذر تحميل خدمة الحسابات.');const {data:d}=await db.auth.getSession();if(d.session){user=d.session.user;await load();showLogin(false);}else showLogin(true);}
boot().catch(e=>{showLogin(true);msg('loginStatus',e.message||String(e),true);});
})();