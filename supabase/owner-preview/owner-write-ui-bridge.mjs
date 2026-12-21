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
  panel.append(grid);
  const actions=node("div",{class:"actions"});
  const lifecycleButton=node("button",{type:"button",class:"btn",id:"ownerWriteLifecycleButton"},"حفظ حالة المنتج");
  const planButton=node("button",{type:"button",class:"btn alt",id:"ownerWritePlanButton"},"إنشاء باقة");
  actions.append(lifecycleButton,planButton);panel.append(actions);
  const status=node("p",{id:"ownerWriteStatus","aria-live":"polite",class:"notice"},"اتصال الكتابة غير مفعل حتى تنفيذ عملية اختبار.");
  panel.append(status);page.append(panel);

  async function run(button,work,success){
    button.disabled=true;statusLine(panel,"جارٍ تنفيذ العملية في قاعدة الاختبار...","loading");
    try{
      const session=await supabase.auth.getSession();
      if(session?.error||!session?.data?.session?.user?.id) throw new Error("يلزم تسجيل الدخول بحساب المالك الاختباري.");
      const result=await work();
      if(result?.error) throw Object.assign(new Error(rpcError(result.error)),{code:result.error.code});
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

  return Object.freeze({connected:true,actions:["commercial_owner_set_product_lifecycle","commercial_owner_create_product_plan"]});
}
