/**
 * Isolated owner write workbench.
 * This module is deliberately hidden unless an explicitly marked local test
 * runtime is injected. It only invokes a small allowlist of owner RPCs.
 */
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const LOCAL=/^http:\/\/(localhost|127\.0\.0\.1):54321$/i;
const LIFECYCLE=new Set(["in_development","available","maintenance","retired"]);
const PERIODS=new Set(["monthly","quarterly","yearly","one_time"]);

function node(tag,attrs={},text=""){
  const el=document.createElement(tag);
  for(const [k,v] of Object.entries(attrs)) if(k==="class") el.className=v; else el.setAttribute(k,v);
  if(text) el.textContent=text;
  return el;
}
function field(label,id,type="text",value=""){
  const wrap=node("label",{class:"field"},label);
  const input=node("input",{id,type,value,autocomplete:"off"});
  wrap.append(input); return wrap;
}
function selectField(label,id,options){
  const wrap=node("label",{class:"field"},label), select=node("select",{id});
  for(const [value,text] of options){const option=node("option",{value},text);select.append(option);}
  wrap.append(select);return wrap;
}
function statusLine(panel,message,state="neutral"){
  const line=panel.querySelector("#ownerWriteStatus");
  line.textContent=message;line.dataset.state=state;
}
function read(panel,id){return panel.querySelector("#"+id).value.trim();}
function requireUuid(value,label){if(!UUID.test(value)) throw new Error(label+" لازم يكون UUID صحيح.");return value;}
function rpcError(error){
  if(error?.code==="42501") return "الحساب غير مصرح له بتنفيذ العملية (42501).";
  return error?.message||"فشلت العملية.";
}

