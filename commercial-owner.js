(()=>{'use strict';
const URL='https://llkxjglbxxsrhagjfhqx.supabase.co',KEY='sb_publishable_Z4CXAYTHYLxM5jHWC42blQ_vMIJYqAY',db=window.supabase?.createClient?.(URL,KEY),$=id=>document.getElementById(id);
let user=null,data=null,financeData=null,directoryData=null;const labels={pending:'بانتظار التفعيل',active:'نشط',suspended:'موقوف',terminated:'منتهي',planned:'مخطط',in_development:'قيد التطوير',pilot:'تجريبي',available:'متاح',retired:'متقاعد'};
function msg(id,s,err=false){const e=$(id);e.textContent=s;e.classList.remove('hidden','error');if(err)e.classList.add('error');}
function showLogin(v){$('loginPanel').classList.toggle('hidden',!v);$('appPanel').classList.toggle('hidden',v);}
function esc(v){return String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));}
async function load(){const [a,b,d]=await Promise.all([db.rpc('commercial_owner_dashboard'),db.rpc('commercial_owner_financial_dashboard'),db.rpc('commercial_owner_admin_directory')]);if(a.error)throw a.error;if(b.error)throw b.error;if(d.error)throw d.error;data=a.data||{};financeData=b.data||{};directoryData=d.data||{};render();renderFinance();}
function render(){const rs=data.resellers||[],ps=data.products||[];$('summary').innerHTML=[['عدد الموزعين',rs.length],['الموزعون النشطون',rs.filter(r=>r.status==='active').length],['المنتجات في الكتالوج',ps.length],['الشركات المباشرة',(directoryData.direct_companies||[]).length],['شركات الموزعين',(directoryData.reseller_companies||[]).length]].map(x=>'<div class="stat"><span class="muted">'+x[0]+'</span><strong>'+x[1]+'</strong></div>').join();
$('commissionReseller').innerHTML=rs.map(r=>'<option value="'+r.id+'">'+esc(r.legal_name)+'</option>').join('')||'<option value="">لا يوجد موزعون</option>';$('grantReseller').innerHTML=rs.map(r=>'<option value="'+r.id+'">'+esc(r.legal_name)+' — '+esc(labels[r.status]||r.status)+'</option>').join('')||'<option value="">لا يوجد موزعون</option>';
$('grantProduct').innerHTML=ps.map(p=>'<option value="'+p.id+'">'+esc(p.name)+' — '+esc(labels[p.lifecycle_status]||p.lifecycle_status)+'</option>').join('')||'<option value="">لا توجد منتجات</option>';
$('planProduct').innerHTML=ps.map(p=>'<option value="'+p.id+'">'+esc(p.name)+'</option>').join('')||'<option value="">لا توجد منتجات</option>';
$('productList').innerHTML=ps.map(p=>'<article class="reseller"><div class="head"><div><strong>'+esc(p.name)+' ('+esc(p.code)+')</strong><div class="muted">'+esc(p.description||'بدون وصف')+' · النوع: '+esc(p.product_kind||'module')+' · الإصدار: '+esc(p.version||'1.0.0')+'</div></div><span class="pill">'+esc(labels[p.lifecycle_status]||p.lifecycle_status)+'</span></div><div class="actions"><button class="secondary" data-edit-product="'+p.id+'">تعديل بيانات المنتج</button><select data-lifecycle="'+p.id+'"><option value="planned">مخطط</option><option value="in_development">قيد التطوير</option><option value="pilot">تجريبي</option><option value="available">متاح للبيع</option><option value="retired">متقاعد</option></select><button class="secondary" data-save-lifecycle="'+p.id+'">حفظ الحالة</button></div><div class="muted">الباقات: '+(p.plans||[]).length+'</div>'+(p.plans||[]).map(pl=>'<div class="sub"><div class="head"><b>'+esc(pl.name)+'</b><span class="pill">'+(pl.is_active?'فعالة':'غير فعالة')+'</span></div><div class="muted">'+Number(pl.price).toLocaleString('ar-EG')+' '+esc(pl.currency)+' · '+esc(pl.billing_period)+' · الكود: '+esc(pl.code)+'</div><div class="actions"><button class="secondary" data-edit-plan="'+pl.id+'">تعديل الباقة</button></div></div>').join('')+'</article>').join('')||'<p class="muted">لا توجد منتجات في الكتالوج.</p>';
$('productList').querySelectorAll('[data-lifecycle]').forEach(s=>{const p=ps.find(x=>x.id===s.dataset.lifecycle);if(p)s.value=p.lifecycle_status;});
$('resellerList').innerHTML=rs.length?rs.map(r=>'<article class="reseller"><div class="head"><div><strong>'+esc(r.legal_name)+'</strong><div class="muted">معرّف: '+esc(r.id)+' · مالك الحساب: '+esc(r.owner_user_id)+'</div></div><span class="pill">'+esc(labels[r.status]||r.status)+'</span></div><p class="muted">التحصيل: '+(r.collection_mode==='central'?'مركزي':'عن طريق الموزع')+' · الشركات التابعة: '+r.tenant_count+' · العقد: '+(r.contract_starts_at?new Date(r.contract_starts_at).toLocaleDateString('ar-EG'):'مفتوح البداية')+' – '+(r.contract_ends_at?new Date(r.contract_ends_at).toLocaleDateString('ar-EG'):'مفتوح النهاية')+'</p><div class="actions">'+(r.status==='active'?'<button class="danger" data-status="suspended" data-id="'+r.id+'">إيقاف مؤقت</button>':'')+(r.status==='pending'||r.status==='suspended'?'<button data-status="active" data-id="'+r.id+'">تفعيل</button>':'')+(r.status!=='terminated'?'<button class="danger" data-status="terminated" data-id="'+r.id+'">إنهاء التعاقد</button>':'')+'<select data-mode="'+r.id+'"><option value="central" '+(r.collection_mode==='central'?'selected':'')+'>تحصيل مركزي</option><option value="reseller" '+(r.collection_mode==='reseller'?'selected':'')+'>تحصيل الموزع</option></select><button class="secondary" data-save-mode="'+r.id+'">حفظ طريقة التحصيل</button></div><div><strong>التفويضات</strong>'+(r.grants||[]).map(g=>'<div class="sub"><b>'+esc(g.product_name)+'</b> · '+esc(labels[g.product_status]||g.product_status)+'<div class="muted">حد الشركات: '+g.max_business_tenants+' · الخصم: '+g.max_discount_percent+'% · تعديل السعر: '+(g.may_set_customer_price?'نعم':'لا')+' · '+(g.revoked_at?'تم إلغاء التفويض':'تفويض قائم')+'</div>'+(g.revoked_at?'':'<button class="danger" data-revoke-grant="'+g.id+'">إلغاء التفويض</button>')+'</div>').join('')+'</div></article>').join(''):'<p class="muted">لا يوجد موزعون حتى الآن.</p>';
 renderCompanies();
}
function renderCompanies(){
 const direct=directoryData?.direct_companies||[],resellerCompanies=directoryData?.reseller_companies||[];
 const statusLabel={pending:'بانتظار التفعيل',active:'نشط',suspended:'موقوف',closed:'مغلق',trialing:'تجريبي',grace:'فترة سماح',expired:'منتهي',cancelled:'ملغي'};
 const dateValue=v=>{if(!v)return '';const d=new Date(v);return d.getFullYear()+'-'+String(d.getMonth()+1).padStart(2,'0')+'-'+String(d.getDate()).padStart(2,'0');};
 const renderLicense=l=>{
  const terminal=['cancelled','expired'].includes(l.license_status);
  const options=['pending','trialing','active','grace','suspended','expired','cancelled'].filter(s=>!terminal||s===l.license_status);
  return '<div class="sub"><div class="head"><strong>'+esc(l.product_name||l.product_code||'منتج')+' — '+esc(l.plan_name||'بدون خطة')+'</strong><span class="pill">'+esc(statusLabel[l.license_status]||l.license_status||'غير محدد')+'</span></div><div class="muted">السعر المسجل: '+Number(l.purchased_price||0).toLocaleString('ar-EG')+' '+esc(l.currency||'')+' · التحصيل: '+esc(l.collection_mode_snapshot||'غير محدد')+'</div><div class="muted">بداية: '+(l.starts_at?new Date(l.starts_at).toLocaleDateString('ar-EG'):'غير محددة')+' · نهاية: '+(l.ends_at?new Date(l.ends_at).toLocaleDateString('ar-EG'):'مفتوحة')+(l.grace_ends_at?' · نهاية السماح: '+new Date(l.grace_ends_at).toLocaleDateString('ar-EG'):'')+'</div><div class="grid"><label class="field">الحالة<select data-license-status="'+esc(l.license_id)+'">'+options.map(s=>'<option value="'+s+'" '+(s===l.license_status?'selected':'')+'>'+esc(statusLabel[s])+'</option>').join('')+'</select></label><label class="field">بداية الترخيص<input type="date" data-license-start="'+esc(l.license_id)+'" value="'+dateValue(l.starts_at)+'"></label><label class="field">نهاية الترخيص<input type="date" data-license-end="'+esc(l.license_id)+'" value="'+dateValue(l.ends_at)+'"></label><label class="field">نهاية السماح<input type="date" data-license-grace="'+esc(l.license_id)+'" value="'+dateValue(l.grace_ends_at)+'"></label></div><div class="actions"><button type="button" class="secondary" data-license-save="'+esc(l.license_id)+'">حفظ حالة الترخيص ومدته</button></div></div>';
 };
 const renderTenant=(t,isReseller)=>{
  const actions=t.status==='closed'?'':'<div class="actions">'+(t.status==='active'?'<button type="button" class="danger" data-tenant-status="suspended" data-tenant-id="'+esc(t.tenant_id)+'">إيقاف الشركة</button>':'<button type="button" data-tenant-status="active" data-tenant-id="'+esc(t.tenant_id)+'">تفعيل الشركة</button>')+'<button type="button" class="danger" data-tenant-status="closed" data-tenant-id="'+esc(t.tenant_id)+'">إغلاق نهائي</button></div>';
  return '<article class="reseller"><div class="head"><div><strong>'+esc(t.display_name||'شركة بدون اسم')+'</strong><div class="muted">معرّف السجل: '+esc(t.tenant_id||'')+' · تاريخ الإنشاء: '+(t.created_at?new Date(t.created_at).toLocaleDateString('ar-EG'):'غير محدد')+'</div></div><span class="pill">'+esc(statusLabel[t.status]||t.status||'غير محدد')+'</span></div>'+(isReseller?'<p class="muted">الموزع: '+esc(t.reseller_name||'غير محدد')+' · حالة الموزع: '+esc(statusLabel[t.reseller_status]||t.reseller_status||'غير محدد')+'</p>':'<p class="muted">شركة مباشرة تابعة لإدارة معارف</p>')+'<p class="muted">البريد: '+esc(t.contact_email||'غير مسجل')+' · الهاتف: '+esc(t.contact_phone||'غير مسجل')+'</p>'+actions+'<div><strong>التراخيص ('+(t.licenses||[]).length+')</strong>'+((t.licenses||[]).map(renderLicense).join('')||'<p class="muted">لا توجد تراخيص مرتبطة بهذا السجل.</p>')+'</div></article>';
 };
 $('directCompanyList').innerHTML=direct.map(t=>renderTenant(t,false)).join('')||'<p class="muted">لا توجد شركات مباشرة مسجلة حاليًا.</p>';
 $('resellerCompanyList').innerHTML=resellerCompanies.map(t=>renderTenant(t,true)).join('')||'<p class="muted">لا توجد شركات تابعة لموزعين حاليًا.</p>';
 const tenants=[...direct,...resellerCompanies];
 $('licenseTenant').innerHTML=tenants.map(t=>'<option value="'+esc(t.tenant_id)+'">'+esc(t.display_name)+' — '+esc(statusLabel[t.status]||t.status)+'</option>').join('')||'<option value="">لا توجد شركات</option>';
 const syncInitialLicenseStatus=()=>{const tenant=tenants.find(t=>t.tenant_id===$('licenseTenant').value);const canGoLive=tenant?.status==='active';const statusSelect=$('licenseInitialStatus');for(const option of statusSelect.options){if(option.value==='active'||option.value==='trialing')option.disabled=!canGoLive;}if(!canGoLive&&['active','trialing'].includes(statusSelect.value))statusSelect.value='pending';};
 $('licenseTenant').onchange=syncInitialLicenseStatus;syncInitialLicenseStatus();
 const eligibleProducts=(data.products||[]).filter(p=>['pilot','available'].includes(p.lifecycle_status));
 $('licenseProduct').innerHTML=eligibleProducts.map(p=>'<option value="'+esc(p.id)+'">'+esc(p.name)+'</option>').join('')||'<option value="">لا توجد منتجات متاحة أو تجريبية</option>';
 const fillPlans=()=>{
  const product=eligibleProducts.find(p=>p.id===$('licenseProduct').value);
  const plans=(product?.plans||[]).filter(p=>p.is_active);
  $('licensePlan').innerHTML=plans.map(p=>'<option value="'+esc(p.id)+'">'+esc(p.name)+' — '+Number(p.price).toLocaleString('ar-EG')+' '+esc(p.currency)+'</option>').join('')||'<option value="">لا توجد خطط فعالة لهذا المنتج</option>';
  if(plans[0])$('licensePrice').value=plans[0].price;
 };
 $('licenseProduct').onchange=fillPlans;
 $('licensePlan').onchange=()=>{
  const product=eligibleProducts.find(p=>p.id===$('licenseProduct').value);
  const plan=(product?.plans||[]).find(p=>p.id===$('licensePlan').value);
  if(plan)$('licensePrice').value=plan.price;
 };
 fillPlans();
}
function renderFinance(){
const f=financeData||{},invoices=f.invoices||[],reports=f.collection_reports||[],settlements=f.settlements||[];
const statusLabel={issued:'صادرة',partially_paid:'مدفوعة جزئيًا',paid:'مدفوعة',void:'ملغاة',reported:'بانتظار المراجعة',verified:'معتمدة',rejected:'مرفوضة',pending:'بانتظار التأكيد',confirmed:'مؤكدة'};
$('financeList').innerHTML='<h3>الفواتير</h3>'+(invoices.length?invoices.map(i=>'<article class="reseller"><div class="head"><strong>'+esc(i.invoice_number)+'</strong><span class="pill">'+esc(statusLabel[i.status]||i.status)+'</span></div><div class="muted">العميل: '+esc(i.tenant_name)+' · المبلغ: '+Number(i.amount).toLocaleString('ar-EG')+' '+esc(i.currency)+' · عمولة الموزع: '+Number(i.commission_amount).toLocaleString('ar-EG')+' · مستحق معارف: '+Number(i.maaref_due_amount).toLocaleString('ar-EG')+' · التحصيل: '+esc(i.collection_mode_snapshot)+'</div><div class="muted">معرّف الفاتورة: '+esc(i.id)+'</div></article>').join():'<p class="muted">لا توجد فواتير بعد.</p>')+
'<h3>بلاغات تحصيل العملاء</h3>'+(reports.length?reports.map(r=>'<article class="reseller"><div class="head"><strong>'+Number(r.amount).toLocaleString('ar-EG')+' '+esc(r.currency)+'</strong><span class="pill">'+esc(statusLabel[r.status]||r.status)+'</span></div><div class="muted">الفاتورة: '+esc(r.invoice_number)+' · الموزع: '+esc(r.reseller_id)+'</div>'+(r.status==='reported'?'<div class="actions"><button data-review-collection="verify" data-id="'+r.id+'">اعتماد التحصيل</button><button class="danger" data-review-collection="reject" data-id="'+r.id+'">رفض البلاغ</button></div>':'')+'</article>').join():'<p class="muted">لا توجد بلاغات تحصيل.</p>')+
'<h3>تسويات الموزعين</h3>'+(settlements.length?settlements.map(s=>'<article class="reseller"><div class="head"><strong>'+Number(s.amount).toLocaleString('ar-EG')+' '+esc(s.currency)+'</strong><span class="pill">'+esc(statusLabel[s.status]||s.status)+'</span></div><div class="muted">الفاتورة: '+esc(s.invoice_number)+' · الموزع: '+esc(s.reseller_id)+' · مرجع الدفع: '+esc(s.payment_reference||'—')+'</div>'+(s.status==='pending'?'<div class="actions"><button data-review-settlement="confirm" data-id="'+s.id+'">تأكيد استلام معارف</button><button class="danger" data-review-settlement="reject" data-id="'+s.id+'">رفض التسوية</button></div>':'')+'</article>').join():'<p class="muted">لا توجد تسويات.</p>')+
'<h3>سجل العمليات المالية (للمراجعة فقط)</h3><p class="muted">السجل غير قابل للتعديل أو الحذف حفاظًا على المراجعة المالية.</p>'+((f.ledger||[]).length?(f.ledger||[]).map(x=>'<article class="sub"><strong>'+esc(x.event_type)+'</strong><div class="muted">'+Number(x.amount).toLocaleString('ar-EG')+' '+esc(x.currency)+' · '+new Date(x.occurred_at).toLocaleString('ar-EG')+' · الفاتورة: '+esc(x.invoice_id||'—')+' · الشركة: '+esc(x.tenant_id||'—')+'</div></article>').join():'<p class="muted">لا توجد حركات مالية مسجلة.</p>');
}
async function login(e){e.preventDefault();$('loginButton').disabled=true;try{const {data:d,error}=await db.auth.signInWithPassword({email:$('email').value.trim(),password:$('password').value});if(error)throw error;user=d.user;await load();showLogin(false);}catch(e){msg('loginStatus',e.message||String(e),true);}finally{$('loginButton').disabled=false;}}
$('loginForm').addEventListener('submit',login);$('logoutButton').addEventListener('click',async()=>{await db.auth.signOut();showLogin(true);});$('refreshButton').addEventListener('click',()=>load().catch(e=>msg('appStatus',e.message,true)));
$('resellerForm').addEventListener('submit',async e=>{e.preventDefault();const b=$('createResellerButton');b.disabled=true;try{const iso=id=>$(id).value?new Date($(id).value+'T00:00:00').toISOString():null;const {data:d,error}=await db.rpc('commercial_owner_create_reseller_for_email',{p_owner_email:$('resellerEmail').value.trim(),p_legal_name:$('legalName').value.trim(),p_collection_mode:$('collectionMode').value,p_contract_starts_at:iso('contractStart'),p_contract_ends_at:iso('contractEnd')});if(error)throw error;msg('createStatus','تم إنشاء سجل الموزع بحالة انتظار التفعيل. المعرّف: '+d);$('resellerForm').reset();await load();}catch(e){msg('createStatus',e.message||String(e),true);}finally{b.disabled=false;}});
$('grantForm').addEventListener('submit',async e=>{e.preventDefault();const b=$('grantButton');b.disabled=true;try{const iso=id=>$(id).value?new Date($(id).value+'T00:00:00').toISOString():null;const {data:d,error}=await db.rpc('commercial_owner_grant_reseller_product',{p_reseller_id:$('grantReseller').value,p_product_id:$('grantProduct').value,p_max_business_tenants:Number($('maxTenants').value),p_max_discount_percent:Number($('maxDiscount').value),p_may_set_customer_price:$('maySetPrice').value==='true',p_valid_from:iso('grantStart')||new Date().toISOString(),p_valid_until:iso('grantEnd')});if(error)throw error;msg('grantStatus','تم حفظ التفويض. معرّف التفويض: '+d);await load();}catch(e){msg('grantStatus',e.message||String(e),true);}finally{b.disabled=false;}});
$('productCreateForm').addEventListener('submit',async e=>{e.preventDefault();const b=$('createProductButton');b.disabled=true;try{const {data:d,error}=await db.rpc('commercial_owner_create_product',{p_code:$('newProductCode').value.trim(),p_name:$('newProductName').value.trim(),p_description:$('newProductDescription').value.trim(),p_product_kind:$('newProductKind').value,p_lifecycle_status:$('newProductLifecycle').value,p_version:$('newProductVersion').value.trim()});if(error)throw error;msg('productCreateStatus','تم إنشاء المنتج. المعرّف: '+d);$('productCreateForm').reset();$('newProductVersion').value='1.0.0';await load();}catch(e){msg('productCreateStatus',e.message||String(e),true);}finally{b.disabled=false;}});
$('productEditForm').addEventListener('submit',async e=>{e.preventDefault();const b=$('saveProductButton');b.disabled=true;try{const {error}=await db.rpc('commercial_owner_update_product',{p_product_id:$('editProductId').value,p_name:$('editProductName').value.trim(),p_description:$('editProductDescription').value.trim(),p_product_kind:$('editProductKind').value,p_lifecycle_status:$('editProductLifecycle').value,p_version:$('editProductVersion').value.trim()});if(error)throw error;msg('productEditStatus','تم حفظ بيانات المنتج وتسجيل التغيير.');await load();}catch(e){msg('productEditStatus',e.message||String(e),true);}finally{b.disabled=false;}});
$('planEditForm').addEventListener('submit',async e=>{e.preventDefault();const b=$('savePlanButton');b.disabled=true;try{if(!confirm('تأكيد حفظ بيانات الباقة؟ التغيير لا يعدّل التراخيص السابقة.'))return;const {error}=await db.rpc('commercial_owner_update_product_plan',{p_plan_id:$('editPlanId').value,p_name:$('editPlanName').value.trim(),p_currency:$('editPlanCurrency').value,p_price:Number($('editPlanPrice').value),p_billing_period:$('editPlanPeriod').value,p_is_active:$('editPlanActive').value==='true'});if(error)throw error;msg('planEditStatus','تم حفظ تعديلات الباقة وتسجيل التغيير.');await load();}catch(e){msg('planEditStatus',e.message||String(e),true);}finally{b.disabled=false;}});
$('productList').addEventListener('click',async e=>{const editProduct=e.target.closest('[data-edit-product]');if(editProduct){const p=(data.products||[]).find(x=>x.id===editProduct.dataset.editProduct);if(!p)return;$('editProductId').value=p.id;$('editProductName').value=p.name||'';$('editProductDescription').value=p.description||'';$('editProductKind').value=p.product_kind||'module';$('editProductLifecycle').value=p.lifecycle_status||'planned';$('editProductVersion').value=p.version||'1.0.0';$('productEditForm').scrollIntoView({behavior:'smooth',block:'center'});return;}const editPlan=e.target.closest('[data-edit-plan]');if(editPlan){const p=(data.products||[]).flatMap(x=>x.plans||[]).find(x=>x.id===editPlan.dataset.editPlan);if(!p)return;$('editPlanId').value=p.id;$('editPlanName').value=p.name||'';$('editPlanPrice').value=p.price;$('editPlanCurrency').value=p.currency;$('editPlanPeriod').value=p.billing_period;$('editPlanActive').value=String(p.is_active);$('planEditForm').scrollIntoView({behavior:'smooth',block:'center'});return;}const b=e.target.closest('[data-save-lifecycle]');if(!b)return;if(!confirm('تأكيد تغيير حالة المنتج؟'))return;b.disabled=true;try{const sel=$('productList').querySelector('[data-lifecycle="'+b.dataset.saveLifecycle+'"]');const {error}=await db.rpc('commercial_owner_set_product_lifecycle',{p_product_id:b.dataset.saveLifecycle,p_lifecycle_status:sel.value});if(error)throw error;msg('appStatus','تم تحديث حالة المنتج.');await load();}catch(e){msg('appStatus',e.message||String(e),true);}finally{b.disabled=false;}});
$('planForm').addEventListener('submit',async e=>{e.preventDefault();const b=$('planButton');b.disabled=true;try{const {data,error}=await db.rpc('commercial_owner_create_product_plan',{p_product_id:$('planProduct').value,p_code:$('planCode').value.trim(),p_name:$('planName').value.trim(),p_currency:$('planCurrency').value,p_price:Number($('planPrice').value),p_billing_period:$('planPeriod').value,p_is_active:$('planActive').value==='true'});if(error)throw error;msg('planStatus','تم إنشاء الباقة. المعرّف: '+data);$('planForm').reset();await load();}catch(e){msg('planStatus',e.message||String(e),true);}finally{b.disabled=false;}});
$('resellerList').addEventListener('click',async e=>{const revoke=e.target.closest('[data-revoke-grant]');if(revoke){if(!confirm('إلغاء هذا التفويض ومنع إصدار تراخيص جديدة به؟'))return;revoke.disabled=true;try{const {error}=await db.rpc('commercial_owner_revoke_reseller_product_grant',{p_grant_id:revoke.dataset.revokeGrant});if(error)throw error;msg('appStatus','تم إلغاء التفويض. التراخيص الحالية لا تتأثر.');await load();}catch(e){msg('appStatus',e.message||String(e),true);}finally{revoke.disabled=false;}return;}const b=e.target.closest('[data-status],[data-save-mode]');if(!b)return;b.disabled=true;try{let result;if(b.dataset.status){result=await db.rpc('commercial_owner_set_reseller_status',{p_reseller_id:b.dataset.id,p_status:b.dataset.status});}else{const sel=$('resellerList').querySelector('[data-mode="'+b.dataset.saveMode+'"]');result=await db.rpc('commercial_owner_set_reseller_collection_mode',{p_reseller_id:b.dataset.saveMode,p_collection_mode:sel.value});}if(result.error)throw result.error;msg('appStatus','تم حفظ التغيير.');await load();}catch(e){msg('appStatus',e.message||String(e),true);}finally{b.disabled=false;}});

