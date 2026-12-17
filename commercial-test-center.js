(()=>{'use strict';
const URL='https://llkxjglbxxsrhagjfhqx.supabase.co',KEY='sb_publishable_Z4CXAYTHYLxM5jHWC42blQ_vMIJYqAY';
const db=window.supabase?.createClient?.(URL,KEY),$=id=>document.getElementById(id);
const checks=[
 {id:'session',name:'جلسة المستخدم',rpc:null,roles:['owner','reseller','tenant']},
 {id:'owner',name:'لوحة مالك معارف',rpc:'commercial_owner_dashboard',roles:['owner'],optional:true},
 {id:'finance',name:'لوحة مالية المالك',rpc:'commercial_owner_financial_dashboard',roles:['owner'],optional:true},
 {id:'targets',name:'أهداف التفويض والصلاحيات',rpc:'commercial_owner_access_targets',roles:['owner'],optional:true},
 {id:'reseller',name:'لوحة الموزع',rpc:'commercial_reseller_dashboard',roles:['reseller'],optional:true},
 {id:'resellerFinance',name:'مالية الموزع',rpc:'commercial_reseller_financial_dashboard',roles:['reseller'],optional:true},
 {id:'resellerAccess',name:'تفويضات الموزع',rpc:'commercial_reseller_access',roles:['reseller'],optional:true},
 {id:'tenant',name:'شركات المستخدم وعضوياته',rpc:'commercial_tenant_my_companies',roles:['tenant'],optional:true}
];
let user=null,role='unknown';
function showLogin(v){$('loginPanel').classList.toggle('hidden',!v);$('testPanel').classList.toggle('hidden',v);}
function result(id,state,detail){const e=document.querySelector('[data-result="'+id+'"]');if(!e)return;e.querySelector('.result').textContent=state;e.querySelector('.result').className='result '+(state==='ناجح'?'ok':state==='تعذر'?'bad':'pending');e.querySelector('.detail').textContent=detail||'';}
function renderTiles(){const root=$('results');root.replaceChildren();for(const c of checks){const tile=document.createElement('article');tile.className='tile';tile.dataset.result=c.id;const h=document.createElement('h3');h.textContent=c.name;const p=document.createElement('p');p.className='muted';p.textContent=c.rpc?'فحص اتصال وصلاحية RPC للقراءة فقط':'تم التحقق من جلسة الدخول';const s=document.createElement('div');s.className='result pending';s.textContent='لم يبدأ';const d=document.createElement('div');d.className='detail muted';d.textContent='بانتظار الفحص';tile.append(h,p,s,d);root.append(tile);}}
async function identify(){user=(await db.auth.getUser()).data.user;if(!user){showLogin(true);return;}$('who').textContent=user.email||user.id;$('role').textContent='يتم تحديد نوع صلاحية الحساب من استجابات السيرفر.';showLogin(false);renderTiles();await runChecks();}
async function runChecks(){if(!user)return;
 for(const c of checks)if(c.id!=='session')result(c.id,'لم يبدأ','بانتظار تحديد دور الحساب.');
 result('session','ناجح','تم التحقق من جلسة Supabase.');
 const probes=[
  {role:'owner',name:'مالك معارف',rpc:'commercial_owner_dashboard'},
  {role:'reseller',name:'موزع',rpc:'commercial_reseller_dashboard'},
  {role:'tenant',name:'عضو شركة',rpc:'commercial_tenant_my_companies'}
 ];
 let selected=null,tenantData=null;
 for(const p of probes){const {data,error}=await db.rpc(p.rpc);if(!error){selected=p;tenantData=data;break;}}
 if(!selected){role='مستخدم مسجل — لم يتم العثور على دور تجاري';$('role').textContent='نوع الحساب: '+role;for(const c of checks)if(c.id!=='session')result(c.id,'غير منطبق','الحساب لا يملك أحد أدوار الإدارة التجارية المعروفة.');return;}
 role=selected.name;$('role').textContent='نوع الحساب المكتشف: '+role;
 const map=selected.role==='owner'?[['owner','commercial_owner_dashboard'],['finance','commercial_owner_financial_dashboard'],['targets','commercial_owner_access_targets']]:
 selected.role==='reseller'?[['reseller','commercial_reseller_dashboard'],['resellerFinance','commercial_reseller_financial_dashboard'],['resellerAccess','commercial_reseller_access']]:
 [['tenant','commercial_tenant_my_companies']];
 for(const [id,rpc] of map){const {data,error}=await db.rpc(rpc);if(error)result(id,'تعذر',error.message||'تعذر تنفيذ الفحص');else result(id,'ناجح','استجاب السيرفر بنجاح.');}
 for(const c of checks)if(c.id!=='session'&&!map.some(x=>x[0]===c.id))result(c.id,'غير منطبق','هذا الفحص مخصص لدور آخر، وليس عطلًا.');
 const labels=['اختبارات SQL على قاعدة معزولة','اختبار المتصفح لكل دور وصلاحياته','اختبار نشر المتجر وطلب تجريبي من البداية للنهاية','تأكيد الترحيلات على بيئة اختبار'];
 $('readiness').replaceChildren();for(const label of labels){const p=document.createElement('p');p.textContent='○ '+label+' — لم يتم بعد';$('readiness').append(p);}
}
$('loginForm').addEventListener('submit',async e=>{e.preventDefault();$('loginButton').disabled=true;const {error}=await db.auth.signInWithPassword({email:$('email').value.trim(),password:$('password').value});$('loginButton').disabled=false;if(error){$('loginStatus').textContent=error.message;$('loginStatus').classList.remove('hidden');return;}await identify();});
$('runAll').addEventListener('click',runChecks);
$('logout').addEventListener('click',async()=>{await db.auth.signOut();user=null;showLogin(true);});
db?.auth.onAuthStateChange((_event,session)=>{if(session?.user&&!user)identify();});
if(db)identify().catch(e=>{showLogin(true);$('loginStatus').textContent=e.message;$('loginStatus').classList.remove('hidden');});
})();