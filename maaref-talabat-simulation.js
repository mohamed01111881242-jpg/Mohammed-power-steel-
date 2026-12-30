(() => {
'use strict';
const KEY='maaref_talabat_demo_v1';
const page=/customer\.html$/i.test(location.pathname)?'customer':/courier\.html$/i.test(location.pathname)?'courier':/admin\.html$/i.test(location.pathname)?'admin':'';
if(!page||document.getElementById('mrfTalabatLauncher'))return;
const seed={version:1,orders:[],restaurants:[
{id:'r1',name:'مطعم البيتزا',category:'بيتزا ومخبوزات',eta:'25–35 دقيقة',items:[{id:'p1',name:'بيتزا مارجريتا',description:'جبنة موزاريلا وصلصة طماطم',price:95},{id:'p2',name:'بيتزا خضار',description:'خضروات طازجة وجبنة',price:110},{id:'p3',name:'بطاطس ودجز',description:'بطاطس متبلة',price:38}]},
{id:'r2',name:'برجر ستريت',category:'برجر ووجبات سريعة',eta:'20–30 دقيقة',items:[{id:'b1',name:'تشيز برجر',description:'برجر لحم وجبنة شيدر',price:105},{id:'b2',name:'برجر دجاج',description:'دجاج مقرمش وصوص خاص',price:88},{id:'b3',name:'حلقات بصل',description:'6 قطع',price:32}]},
{id:'r3',name:'كشري التحرير',category:'أكل مصري',eta:'30–40 دقيقة',items:[{id:'k1',name:'كشري كبير',description:'عدس وأرز ومكرونة وصلصة',price:65},{id:'k2',name:'كشري وسط',description:'وجبة كشري متوسطة',price:48},{id:'k3',name:'أرز باللبن',description:'علبة واحدة',price:25}]}
]};
const labels={new:'طلب جديد — ينتظر المطعم',accepted:'المطعم قبل الطلب',preparing:'جاري تجهيز الطلب',ready:'الطلب جاهز للاستلام',assigned:'تم تعيين مندوب تجريبي',picked_up:'المندوب استلم الطلب',on_the_way:'الطلب في الطريق',delivered:'تم التسليم',cancelled:'ملغي في المحاكاة'};
const money=n=>Number(n||0).toFixed(0)+' ج.م';
const esc=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
function copySeed(){return JSON.parse(JSON.stringify(seed));}
function read(){try{const v=JSON.parse(localStorage.getItem(KEY)||'null');if(v&&Array.isArray(v.orders)&&Array.isArray(v.restaurants))return v;}catch(_){}return copySeed();}
let state=read(),cart=[],selected=state.restaurants[0].id;
function save(){localStorage.setItem(KEY,JSON.stringify(state));}
function node(tag,attrs,html){const n=document.createElement(tag);Object.entries(attrs||{}).forEach(([k,v])=>n.setAttribute(k,v));n.innerHTML=html||'';return n;}
const css='#mrfTalabatLauncher{position:fixed;z-index:100020;right:14px;left:auto;bottom:18px;border:0;border-radius:999px;padding:13px 17px;background:#c62828;color:#fff;font:800 14px system-ui;box-shadow:0 8px 28px #0003;cursor:pointer}'+
'#mrfTalabatOverlay{position:fixed;inset:0;z-index:10021;background:#101827aa;display:none;align-items:center;justify-content:center;padding:12px;direction:rtl;font-family:system-ui}#mrfTalabatOverlay.open{display:flex}'+
'#mrfTalabatPanel{background:#f7f8fa;color:#202938;width:min(980px,100%);max-height:94vh;overflow:auto;border-radius:20px;box-shadow:0 25px 80px #0005}#mrfTalabatPanel *{box-sizing:border-box}'+
'#mrfTalabatPanel .mrf-head{position:sticky;top:0;z-index:2;background:#fff;border-bottom:1px solid #e5e7eb;padding:15px 18px;display:flex;align-items:center;justify-content:space-between;gap:10px}#mrfTalabatPanel .mrf-head h2{margin:0;font-size:18px}'+
'#mrfTalabatPanel .mrf-demo{font-size:11px;font-weight:900;color:#8a4b00;background:#fff1cc;border:1px solid #f0d28c;border-radius:999px;padding:5px 9px}#mrfTalabatPanel .mrf-close{border:0;background:#edf0f4;border-radius:10px;padding:8px 12px;font-weight:800;cursor:pointer}'+
'#mrfTalabatPanel .mrf-body{padding:16px}#mrfTalabatPanel .mrf-grid{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:10px}#mrfTalabatPanel .mrf-card{background:#fff;border:1px solid #e5e7eb;border-radius:15px;padding:13px;min-width:0}'+
'#mrfTalabatPanel .mrf-card h3{margin:0 0 5px;font-size:15px}#mrfTalabatPanel .mrf-muted{color:#697586;font-size:12px;line-height:1.6}#mrfTalabatPanel .mrf-row{display:flex;justify-content:space-between;align-items:center;gap:10px;padding:10px 0;border-bottom:1px solid #edf0f3}'+
'#mrfTalabatPanel button{cursor:pointer;font:700 13px system-ui}#mrfTalabatPanel .mrf-primary{border:0;background:#c62828;color:#fff;border-radius:10px;padding:10px 13px}#mrfTalabatPanel .mrf-secondary{border:1px solid #d5dbe3;background:#fff;color:#273444;border-radius:10px;padding:9px 12px}'+
'#mrfTalabatPanel input{width:100%;border:1px solid #d8dee7;border-radius:10px;padding:11px;font:14px system-ui;background:#fff}#mrfTalabatPanel .mrf-status{display:inline-block;border-radius:999px;padding:5px 9px;background:#eef2f7;color:#344054;font-size:11px;font-weight:800}'+
'#mrfTalabatPanel .mrf-timeline{display:flex;flex-wrap:wrap;gap:6px;margin-top:10px}#mrfTalabatPanel .mrf-timeline span{font-size:10px;border-radius:999px;padding:5px 7px;background:#edf0f3;color:#667085}#mrfTalabatPanel .mrf-timeline span.done{background:#dff5e8;color:#12623a}'+
'#mrfTalabatPanel .mrf-empty{padding:18px;text-align:center;color:#697586;background:#fff;border:1px dashed #cbd5e1;border-radius:14px}#mrfTalabatPanel .mrf-title{margin:0 0 12px;font-size:16px}#mrfTalabatPanel .mrf-alert{padding:10px 12px;border-radius:11px;background:#fff4df;color:#7a4b00;font-size:12px;margin-bottom:12px}'+
'@media(max-width:650px){#mrfTalabatPanel .mrf-grid{grid-template-columns:1fr 1fr}#mrfTalabatPanel .mrf-body{padding:11px}#mrfTalabatPanel .mrf-card{padding:10px}}@media(max-width:390px){#mrfTalabatPanel .mrf-grid{grid-template-columns:1fr}}';
document.head.appendChild(node('style',{id:'mrfTalabatStyles'},css));
const launcher=node('button',{id:'mrfTalabatLauncher','aria-haspopup':'dialog'},'🍔 محاكاة طلبات');
const overlay=node('div',{id:'mrfTalabatOverlay','aria-hidden':'true'});
const panel=node('section',{id:'mrfTalabatPanel',role:'dialog','aria-modal':'true','aria-label':'محاكاة طلبات معارف'});
overlay.appendChild(panel);document.body.append(launcher,overlay);
function open(){render();overlay.classList.add('open');overlay.setAttribute('aria-hidden','false');}
function close(){overlay.classList.remove('open');overlay.setAttribute('aria-hidden','true');}
launcher.addEventListener('click',open);overlay.addEventListener('click',e=>{if(e.target===overlay)close();});document.addEventListener('keydown',e=>{if(e.key==='Escape')close();});
function head(title){return '<div class="mrf-head"><div><h2>'+title+'</h2><span class="mrf-demo">وضع تجريبي — لا دفع ولا حفظ في قاعدة البيانات</span></div><button class="mrf-close" id="mrfTalabatClose">إغلاق ✕</button></div>';}
function timeline(o){const steps=['new','accepted','preparing','ready','assigned','picked_up','on_the_way','delivered'],at=steps.indexOf(o.status);return '<div class="mrf-timeline">'+steps.map((s,i)=>'<span class="'+(i<=at?'done':'')+'">'+labels[s]+'</span>').join('')+'</div>';}
function customer(){
 const r=state.restaurants.find(x=>x.id===selected)||state.restaurants[0],sum=cart.reduce((n,x)=>n+x.price*x.qty,0),orders=state.orders.slice().reverse();
 let out='<div class="mrf-body"><div class="mrf-alert">محاكاة مستقلة لطلب الطعام. المطاعم والأصناف والأسعار وبدل التوصيل تجريبية.</div><h3 class="mrf-title">اختار مطعمك</h3><div class="mrf-grid">';
 state.restaurants.forEach(x=>{out+='<button class="mrf-card" data-restaurant="'+x.id+'" style="text-align:right"><h3>🍽️ '+esc(x.name)+'</h3><div class="mrf-muted">'+esc(x.category)+' · '+x.eta+'</div></button>';});
 out+='</div><div class="mrf-card" style="margin-top:12px"><h3>'+esc(r.name)+' — قائمة الطعام</h3>';
 r.items.forEach(i=>{out+='<div class="mrf-row"><div><strong>'+esc(i.name)+'</strong><div class="mrf-muted">'+esc(i.description)+' · '+money(i.price)+'</div></div><button class="mrf-primary" data-add="'+i.id+'">أضف</button></div>';});
 out+='</div><div class="mrf-card" style="margin-top:12px"><h3>🛒 سلة الطلب</h3>';
 if(cart.length){cart.forEach(x=>{out+='<div class="mrf-row"><div>'+esc(x.name)+' × '+x.qty+'<div class="mrf-muted">'+money(x.price*x.qty)+'</div></div><button class="mrf-secondary" data-remove="'+x.id+'">حذف</button></div>';});}else out+='<div class="mrf-empty">السلة فارغة. أضف صنفًا من القائمة.</div>';
 out+='<div class="mrf-row"><span>الأصناف</span><strong>'+money(sum)+'</strong></div><div class="mrf-row"><span>توصيل تجريبي</span><strong>15 ج.م</strong></div><div class="mrf-row"><strong>الإجمالي التجريبي</strong><strong>'+money(sum+15)+'</strong></div><label class="mrf-muted" for="mrfDemoAddress">عنوان توصيل تجريبي</label><input id="mrfDemoAddress" maxlength="160" placeholder="مثال: شارع النصر — عنوان افتراضي للاختبار"><label class="mrf-muted" for="mrfDemoNote">ملاحظة (اختياري)</label><input id="mrfDemoNote" maxlength="160" placeholder="تعليمات الطلب"><button class="mrf-primary" id="mrfDemoPlaceOrder" '+(cart.length?'':'disabled')+' style="width:100%;margin-top:12px">تأكيد الطلب التجريبي — الدفع عند الاستلام (محاكاة)</button></div>';
 out+='<h3 class="mrf-title" style="margin-top:18px">طلباتي التجريبية</h3>';
 if(orders.length){orders.forEach(o=>{out+='<div class="mrf-card" style="margin-bottom:10px"><div class="mrf-row"><strong>'+esc(o.id)+' · '+esc(o.restaurantName)+'</strong><span class="mrf-status">'+labels[o.status]+'</span></div><div class="mrf-muted">'+esc(o.address)+' · '+money(o.total)+' · '+esc(o.courierName||'لم يُعيّن مندوب بعد')+'</div>'+timeline(o)+(o.rating?'<div class="mrf-muted">تقييمك: '+o.rating+'/5</div>':'')+'</div>';});}else out+='<div class="mrf-empty">لم تنشئ طلبًا تجريبيًا بعد.</div>';
 return out+'</div>';
}
function courier(){
 const orders=state.orders.filter(o=>['assigned','picked_up','on_the_way'].includes(o.status)).reverse();
 let out='<div class="mrf-body"><div class="mrf-alert">مساحة مندوب تجريبية مستقلة. لا يتم تشغيل GPS أو إرسال إشعارات فعلية.</div><h3 class="mrf-title">مهام التوصيل التجريبية</h3>';
 if(!orders.length)return out+'<div class="mrf-empty">لا توجد مهام مسندة. عيّن طلبًا من لوحة الإدارة.</div></div>';
 orders.forEach(o=>{const action=o.status==='assigned'?'picked_up':o.status==='picked_up'?'on_the_way':'delivered',label=o.status==='assigned'?'تأكيد استلام المطعم':o.status==='picked_up'?'بدء التوصيل':'تأكيد التسليم';out+='<div class="mrf-card" style="margin-bottom:10px"><div class="mrf-row"><strong>'+esc(o.id)+' · '+esc(o.restaurantName)+'</strong><span class="mrf-status">'+labels[o.status]+'</span></div><div class="mrf-muted">الاستلام: '+esc(o.restaurantName)+'<br>التسليم: '+esc(o.address)+'<br>العميل: عميل تجريبي · '+money(o.total)+'</div>'+timeline(o)+'<div class="mrf-row"><button class="mrf-primary" data-courier-action="'+action+'" data-order="'+o.id+'">'+label+'</button></div></div>';});
 return out+'</div>';
}
function admin(){
 const orders=state.orders.slice().reverse(),active=orders.filter(o=>!['delivered','cancelled'].includes(o.status)),done=orders.filter(o=>o.status==='delivered').length;
 let out='<div class="mrf-body"><div class="mrf-alert">بيانات هذه اللوحة محفوظة محليًا في المتصفح فقط. لا تغيّر طلبات حقيقية أو حسابات المطاعم والمندوبين.</div><div class="mrf-grid"><div class="mrf-card"><div class="mrf-muted">إجمالي الطلبات التجريبية</div><h2>'+orders.length+'</h2></div><div class="mrf-card"><div class="mrf-muted">طلبات نشطة</div><h2>'+active.length+'</h2></div><div class="mrf-card"><div class="mrf-muted">تم تسليمها</div><h2>'+done+'</h2></div></div><div class="mrf-row"><h3 class="mrf-title">مركز إدارة الطلبات</h3><button class="mrf-secondary" id="mrfDemoReset">مسح بيانات المحاكاة</button></div>';
 if(!orders.length)out+='<div class="mrf-empty">لا توجد طلبات بعد. ابدأ بإنشاء طلب من واجهة العميل.</div>';
 orders.forEach(o=>{out+='<div class="mrf-card" style="margin-bottom:10px"><div class="mrf-row"><strong>'+esc(o.id)+' · '+esc(o.restaurantName)+'</strong><span class="mrf-status">'+labels[o.status]+'</span></div><div class="mrf-muted">العميل: عميل تجريبي · العنوان: '+esc(o.address)+'<br>الأصناف: '+o.items.map(i=>esc(i.name)+' × '+i.qty).join('، ')+'<br>الإجمالي: '+money(o.total)+' · التحصيل نقدي عند الاستلام (محاكاة)</div>'+timeline(o)+'<div class="mrf-row" style="flex-wrap:wrap">';
 if(o.status==='new')out+='<button class="mrf-primary" data-admin-action="accepted" data-order="'+o.id+'">قبول المطعم</button>';
 if(o.status==='accepted')out+='<button class="mrf-primary" data-admin-action="preparing" data-order="'+o.id+'">بدء التجهيز</button>';
 if(o.status==='preparing')out+='<button class="mrf-primary" data-admin-action="ready" data-order="'+o.id+'">تأكيد الجاهزية</button>';
 if(o.status==='ready')out+='<button class="mrf-primary" data-admin-action="assigned" data-order="'+o.id+'">تعيين مندوب تجريبي</button>';
 if(o.status==='delivered')out+='<span class="mrf-status">اكتملت المحاكاة</span>';
 out+='</div></div>';});
 return out+'</div>';
}
function render(){
 const title=page==='customer'?'محاكاة طلب الطعام — العميل':page==='courier'?'محاكاة التوصيل — المندوب':'محاكاة إدارة طلبات المطاعم — الإدارة';
 panel.innerHTML=head(title)+(page==='customer'?customer():page==='courier'?courier():admin());
 panel.querySelector('#mrfTalabatClose').addEventListener('click',close);
 panel.querySelectorAll('[data-restaurant]').forEach(b=>b.addEventListener('click',()=>{selected=b.dataset.restaurant;cart=[];render();}));
 panel.querySelectorAll('[data-add]').forEach(b=>b.addEventListener('click',()=>{const r=state.restaurants.find(x=>x.id===selected),i=r.items.find(x=>x.id===b.dataset.add);if(!i)return;const found=cart.find(x=>x.id===i.id);if(found)found.qty++;else cart.push({id:i.id,name:i.name,price:i.price,qty:1});render();}));
 panel.querySelectorAll('[data-remove]').forEach(b=>b.addEventListener('click',()=>{cart=cart.filter(x=>x.id!==b.dataset.remove);render();}));
 panel.querySelector('#mrfDemoPlaceOrder')?.addEventListener('click',()=>{const address=panel.querySelector('#mrfDemoAddress').value.trim();if(!address){panel.querySelector('#mrfDemoAddress').focus();alert('اكتب عنوانًا تجريبيًا.');return;}if(!cart.length)return;const r=state.restaurants.find(x=>x.id===selected),items=cart.map(x=>({...x})),subtotal=items.reduce((n,x)=>n+x.price*x.qty,0),id='DEMO-'+Date.now().toString().slice(-8);state.orders.push({id,restaurantId:r.id,restaurantName:r.name,customerName:'عميل تجريبي',address,note:panel.querySelector('#mrfDemoNote').value.trim(),items,subtotal,deliveryFee:15,total:subtotal+15,status:'new',createdAt:new Date().toISOString(),courierName:null});save();cart=[];render();});
 panel.querySelectorAll('[data-admin-action]').forEach(b=>b.addEventListener('click',()=>{const o=state.orders.find(x=>x.id===b.dataset.order);if(!o)return;o.status=b.dataset.adminAction;if(o.status==='assigned')o.courierName='مندوب معارف التجريبي';o.updatedAt=new Date().toISOString();save();render();}));
 panel.querySelectorAll('[data-courier-action]').forEach(b=>b.addEventListener('click',()=>{const o=state.orders.find(x=>x.id===b.dataset.order);if(!o)return;o.status=b.dataset.courierAction;o.updatedAt=new Date().toISOString();if(o.status==='delivered')o.deliveredAt=new Date().toISOString();save();render();}));
 panel.querySelector('#mrfDemoReset')?.addEventListener('click',()=>{if(!confirm('مسح الطلبات التجريبية من هذا المتصفح فقط؟'))return;state=copySeed();save();render();});
}
window.addEventListener('storage',e=>{if(e.key===KEY){state=read();if(overlay.classList.contains('open'))render();}});
save();
})();