$('invoiceForm').addEventListener('submit',async e=>{e.preventDefault();const b=$('invoiceButton');b.disabled=true;try{const due=$('invoiceDueAt').value?new Date($('invoiceDueAt').value+'T23:59:59').toISOString():null;const {data,error}=await db.rpc('commercial_owner_issue_invoice',{p_license_id:$('invoiceLicenseId').value.trim(),p_amount:$('invoiceAmount').value?Number($('invoiceAmount').value):null,p_due_at:due});if(error)throw error;msg('financeStatus','تم إصدار الفاتورة. المعرّف: '+data);$('invoiceForm').reset();await load();}catch(e){msg('financeStatus',e.message||String(e),true);}finally{b.disabled=false;}});
$('commissionForm').addEventListener('submit',async e=>{e.preventDefault();const b=$('commissionButton');b.disabled=true;try{const {error}=await db.rpc('commercial_owner_set_reseller_financial_terms',{p_reseller_id:$('commissionReseller').value,p_commission_type:$('commissionType').value,p_commission_value:Number($('commissionValue').value),p_currency:$('commissionCurrency').value});if(error)throw error;msg('financeStatus','تم حفظ شروط العمولة للفواتير الجديدة فقط.');await load();}catch(e){msg('financeStatus',e.message||String(e),true);}finally{b.disabled=false;}});
$('centralPaymentForm').addEventListener('submit',async e=>{e.preventDefault();const b=$('centralPaymentButton');b.disabled=true;try{const {error}=await db.rpc('commercial_owner_confirm_central_payment',{p_invoice_id:$('centralInvoiceId').value.trim(),p_amount:Number($('centralAmount').value),p_payment_reference:$('centralReference').value.trim()||null});if(error)throw error;msg('financeStatus','تم تسجيل تأكيد استلام الدفعة.');$('centralPaymentForm').reset();await load();}catch(e){msg('financeStatus',e.message||String(e),true);}finally{b.disabled=false;}});
$('financeList').addEventListener('click',async e=>{const c=e.target.closest('[data-review-collection]'),s=e.target.closest('[data-review-settlement]');if(!c&&!s)return;const b=c||s;b.disabled=true;try{const {error}=c?await db.rpc('commercial_owner_review_collection_report',{p_report_id:c.dataset.id,p_decision:c.dataset.reviewCollection,p_note:null}):await db.rpc('commercial_owner_review_remittance',{p_settlement_id:s.dataset.id,p_decision:s.dataset.reviewSettlement,p_note:null});if(error)throw error;msg('financeStatus',c?'تم حفظ قرار مراجعة بلاغ التحصيل.':'تم حفظ قرار التسوية.');await load();}catch(e){msg('financeStatus',e.message||String(e),true);}finally{b.disabled=false;}});
const dateToIso=v=>v?new Date(v+'T00:00:00').toISOString():null;
$('directTenantForm').addEventListener('submit',async e=>{
 e.preventDefault();const b=$('directTenantCreateButton');b.disabled=true;
 try{
  if(!confirm('إنشاء سجل شركة بحالة انتظار التفعيل وربط مالكها بالحساب المسجل؟'))return;
  const {data:id,error}=await db.rpc('commercial_owner_create_direct_tenant_for_email',{
   p_display_name:$('directTenantName').value.trim(),
   p_owner_email:$('directTenantOwnerEmail').value.trim(),
   p_contact_phone:$('directTenantPhone').value.trim()||null
  });
  if(error)throw error;
  msg('directTenantStatus','تم إنشاء سجل الشركة بحالة انتظار التفعيل. رقم السجل: '+id);
  $('directTenantForm').reset();await load();
 }catch(e){msg('directTenantStatus',e.message||String(e),true);}
 finally{b.disabled=false;}
});
$('licenseIssueForm').addEventListener('submit',async e=>{
 e.preventDefault();const b=$('licenseIssueButton');b.disabled=true;
 try{
  const tenantId=$('licenseTenant').value,productId=$('licenseProduct').value,planId=$('licensePlan').value;
  if(!tenantId||!productId||!planId)throw new Error('اختر الشركة والمنتج والخطة الفعالة أولًا.');
  if(!confirm('تأكيد إصدار الترخيص؟ سيتم حفظ السعر وطريقة التحصيل ضمن لقطة العقد.'))return;
  const {data:id,error}=await db.rpc('commercial_owner_issue_license',{
   p_tenant_id:tenantId,p_product_id:productId,p_plan_id:planId,
   p_purchased_price:Number($('licensePrice').value),
   p_status:$('licenseInitialStatus').value,
   p_starts_at:dateToIso($('licenseStartsAt').value),
   p_ends_at:dateToIso($('licenseEndsAt').value),
   p_grace_ends_at:dateToIso($('licenseGraceEndsAt').value)
  });
  if(error)throw error;
  msg('licenseIssueStatus','تم إصدار الترخيص. المعرّف: '+id);
  $('licenseIssueForm').reset();await load();
 }catch(e){msg('licenseIssueStatus',e.message||String(e),true);}
 finally{b.disabled=false;}
});
for(const hostId of ['directCompanyList','resellerCompanyList']){
 $(hostId).addEventListener('click',async e=>{
  const tenant=e.target.closest('[data-tenant-status]');
  const license=e.target.closest('[data-license-save]');
  if(!tenant&&!license)return;
  const b=tenant||license;b.disabled=true;
  try{
   if(tenant){
    const status=tenant.dataset.tenantStatus;
    const text=status==='active'?'تفعيل الشركة':status==='suspended'?'إيقاف الشركة':'إغلاق الشركة نهائيًا';
    if(!confirm('تأكيد '+text+'؟'))return;
    const {error}=await db.rpc('commercial_owner_set_tenant_status',{p_tenant_id:tenant.dataset.tenantId,p_status:status});
    if(error)throw error;
    msg('appStatus','تم تحديث حالة الشركة والتراخيص التابعة وفق قواعد النظام.');await load();
   }else{
    if(!confirm('تأكيد حفظ حالة الترخيص ومدته؟'))return;
    const id=license.dataset.licenseSave;
    const {error}=await db.rpc('commercial_owner_update_license',{
     p_license_id:id,
     p_status:$(hostId).querySelector('[data-license-status="'+id+'"]').value,
     p_starts_at:dateToIso($(hostId).querySelector('[data-license-start="'+id+'"]').value),
     p_ends_at:dateToIso($(hostId).querySelector('[data-license-end="'+id+'"]').value),
     p_grace_ends_at:dateToIso($(hostId).querySelector('[data-license-grace="'+id+'"]').value)
    });
    if(error)throw error;
    msg('appStatus','تم تحديث الترخيص وتسجيل التغيير.');await load();
   }
  }catch(e){msg('appStatus',e.message||String(e),true);}
  finally{b.disabled=false;}
 });
}
async function boot(){if(!db)throw new Error('تعذر تحميل خدمة الحسابات.');const {data:d}=await db.auth.getSession();if(d.session){user=d.session.user;await load();showLogin(false);}else showLogin(true);}
boot().catch(e=>{showLogin(true);msg('loginStatus',e.message||String(e),true);});
})();