export function connectOwnerWriteUi({supabase,supabaseUrl,isIsolatedTestRuntime=false}){
  if(isIsolatedTestRuntime!==true||!LOCAL.test(supabaseUrl||"")) return Object.freeze({connected:false,reason:"ISOLATED_RUNTIME_REQUIRED"});
  if(!supabase||typeof supabase.rpc!=="function"||typeof supabase.auth?.getSession!=="function") throw new Error("Authenticated isolated Supabase client required.");
  const page=document.getElementById("page-home"); if(!page) throw new Error("Owner home page not found.");
  const old=document.getElementById("ownerIsolatedWriteWorkbench"); if(old) old.remove();

  const panel=node("section",{id:"ownerIsolatedWriteWorkbench",class:"panel"});
  panel.append(node("div",{class:"head"}, "عمليات المالك — اختبار محلي معزول فقط"));
  panel.append(node("p",{class:"notice"},"هذه الأدوات لا تظهر إلا عند حقن بيئة اختبار محلية. لا تستخدم بيانات إنتاج أو مفاتيح Service Role داخل المتصفح."));
  const grid=node("div",{class:"formgrid"});
  grid.append(field("معرّف المنتج","ownerWriteProductId"));
  grid.append(selectField("حالة المنتج","ownerWriteLifecycle",[["available","متاح"],["in_development","قيد التطوير"],["maintenance","صيانة"],["retired","متوقف"]]));
  grid.append(field("رمز الباقة","ownerWritePlanCode"));
  grid.append(field("اسم الباقة","ownerWritePlanName"));
  grid.append(field("السعر","ownerWritePlanPrice","number","10"));
  grid.append(selectField("دورة الفوترة","ownerWritePlanPeriod",[["monthly","شهري"],["quarterly","ربع سنوي"],["yearly","سنوي"],["one_time","مرة واحدة"]]));
  grid.append(field("اسم الشركة المباشرة","ownerWriteTenantName"));
  grid.append(field("بريد مالك الشركة المسجل","ownerWriteTenantEmail","email"));
  grid.append(field("بريد التواصل العام (اختياري)","ownerWriteTenantContactEmail","email"));
  grid.append(field("هاتف التواصل (اختياري)","ownerWriteTenantPhone","tel"));
  grid.append(field("معرّف الشركة أو الموزع للصلاحية / معرّف الشركة للحالة","ownerWriteTenantId"));
  grid.append(selectField("حالة الشركة","ownerWriteTenantStatus",[["pending","معلقة"],["active","نشطة"],["suspended","موقوفة"],["closed","مغلقة"]]));
  grid.append(selectField("نوع نطاق الصلاحية","ownerWritePolicyScope",[["tenant","شركة مباشرة"],["reseller","موزع"]]));
  grid.append(field("مفتاح الصلاحية","ownerWritePolicyCapability"));
  grid.append(selectField("السماح","ownerWritePolicyAllowed",[["true","مسموح"],["false","ممنوع"]]));
  panel.append(grid);
  const actions=node("div",{class:"actions"});
  const lifecycleButton=node("button",{type:"button",class:"btn",id:"ownerWriteLifecycleButton"},"حفظ حالة المنتج");
  const planButton=node("button",{type:"button",class:"btn alt",id:"ownerWritePlanButton"},"إنشاء باقة");
  const tenantButton=node("button",{type:"button",class:"btn",id:"ownerWriteTenantButton"},"إنشاء شركة مباشرة");
  const tenantStatusButton=node("button",{type:"button",class:"btn alt",id:"ownerWriteTenantStatusButton"},"تحديث حالة الشركة");
  const policyButton=node("button",{type:"button",class:"btn",id:"ownerWritePolicyButton"},"حفظ صلاحية الشركة/الموزع");
  actions.append(lifecycleButton,planButton,tenantButton,tenantStatusButton,policyButton);panel.append(actions);
  const status=node("p",{id:"ownerWriteStatus","aria-live":"polite",class:"notice"},"اتصال الكتابة غير مفعل حتى تنفيذ عملية اختبار.");
  panel.append(status);page.append(panel);

  async function run(button,work,success){
    button.disabled=true;panel.dataset.lastMutation="pending";panel.dataset.lastErrorCode="";delete panel.dataset.lastResult;statusLine(panel,"جارٍ تنفيذ العملية في قاعدة الاختبار...","loading");
    try{
      const session=await supabase.auth.getSession();
      if(session?.error||!session?.data?.session?.user?.id) throw new Error("يلزم تسجيل الدخول بحساب المالك الاختباري.");
      const result=await work();
      if(result?.error) throw Object.assign(new Error(rpcError(result.error)),{code:result.error.code});
      panel.dataset.lastResult = result?.data == null ? "" : String(result.data);
      statusLine(panel,success(result?.data),"success");
      panel.dataset.lastMutation="success";
    }catch(error){
      statusLine(panel,error.message||rpcError(error),"error");
      panel.dataset.lastMutation="error";
      panel.dataset.lastErrorCode=error.code||"";
    }finally{button.disabled=false;}
  }

  lifecycleButton.addEventListener("click",()=>run(lifecycleButton,async()=>{
    const productId=requireUuid(read(panel,"ownerWriteProductId"),"معرّف المنتج");
    const lifecycle=read(panel,"ownerWriteLifecycle");
    if(!LIFECYCLE.has(lifecycle)) throw new Error("حالة المنتج غير معتمدة.");
    return supabase.rpc("commercial_owner_set_product_lifecycle",{p_product_id:productId,p_lifecycle_status:lifecycle});
  },()=>"تم تحديث حالة المنتج وتسجيل العملية في بيئة الاختبار."));

  planButton.addEventListener("click",()=>run(planButton,async()=>{
    const productId=requireUuid(read(panel,"ownerWriteProductId"),"معرّف المنتج");
    const code=read(panel,"ownerWritePlanCode"),name=read(panel,"ownerWritePlanName");
    const price=Number(read(panel,"ownerWritePlanPrice")),period=read(panel,"ownerWritePlanPeriod");
    if(!/^[a-z0-9][a-z0-9_-]{2,39}$/i.test(code)) throw new Error("رمز الباقة يجب أن يكون 3–40 حرفًا/رقمًا أو شرطة.");
    if(name.length<2||name.length>100) throw new Error("اسم الباقة مطلوب (2–100 حرف).");
    if(!Number.isFinite(price)||price<0) throw new Error("السعر يجب أن يكون صفرًا أو أكبر.");
    if(!PERIODS.has(period)) throw new Error("دورة الفوترة غير معتمدة.");
    return supabase.rpc("commercial_owner_create_product_plan",{p_product_id:productId,p_code:code,p_name:name,p_currency:"EGP",p_price:price,p_billing_period:period,p_is_active:true});
  },(id)=>"تم إنشاء الباقة بنجاح. المعرّف: "+String(id||"تم الحفظ")+"." ));

  tenantButton.addEventListener("click",()=>run(tenantButton,async()=>{
    const name=read(panel,"ownerWriteTenantName"),email=read(panel,"ownerWriteTenantEmail"),contactEmail=read(panel,"ownerWriteTenantContactEmail"),phone=read(panel,"ownerWriteTenantPhone");
    if(name.length<2||name.length>180) throw new Error("اسم الشركة مطلوب (2–180 حرفًا).");
    if(!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) throw new Error("أدخل بريد مالك مسجلًا وصحيحًا.");
    if(contactEmail&&!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(contactEmail)) throw new Error("بريد التواصل العام غير صحيح.");
    return supabase.rpc("commercial_owner_create_direct_tenant_for_email",{p_display_name:name,p_owner_email:email,p_contact_email:contactEmail||null,p_contact_phone:phone||null});
  },(id)=>"تم إنشاء الشركة المباشرة. معرّف الشركة: "+String(id||"غير متاح")+"." ));

  tenantStatusButton.addEventListener("click",()=>run(tenantStatusButton,async()=>{
    const tenantId=requireUuid(read(panel,"ownerWriteTenantId"),"معرّف الشركة");
    const status=read(panel,"ownerWriteTenantStatus");
    if(!["pending","active","suspended","closed"].includes(status)) throw new Error("حالة الشركة غير معتمدة.");
    return supabase.rpc("commercial_owner_set_tenant_status",{p_tenant_id:tenantId,p_status:status});
  },()=>"تم تحديث حالة الشركة. إيقافها أو إغلاقها يسحب التراخيص النشطة وفق قواعد النظام."));

  policyButton.addEventListener("click",()=>run(policyButton,async()=>{
    const scope=read(panel,"ownerWritePolicyScope"),scopeId=requireUuid(read(panel,"ownerWriteTenantId"),"معرّف النطاق");
    const capability=read(panel,"ownerWritePolicyCapability"),allowed=read(panel,"ownerWritePolicyAllowed")==="true";
    const allowedCapabilities=scope==="tenant"
      ? new Set(["tenant.view_dashboard","tenant.manage_profile","tenant.manage_members","tenant.manage_branches","tenant.manage_catalog","tenant.manage_orders","tenant.view_finance","tenant.view_reports","tenant.manage_integrations","tenant.manage_restaurants","tenant.manage_delivery"])
      : new Set(["reseller.view_companies","reseller.view_grants","reseller.create_companies","reseller.view_finance","reseller.report_collections","reseller.manage_customer_pricing"]);
    if(!allowedCapabilities.has(capability)) throw new Error("اختر مفتاح صلاحية معتمدًا لهذا النطاق.");
    return supabase.rpc("commercial_owner_set_access_policy",{p_scope_type:scope,p_scope_id:scopeId,p_capability_key:capability,p_is_allowed:allowed});
  },()=>"تم حفظ الصلاحية وتسجيل أثر التدقيق."));

  return Object.freeze({connected:true,actions:["commercial_owner_set_product_lifecycle","commercial_owner_create_product_plan","commercial_owner_create_direct_tenant_for_email","commercial_owner_set_tenant_status","commercial_owner_set_access_policy"]});
}
