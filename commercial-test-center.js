(()=>{'use strict';
const URL='https://llkxjglbxxsrhagjfhqx.supabase.co',KEY='sb_publishable_Z4CXAYTHYLxM5jHWC42blQ_vMIJYqAY';
const db=window.supabase?.createClient?.(URL,KEY),$=id=>document.getElementById(id);
const checks=[
 {id:'session',name:'جلسة المستخدم',rpc:null},
 {id:'owner',name:'لوحة مالك معارف',rpc:'commercial_owner_dashboard'},
 {id:'finance',name:'لوحة مالية المالك',rpc:'commercial_owner_financial_dashboard'},
 {id:'targets',name:'أهداف التفويض والصلاحيات',rpc:'commercial_owner_access_targets'},
 {id:'reseller',name:'لوحة الموزع',rpc:'commercial_reseller_dashboard'},
 {id:'resellerFinance',name:'مالية الموزع',rpc:'commercial_reseller_financial_dashboard'},
 {id:'resellerAccess',name:'تفويضات الموزع',rpc:'commercial_reseller_access'},
 {id:'tenant',name:'شركات المستخدم وعضوياته',rpc:'commercial_tenant_my_companies'}
];
let user=null,role='unknown',identifying=false,checking=false;
function showLogin(v){$('loginPanel').classList.toggle('hidden',!v);$('testPanel').classList.toggle('hidden',v);}
function showError(message){$('loginStatus').textContent=message;$('loginStatus').classList.remove('hidden');}
function result(id,state,detail){const e=document.querySelector('[data-result="'+id+'"]');if(!e)return;e.querySelector('.result').textContent=state;e.querySelector('.result').className='result '+(state==='ناجح'?'ok':state==='تعذر'?'bad':'pending');e.querySelector('.detail').textContent=detail||'';}
function renderTiles(){const root=$('results');root.replaceChildren();for(const c of checks){const tile=document.createElement('article');tile.className='tile';tile.dataset.result=c.id;const h=document.createElement('h3');h.textContent=c.name;const p=document.createElement('p');p.className='muted';p.textContent=c.rpc?'فحص اتصال وصلاحية RPC للقراءة فقط':'تم التحقق من جلسة الدخول';const s=document.createElement('div');s.className='result pending';s.textContent='لم يبدأ';const d=document.createElement('div');d.className='detail muted';d.textContent='بانتظار الفحص';tile.append(h,p,s,d);root.append(tile);}}
async function identify(){
 if(identifying)return;identifying=true;
 try{
  const {data,error}=await db.auth.getUser();if(error)throw error;
  user=data.user;
  if(!user){showLogin(true);return;}
  $('who').textContent=user.email||user.id;$('role').textContent='يتم تحديد نوع صلاحية الحساب من استجابات السيرفر.';
  $('loginStatus').classList.add('hidden');showLogin(false);renderTiles();await runChecks();
 }catch(e){showLogin(true);showError(e.message||'تعذر التحقق من جلسة الدخول.');}
 finally{identifying=false;}
}
async function runChecks(){
 if(!user||checking)return;checking=true;$('runAll').disabled=true;
 try{
  for(const c of checks)result(c.id,'لم يبدأ','بانتظار تحديد دور الحساب.');
  result('session','ناجح','تم التحقق من جلسة Supabase.');
  const probes=[
   {role:'owner',name:'مالك معارف',rpc:'commercial_owner_dashboard',id:'owner'},
   {role:'reseller',name:'موزع',rpc:'commercial_reseller_dashboard',id:'reseller'},
   {role:'tenant',name:'عضو شركة',rpc:'commercial_tenant_my_companies',id:'tenant'}
  ];
  let selected=null,probeData=null;
  for(const p of probes){const {data,error}=await db.rpc(p.rpc);if(!error){selected=p;probeData=data;break;}}
  if(!selected){role='مستخدم مسجل — لم يتم العثور على دور تجاري';$('role').textContent='نوع الحساب: '+role;for(const c of checks)if(c.id!=='session')result(c.id,'غير منطبق','الحساب لا يملك أحد أدوار الإدارة التجارية المعروفة.');return;}
  role=selected.name;$('role').textContent='نوع الحساب المكتشف: '+role;
  const map=selected.role==='owner'?[['owner','commercial_owner_dashboard'],['finance','commercial_owner_financial_dashboard'],['targets','commercial_owner_access_targets']]:
   selected.role==='reseller'?[['reseller','commercial_reseller_dashboard'],['resellerFinance','commercial_reseller_financial_dashboard'],['resellerAccess','commercial_reseller_access']]:
   [['tenant','commercial_tenant_my_companies']];
  for(const [id,rpc] of map){
   if(id===selected.id){result(id,'ناجح','استجاب السيرفر بنجاح؛ تم استخدام نتيجة تحديد الدور دون تكرار الطلب.');continue;}
   const {error}=await db.rpc(rpc);
   if(error)result(id,'تعذر',error.message||'تعذر تنفيذ الفحص');
   else result(id,'ناجح','استجاب السيرفر بنجاح.');
  }
  for(const c of checks)if(c.id!=='session'&&!map.some(x=>x[0]===c.id))result(c.id,'غير منطبق','هذا الفحص مخصص لدور آخر، وليس عطلًا.');
  const labels=['اختبارات SQL على قاعدة معزولة','اختبار المتصفح لكل دور وصلاحياته','اختبار نشر المتجر وطلب تجريبي من البداية للنهاية','تأكيد الترحيلات على بيئة اختبار'];
  $('readiness').replaceChildren();for(const label of labels){const p=document.createElement('p');p.textContent='○ '+label+' — لم يتم بعد';$('readiness').append(p);}
 }catch(e){showError(e.message||'حدث خطأ أثناء الفحص.');}
 finally{checking=false;$('runAll').disabled=false;}
}
$('loginForm').addEventListener('submit',async e=>{e.preventDefault();if(!db){showError('تعذر تحميل مكتبة الاتصال. أعد تحميل الصفحة.');return;}$('loginButton').disabled=true;try{const {error}=await db.auth.signInWithPassword({email:$('email').value.trim(),password:$('password').value});if(error)throw error;await identify();}catch(err){showError(err.message||'تعذر تسجيل الدخول.');}finally{$('loginButton').disabled=false;}});
$('runAll').addEventListener('click',runChecks);
$('logout').addEventListener('click',async()=>{if(!db)return;await db.auth.signOut();user=null;role='unknown';showLogin(true);});
if(db){db.auth.onAuthStateChange((_event,session)=>{if(session?.user&&!user&&!identifying)identify();});identify();}
else{showLogin(true);showError('مكتبة Supabase غير متاحة حاليًا. تحقق من الاتصال ثم أعد التحميل.');}
})();